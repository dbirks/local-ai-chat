#!/usr/bin/env python3
"""Zero-dependency mock OpenAI-compatible server for local-ai-chat.

Implements the mock-server contract from docs/research/05-openai-protocol-audio-tls.md
(§8) plus the Wave 0 task contract:

  GET  /health                       -> {"status": "ok"}
  GET  /v1/models (+ /models alias)  -> OpenAI model list filtered by active preset
  GET  /model/info (+ /v1/model/info)-> LiteLLM-shaped metadata (configurable status)
  POST /v1/chat/completions          -> stream (SSE) + non-stream, reasoning modes,
                                        deterministic fixtures (__ERROR_500__,
                                        __LONG_STREAM__, __ERROR_MIDSTREAM__)
  POST /v1/audio/transcriptions      -> multipart/form-data, validates `file` part
  POST /v1/audio/speech              -> valid 440 Hz sine WAV or minimal MP3 frames
  POST /v1/images/generations        -> 64x64 warm PNG as b64_json or same-origin url
  GET  /v1/realtime                  -> RFC 6455 WebSocket, GA realtime events
  POST /_mock/control                -> runtime preset/offline/fault mutation
  GET  /_mock/requests               -> recent request inspection (values redacted)

Pure Python 3 standard library. Never contacts a real model or external service.
Request logging redacts authorization and custom header values (names only are kept
if needed; values are never stored).
"""

import argparse
import base64
import hashlib
import io
import json
import math
import queue
import ssl
import struct
import sys
import threading
import time
import uuid
import wave
import zlib
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

# Deterministic fixture timestamps / ids.
CREATED_TS = 1735689600

# ---------------------------------------------------------------------------
# Model catalog & presets
# ---------------------------------------------------------------------------

CATALOG = [
    {"id": "qwen3-27b-instruct-2507-q4_k_m", "caps": {"chat", "vision", "reasoning"}},
    {"id": "llama-3.3-70b-instruct", "caps": {"chat", "tools"}},
    {"id": "openai/whisper-large-v3-turbo", "caps": {"dictation"}},
    {"id": "kokoro-82m", "caps": {"speech"}},
    {"id": "flux.1-dev-fp8", "caps": {"imageGeneration"}},
    {"id": "gpt-realtime-mini", "caps": {"realtime"}},
    {"id": "nomic-embed-text-v1.5", "caps": {"embeddings", "hidden"}},
]

# preset -> (enabled endpoints, visible model ids or None for all)
PRESETS = {
    "all": ({"chat", "stt", "tts", "images", "realtime"}, None),
    "chat-only": ({"chat"}, {"qwen3-27b-instruct-2507-q4_k_m", "llama-3.3-70b-instruct"}),
    "chat-stt": (
        {"chat", "stt"},
        {"qwen3-27b-instruct-2507-q4_k_m", "llama-3.3-70b-instruct",
         "openai/whisper-large-v3-turbo"},
    ),
    "chat-stt-images": (
        {"chat", "stt", "images"},
        {"qwen3-27b-instruct-2507-q4_k_m", "llama-3.3-70b-instruct",
         "openai/whisper-large-v3-turbo", "flux.1-dev-fp8"},
    ),
    "chat-realtime": (
        {"chat", "realtime"},
        {"qwen3-27b-instruct-2507-q4_k_m", "llama-3.3-70b-instruct", "gpt-realtime-mini"},
    ),
    "single-model": ({"chat"}, {"qwen3-27b-instruct-2507-q4_k_m"}),
}

# endpoint name -> capability that must exist in the preset's model set
ENDPOINT_CAPABILITY = {
    "chat": "chat",
    "stt": "dictation",
    "tts": "speech",
    "images": "imageGeneration",
    "realtime": "realtime",
}

FAIL_NAMES = {"models", "model_info", "chat", "stt", "tts", "images", "realtime"}

REASONING_MODES = ("reasoning_content", "reasoning", "thinking", "think_tags", "none")

REASONING_TEXT = (
    "The user wants a homelab-friendly answer. "
    "I will keep it short, include a fenced Swift code block, and avoid any network calls."
)

REPLY_TEXT = (
    "Hello! I am the deterministic mock model for **local-ai-chat**.\n\n"
    "```swift\nlet greeting = \"Hello from the mock server\"\nprint(greeting)\n```\n\n"
    "Everything you see here is generated locally with zero dependencies."
)

VISION_NOTE = "I can see the image you attached."


def split_words(text, group=3):
    """Split text into deterministic groups of `group` words, preserving spaces
    so concatenating the pieces reconstructs the original text."""
    words = text.split(" ")
    pieces = []
    for i in range(0, len(words), group):
        piece = " ".join(words[i:i + group])
        if i + group < len(words):
            piece += " "
        pieces.append(piece)
    return pieces


# ---------------------------------------------------------------------------
# Deterministic media generators (no fixtures on disk, no external tools)
# ---------------------------------------------------------------------------

def make_wav_bytes(seconds=0.5, rate=16000, freq=440.0, amplitude=12000):
    """Valid mono 16-bit PCM WAV of a 440 Hz sine with short fades."""
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        frames = bytearray()
        total = int(rate * seconds)
        for i in range(total):
            t = i / rate
            fade = min(1.0, t * 20.0, max(0.0, (seconds - t) * 20.0))
            value = int(amplitude * fade * math.sin(2.0 * math.pi * freq * t))
            frames += struct.pack("<h", value)
        w.writeframes(bytes(frames))
    return buf.getvalue()


# MPEG-1 Layer III, 128 kbps, 44.1 kHz, no padding -> 417-byte frames.
MP3_FRAME_SIZE = 417
MP3_FRAME_HEADER = b"\xff\xfb\x90\x00"


def make_mp3_bytes(frames=4):
    """Minimal but structurally valid MP3 frame bytes (silent MPEG-1 Layer III)."""
    frame = MP3_FRAME_HEADER + b"\x00" * (MP3_FRAME_SIZE - len(MP3_FRAME_HEADER))
    return frame * frames


def _png_chunk(tag, data):
    return (struct.pack(">I", len(data)) + tag + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))


def make_png_bytes(seed=0, width=64, height=64):
    """Valid 64x64 RGB PNG with a deterministic warm gradient."""
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # filter type: none
        for x in range(width):
            r = 210 + (x * 3 + seed * 7) % 46
            g = 140 + (y * 3 + seed * 13) % 60
            b = 70 + ((x + y) * 2 + seed * 5) % 50
            raw += bytes((r, g, b))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n"
            + _png_chunk(b"IHDR", ihdr)
            + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 9))
            + _png_chunk(b"IEND", b""))


def make_pcm16_sine_ms(ms=20, rate=24000, freq=440.0, amplitude=9000):
    """Raw PCM16 mono sine burst for realtime audio deltas."""
    n = max(1, int(rate * ms / 1000))
    return b"".join(
        struct.pack("<h", int(amplitude * math.sin(2.0 * math.pi * freq * i / rate)))
        for i in range(n)
    )


# ---------------------------------------------------------------------------
# Runtime configuration (mutated via /_mock/control)
# ---------------------------------------------------------------------------

class ServerConfig:
    def __init__(self):
        self._lock = threading.RLock()
        self.preset = "all"
        self.api_key = None
        self.require_headers = []          # list of (name, value)
        self.reasoning_mode = "reasoning_content"
        self.latency_ms = 0
        self.fail_endpoints = set()
        self.offline = False
        self.model_info_status = 200
        self.requests = deque(maxlen=500)  # {"ts","method","path","status"}
        # Initial CLI-driven values; /_mock/control reset restores these.
        self._initial = {}

    def snapshot(self):
        with self._lock:
            return {
                "preset": self.preset,
                "api_key_set": bool(self.api_key),
                "require_headers": [n for n, _ in self.require_headers],
                "reasoning_mode": self.reasoning_mode,
                "latency_ms": self.latency_ms,
                "fail_endpoints": sorted(self.fail_endpoints),
                "offline": self.offline,
                "model_info_status": self.model_info_status,
            }

    def apply_control(self, body):
        """Apply a /_mock/control mutation. Returns (ok, error_message)."""
        with self._lock:
            if "preset" in body:
                if body["preset"] not in PRESETS:
                    return False, "unknown preset"
                self.preset = body["preset"]
            if "offline" in body:
                self.offline = bool(body["offline"])
            if "fail_endpoints" in body:
                names = set(body["fail_endpoints"] or [])
                bad = names - FAIL_NAMES
                if bad:
                    return False, "unknown fail_endpoints: %s" % sorted(bad)
                self.fail_endpoints = names
            if "reasoning_mode" in body:
                if body["reasoning_mode"] not in REASONING_MODES:
                    return False, "unknown reasoning_mode"
                self.reasoning_mode = body["reasoning_mode"]
            if "latency_ms" in body:
                try:
                    self.latency_ms = max(0, int(body["latency_ms"]))
                except (TypeError, ValueError):
                    return False, "latency_ms must be an integer"
            if "model_info_status" in body:
                try:
                    self.model_info_status = int(body["model_info_status"])
                except (TypeError, ValueError):
                    return False, "model_info_status must be an integer"
            if "api_key" in body:
                self.api_key = body["api_key"] or None
            return True, None

    def reset(self):
        with self._lock:
            self.preset = self._initial.get("preset", "all")
            self.offline = False
            self.fail_endpoints = set(self._initial.get("fail_endpoints", ()))
            self.reasoning_mode = self._initial.get("reasoning_mode",
                                                    "reasoning_content")
            self.latency_ms = self._initial.get("latency_ms", 0)
            self.model_info_status = 200

    # -- preset helpers -----------------------------------------------------

    def preset_endpoints(self):
        with self._lock:
            return PRESETS[self.preset][0]

    def visible_models(self):
        with self._lock:
            ids = PRESETS[self.preset][1]
            return [m for m in CATALOG if ids is None or m["id"] in ids]

    def chat_model_id(self):
        for m in self.visible_models():
            if "chat" in m["caps"]:
                return m["id"]
        return CATALOG[0]["id"]


def parse_require_header(spec):
    name, sep, value = spec.partition(":")
    if not sep:
        raise argparse.ArgumentTypeError(
            "--require-header expects NAME:Value (got %r)" % spec)
    return (name.strip(), value.strip())


# ---------------------------------------------------------------------------
# Request handler
# ---------------------------------------------------------------------------

class MockRequestHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "MockOpenAI/1.0"
    timeout = 120

    # -- plumbing helpers ---------------------------------------------------

    def log_message(self, fmt, *args):  # keep test output quiet
        pass

    @property
    def config(self):
        return self.server.config

    def _record(self, status):
        entry = {
            "ts": round(time.time(), 6),
            "method": self.command,
            "path": self.path,
            "status": status,
        }
        with self.config._lock:
            self.config.requests.append(entry)

    def _read_body(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        return self.rfile.read(length) if length > 0 else b""

    def _send_json(self, status, obj, extra_headers=None):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        for name, value in (extra_headers or []):
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)
        self._record(status)

    def _send_bytes(self, status, content_type, data, extra_headers=None):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        for name, value in (extra_headers or []):
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)
        self._record(status)

    def _delay(self):
        ms = self.config.latency_ms
        if ms > 0:
            time.sleep(ms / 1000.0)

    def _error(self, status, message, err_type="invalid_request_error"):
        self._send_json(status, {"error": {"message": message, "type": err_type}})

    # -- auth / gating -------------------------------------------------------

    def _check_auth(self, path):
        """Return None when the request may proceed, else a JSON error tuple."""
        if path == "/health" or path.startswith("/_mock"):
            return None  # control plane + health are always reachable
        cfg = self.config
        if cfg.api_key:
            expected = "Bearer %s" % cfg.api_key
            if self.headers.get("Authorization") != expected:
                return (401, {"error": {"message": "Invalid or missing API key",
                                        "type": "authentication_error"}})
        for name, value in cfg.require_headers:
            if self.headers.get(name) != value:
                return (401, {"error": {"message":
                            "Missing or invalid required header '%s'" % name,
                            "type": "authentication_error"}})
        return None

    def _endpoint_gate(self, endpoint):
        """Offline / fail-endpoint / preset gating. Returns True when handled."""
        cfg = self.config
        if cfg.offline:
            self._error(503, "Mock server is in offline mode", "server_error")
            return True
        with cfg._lock:
            failed = endpoint in cfg.fail_endpoints
            endpoint_ok = (endpoint in ("models", "model_info")
                           or endpoint in cfg.preset_endpoints())
        if failed:
            self._error(503, "Injected failure for endpoint '%s'" % endpoint,
                        "server_error")
            return True
        if not endpoint_ok:
            self._error(404, "Endpoint '%s' is not available in preset '%s'"
                        % (endpoint, cfg.preset), "invalid_request_error")
            return True
        return False

    # -- SSE helpers ----------------------------------------------------------

    def _begin_sse(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Accel-Buffering", "no")
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()

    def _sse_event(self, data_str):
        payload = ("data: %s\n\n" % data_str).encode("utf-8")
        self.wfile.write(b"%X\r\n" % len(payload) + payload + b"\r\n")
        self.wfile.flush()

    def _end_sse(self):
        self.wfile.write(b"0\r\n\r\n")
        self.wfile.flush()
        self._record(200)

    # -- GET routing ----------------------------------------------------------

    def do_GET(self):
        path = urlparse(self.path).path
        auth_error = self._check_auth(path)
        if auth_error:
            return self._send_json(*auth_error)
        self._delay()
        if path == "/health":
            return self._send_json(200, {"status": "ok"})
        if path in ("/v1/models", "/models"):
            return self._handle_models(path)
        if path in ("/model/info", "/v1/model/info"):
            return self._handle_model_info()
        if path == "/_mock/requests":
            with self.config._lock:
                return self._send_json(200, {"requests": list(self.config.requests)})
        if path.startswith("/v1/images/mock/"):
            return self._handle_mock_image(path)
        if path == "/v1/realtime":
            return self._handle_websocket()
        self._error(404, "Unknown route '%s'" % path)

    def do_HEAD(self):
        path = urlparse(self.path).path
        known = path in ("/health", "/v1/models", "/models", "/model/info",
                         "/v1/model/info", "/v1/realtime")
        status = 200 if known else 404
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()
        self._record(status)

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods",
                         "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers",
                         "Authorization, Content-Type, X-Model-Info")
        self.end_headers()
        self._record(204)

    def _handle_models(self, path):
        if path == "/models" and self.server.require_v1:
            return self._error(404, "Unknown route '%s'" % path)
        if self._endpoint_gate("models"):
            return
        models = self.config.visible_models()
        data = [{
            "id": m["id"],
            "object": "model",
            "created": CREATED_TS,
            "owned_by": "local-ai-chat-mock",
        } for m in models]
        self._send_json(200, {"object": "list", "data": data})

    def _handle_model_info(self):
        cfg = self.config
        with cfg._lock:
            status = cfg.model_info_status
        if status != 200:
            return self._error(status, "model info is not available",
                               "server_error")
        if self._endpoint_gate("model_info"):
            return
        mode_by_cap = {
            "chat": "chat",
            "dictation": "audio_transcription",
            "speech": "audio_speech",
            "imageGeneration": "image_generation",
            "realtime": "realtime",
            "embeddings": "embedding",
        }
        data = []
        for m in self.config.visible_models():
            mode = next((mode_by_cap[c] for c in ("chat", "dictation", "speech",
                                                  "imageGeneration", "realtime",
                                                  "embeddings")
                         if c in m["caps"]), "chat")
            data.append({
                "model_name": m["id"],
                "model_info": {
                    "id": m["id"],
                    "mode": mode,
                    "supports_vision": "vision" in m["caps"],
                    "supports_reasoning": "reasoning" in m["caps"],
                    "supports_function_calling": "tools" in m["caps"],
                    "litellm_params": {"api_key": "REDACTED"},
                },
            })
        self._send_json(200, {"data": data, "object": "list"})

    def _handle_mock_image(self, path):
        image_id = path.rsplit("/", 1)[-1]
        if not image_id.endswith(".png"):
            image_id = image_id + ".png"
        data = self.server.image_store.get(image_id[:-4])
        if data is None:
            return self._error(404, "Unknown mock image '%s'" % image_id)
        self._send_bytes(200, "image/png", data)

    # -- POST routing ---------------------------------------------------------

    def do_POST(self):
        path = urlparse(self.path).path
        auth_error = self._check_auth(path)
        if auth_error:
            return self._send_json(*auth_error)
        self._delay()
        if path == "/v1/chat/completions":
            return self._handle_chat()
        if path == "/v1/audio/transcriptions":
            return self._handle_transcriptions()
        if path == "/v1/audio/speech":
            return self._handle_speech()
        if path == "/v1/images/generations":
            return self._handle_images()
        if path == "/_mock/control":
            return self._handle_control()
        self._error(404, "Unknown route '%s'" % path)

    def _parse_json_body(self):
        raw = self._read_body()
        if not raw:
            return {}, None
        try:
            body = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return None, "Invalid JSON body"
        if not isinstance(body, dict):
            return None, "JSON body must be an object"
        return body, None

    # -- chat completions -----------------------------------------------------

    def _handle_chat(self):
        if self._endpoint_gate("chat"):
            return
        body, err = self._parse_json_body()
        if err:
            return self._error(400, err)
        messages = body.get("messages")
        if not isinstance(messages, list) or not messages:
            return self._error(400, "'messages' is required and must be a non-empty list")

        text, has_image = self._extract_prompt(messages)

        if "__ERROR_500__" in text:
            return self._error(500, "Injected error fixture (__ERROR_500__)",
                               "server_error")

        cfg = self.config
        mode = cfg.reasoning_mode
        model = body.get("model") or cfg.chat_model_id()
        reply = REPLY_TEXT + ("\n\n" + VISION_NOTE if has_image else "")
        reasoning = REASONING_TEXT
        stream = bool(body.get("stream"))
        completion_id = "chatcmpl-" + hashlib.sha1(
            text.encode("utf-8")).hexdigest()[:16]

        if not stream:
            content = reply
            if mode == "think_tags":
                content = "<think>" + reasoning + "</think>\n\n" + reply
            message = {"role": "assistant", "content": content}
            if mode in ("reasoning_content", "reasoning", "thinking"):
                message[mode] = reasoning
            usage = {
                "prompt_tokens": max(1, len(text.split())),
                "completion_tokens": max(1, len(content.split())),
            }
            usage["total_tokens"] = usage["prompt_tokens"] + usage["completion_tokens"]
            return self._send_json(200, {
                "id": completion_id,
                "object": "chat.completion",
                "created": CREATED_TS,
                "model": model,
                "choices": [{"index": 0, "message": message,
                             "finish_reason": "stop"}],
                "usage": usage,
            })

        try:
            return self._handle_chat_stream(completion_id, model, mode,
                                            reasoning, reply, text)
        except (BrokenPipeError, ConnectionResetError):
            return None  # client hung up mid-stream

    @staticmethod
    def _extract_prompt(messages):
        text = ""
        has_image = False
        for message in reversed(messages):
            if message.get("role") != "user":
                continue
            content = message.get("content")
            if isinstance(content, str):
                text = content
            elif isinstance(content, list):
                for part in content:
                    if not isinstance(part, dict):
                        continue
                    ptype = part.get("type")
                    if ptype == "text":
                        text += part.get("text", "")
                    elif ptype == "image_url":
                        has_image = True
            break
        return text, has_image

    def _handle_chat_stream(self, completion_id, model, mode, reasoning,
                            reply, text):
        long_stream = "__LONG_STREAM__" in text
        midstream_error = "__ERROR_MIDSTREAM__" in text

        if long_stream:
            content_pieces = [
                "Streaming chunk %d of 30 for scroll-pinning tests.\n" % i
                for i in range(1, 31)
            ]
        else:
            content_pieces = split_words(reply)

        reasoning_pieces = []
        if mode == "think_tags":
            reasoning_pieces = ["<think>", reasoning, "</think>\n\n"]
        elif mode in ("reasoning_content", "reasoning", "thinking"):
            reasoning_pieces = split_words(reasoning)

        self._begin_sse()
        base = {"id": completion_id, "object": "chat.completion.chunk",
                "created": CREATED_TS, "model": model}

        def emit(delta, finish=None, usage=None):
            choice = {"index": 0, "delta": delta}
            if finish:
                choice["finish_reason"] = finish
            chunk = dict(base)
            chunk["choices"] = [choice]
            if usage:
                chunk["usage"] = usage
            self._sse_event(json.dumps(chunk))

        emit({"role": "assistant"})
        for piece in reasoning_pieces:
            self._delay()
            if mode == "think_tags":
                emit({"content": piece})
            else:
                emit({mode: piece})

        for i, piece in enumerate(content_pieces):
            self._delay()
            emit({"content": piece})
            if midstream_error and i == 0:
                self._sse_event(json.dumps(
                    {"error": {"message": "Injected mid-stream error",
                               "type": "server_error"}}))
                self._end_sse()
                return

        usage = {"prompt_tokens": max(1, len(text.split())),
                 "completion_tokens": max(1, len(reply.split())),
                 "total_tokens": max(1, len(text.split()))
                 + max(1, len(reply.split()))}
        emit({}, finish="stop", usage=usage)
        self._sse_event("[DONE]")
        self._end_sse()

    # -- audio transcriptions (STT) -------------------------------------------

    def _handle_transcriptions(self):
        if self._endpoint_gate("stt"):
            return
        content_type = self.headers.get("Content-Type", "")
        if "multipart/form-data" not in content_type:
            return self._error(400,
                               "Expected multipart/form-data for /v1/audio/transcriptions")
        boundary = self._multipart_boundary(content_type)
        if not boundary:
            return self._error(400, "Missing multipart boundary")
        raw = self._read_body()
        fields = self._parse_multipart(raw, boundary)
        if "file" not in fields:
            return self._error(400, "Missing required 'file' part")
        filename, data = fields["file"]
        if not data:
            return self._error(400, "Uploaded 'file' part is empty")
        self._send_json(200, {"text": "Transcribed test prompt from homelab."})

    @staticmethod
    def _multipart_boundary(content_type):
        for param in content_type.split(";")[1:]:
            param = param.strip()
            if param.startswith("boundary="):
                return param[len("boundary="):].strip('"')
        return None

    @staticmethod
    def _parse_multipart(raw, boundary):
        """Parse multipart/form-data into {name: (filename, data_bytes)}."""
        fields = {}
        delimiter = b"--" + boundary.encode("latin-1")
        for part in raw.split(delimiter):
            if part.startswith(b"--"):
                continue  # closing delimiter
            part = part.lstrip(b"\r\n")
            if not part:
                continue
            head, sep, data = part.partition(b"\r\n\r\n")
            if not sep:
                continue
            if data.endswith(b"\r\n"):
                data = data[:-2]  # CRLF before the next boundary
            headers = head.decode("latin-1", "replace")
            name = None
            filename = None
            for line in headers.split("\r\n"):
                if line.lower().startswith("content-disposition:"):
                    for token in line.split(";")[1:]:
                        token = token.strip()
                        if token.startswith("name="):
                            name = token[len("name="):].strip('"')
                        elif token.startswith("filename="):
                            filename = token[len("filename="):].strip('"')
            if name is not None:
                fields[name] = (filename, data)
        return fields

    # -- audio speech (TTS) -----------------------------------------------------

    def _handle_speech(self):
        if self._endpoint_gate("tts"):
            return
        body, err = self._parse_json_body()
        if err:
            return self._error(400, err)
        for field in ("model", "input"):
            if not body.get(field):
                return self._error(400, "Missing required field '%s'" % field)
        voice = body.get("voice") or "alloy"
        fmt = (body.get("response_format") or body.get("format") or "wav").lower()
        if fmt in ("wav", "wave"):
            return self._send_bytes(200, "audio/wav", make_wav_bytes())
        if fmt in ("mp3", "mpeg"):
            return self._send_bytes(200, "audio/mpeg", make_mp3_bytes())
        return self._error(400, "Unsupported response_format '%s'" % fmt)

    # -- images ------------------------------------------------------------------

    def _handle_images(self):
        if self._endpoint_gate("images"):
            return
        body, err = self._parse_json_body()
        if err:
            return self._error(400, err)
        prompt = body.get("prompt")
        if not prompt or not isinstance(prompt, str):
            return self._error(400, "'prompt' is required")
        try:
            n = max(1, min(4, int(body.get("n", 1))))
        except (TypeError, ValueError):
            return self._error(400, "'n' must be an integer")
        response_format = (body.get("response_format") or "b64_json").lower()
        seed = int(hashlib.sha1(prompt.encode("utf-8")).hexdigest()[:8], 16)
        data = []
        for i in range(n):
            png = make_png_bytes(seed=seed + i)
            if response_format == "url":
                image_id = uuid.uuid4().hex
                self.server.image_store[image_id] = png
                host = self.headers.get("Host") or "127.0.0.1:%d" % self.server.server_port
                url = "http://%s/v1/images/mock/%s.png" % (host, image_id)
                data.append({"url": url,
                             "revised_prompt": "a warm deterministic render of: " + prompt})
            else:
                data.append({"b64_json": base64.b64encode(png).decode("ascii"),
                             "revised_prompt": "a warm deterministic render of: " + prompt})
        self._send_json(200, {"created": CREATED_TS, "data": data})

    # -- mock control plane --------------------------------------------------------

    def _handle_control(self):
        body, err = self._parse_json_body()
        if err:
            return self._error(400, err)
        if body.get("reset") is True:
            self.config.reset()
            return self._send_json(200, {"ok": True,
                                         "state": self.config.snapshot()})
        ok, message = self.config.apply_control(body)
        if not ok:
            return self._error(400, "Invalid control payload: %s" % message)
        return self._send_json(200, {"ok": True, "state": self.config.snapshot()})

    # -- RFC 6455 WebSocket codec ------------------------------------------------

    @staticmethod
    def _ws_read_exact(sock, n):
        data = b""
        while len(data) < n:
            try:
                chunk = sock.recv(n - len(data))
            except OSError:
                return None
            if not chunk:
                return None
            data += chunk
        return data

    @classmethod
    def _ws_read_frame(cls, sock):
        """Return (fin, opcode, payload) or None when the peer closed/errored."""
        header = cls._ws_read_exact(sock, 2)
        if header is None:
            return None
        b1, b2 = header[0], header[1]
        fin = bool(b1 & 0x80)
        opcode = b1 & 0x0F
        masked = bool(b2 & 0x80)
        length = b2 & 0x7F
        if length == 126:
            ext = cls._ws_read_exact(sock, 2)
            if ext is None:
                return None
            length = struct.unpack(">H", ext)[0]
        elif length == 127:
            ext = cls._ws_read_exact(sock, 8)
            if ext is None:
                return None
            length = struct.unpack(">Q", ext)[0]
        if length > 10 * 1024 * 1024:  # 10 MiB sanity cap
            return None
        mask = cls._ws_read_exact(sock, 4) if masked else None
        payload = cls._ws_read_exact(sock, length) if length else b""
        if payload is None:
            return None
        if mask:
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        return fin, opcode, payload

    @staticmethod
    def _ws_send_frame(sock, payload, opcode=0x1):
        header = bytes([0x80 | opcode])
        length = len(payload)
        if length < 126:
            header += bytes([length])
        elif length < 65536:
            header += bytes([126]) + struct.pack(">H", length)
        else:
            header += bytes([127]) + struct.pack(">Q", length)
        sock.sendall(header + payload)

    def _handle_websocket(self):
        path = urlparse(self.path)
        query = parse_qs(path.query)
        upgrade = (self.headers.get("Upgrade") or "").lower()
        connection = (self.headers.get("Connection") or "").lower()
        key = self.headers.get("Sec-WebSocket-Key")
        if not key or "websocket" not in upgrade or "upgrade" not in connection:
            return self._error(400, "Expected a WebSocket Upgrade request")
        if self._endpoint_gate("realtime"):
            return
        accept = base64.b64encode(
            hashlib.sha1((key + WS_GUID).encode("ascii")).digest()).decode("ascii")
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.close_connection = True
        self._record(101)

        sock = self.connection
        model = (query.get("model") or ["gpt-realtime-mini"])[0]
        session = {
            "id": "sess-" + uuid.uuid4().hex[:12],
            "model": model,
            "modalities": ["text", "audio"],
            "audio": {
                "input": {"format": "pcm16", "sample_rate": 24000},
                "output": {"format": "pcm16", "sample_rate": 24000},
            },
        }
        self._ws_send_frame(sock, json.dumps({
            "type": "session.created",
            "session_id": session["id"],
            "session": session,
        }).encode("utf-8"))

        frames = queue.Queue()
        state = {"cancel": None, "peer_closed": False, "fragment": None}

        def reader():
            while True:
                frame = self._ws_read_frame(sock)
                if frame is None:
                    frames.put(None)
                    return
                frames.put(frame)

        threading.Thread(target=reader, daemon=True).start()

        def send_event(obj):
            self._ws_send_frame(sock, json.dumps(obj).encode("utf-8"))

        try:
            while True:
                item = frames.get()
                if item is None:
                    break
                fin, opcode, payload = item
                if opcode == 0x8:  # close
                    self._ws_send_frame(sock, b"", 0x8)
                    break
                if opcode == 0x9:  # ping -> pong
                    self._ws_send_frame(sock, payload, 0xA)
                    continue
                if opcode == 0xA:  # pong
                    continue
                if opcode == 0x1:  # text
                    message_text = payload.decode("utf-8", "replace")
                    if fin:
                        self._realtime_message(message_text, session, state,
                                               frames, send_event)
                        if state["peer_closed"]:
                            break
                    else:
                        state["fragment"] = bytearray(payload)
                elif opcode == 0x0 and state["fragment"] is not None:
                    state["fragment"] += payload
                    if fin:
                        message_text = state["fragment"].decode("utf-8", "replace")
                        state["fragment"] = None
                        self._realtime_message(message_text, session, state,
                                               frames, send_event)
                        if state["peer_closed"]:
                            break
        except OSError:
            pass
        finally:
            state["peer_closed"] = True

    def _realtime_message(self, message_text, session, state, frames, send_event):
        try:
            message = json.loads(message_text)
        except json.JSONDecodeError:
            send_event({"type": "error",
                        "error": {"message": "Invalid JSON in WebSocket message"}})
            return
        if not isinstance(message, dict):
            send_event({"type": "error", "error": {"message": "Message must be an object"}})
            return
        event = message.get("type")
        if event == "session.update":
            update = message.get("session")
            if isinstance(update, dict):
                session.update(update)
            send_event({"type": "session.updated",
                        "session_id": session["id"], "session": session})
        elif event == "input_audio_buffer.append":
            # Consume the audio silently (no acknowledgement), like the real API.
            audio = message.get("audio")
            if audio:
                try:
                    base64.b64decode(audio, validate=True)
                except (ValueError, TypeError):
                    send_event({"type": "error",
                                "error": {"message": "'audio' must be base64"}})
        elif event == "input_audio_buffer.commit":
            send_event({"type": "input_audio_buffer.committed",
                        "item_id": "item-" + uuid.uuid4().hex[:12]})
        elif event == "response.create":
            state["cancel"] = threading.Event()
            self._stream_realtime_response(session, state, frames, send_event)
            state["cancel"] = None
        elif event == "response.cancel":
            cancel = state["cancel"]
            if cancel is not None:
                cancel.set()
            # If no response is streaming, cancellation is a no-op (like the API).
        elif event in ("input_audio_buffer.speech_started",
                       "input_audio_buffer.speech_stopped",
                       "session.volume"):
            pass  # accepted and ignored, like a quiet server
        else:
            send_event({"type": "error",
                        "error": {"message": "Unsupported realtime event '%s'" % event}})

    def _drain_for_cancel(self, frames, cancel_event):
        """Consume queued frames while streaming so response.cancel lands fast."""
        try:
            while True:
                frame = frames.get_nowait()
                if frame is None:
                    cancel_event.set()
                    return
                _fin, opcode, payload = frame
                if opcode == 0x1:
                    try:
                        message = json.loads(payload.decode("utf-8", "replace"))
                    except json.JSONDecodeError:
                        continue
                    if isinstance(message, dict) and message.get("type") == "response.cancel":
                        cancel_event.set()
                        return
        except queue.Empty:
            pass

    def _stream_realtime_response(self, session, state, frames, send_event):
        cancel_event = state["cancel"]
        response_id = "resp-" + uuid.uuid4().hex[:12]
        item_id = "item-" + uuid.uuid4().hex[:12]
        transcript = ("Hello from the mock realtime voice. "
                      "This is a deterministic 24 kilohertz test response.")
        pieces = split_words(transcript, 4)
        send_event({"type": "response.created",
                    "response": {"id": response_id, "status": "in_progress"}})
        for piece in pieces:
            if cancel_event.is_set():
                break
            send_event({"type": "response.output_audio_transcript.delta",
                        "response_id": response_id, "item_id": item_id,
                        "transcript_index": 0, "content_index": 0,
                        "delta": piece})
            self._drain_for_cancel(frames, cancel_event)
            if cancel_event.is_set():
                break
            audio = base64.b64encode(make_pcm16_sine_ms()).decode("ascii")
            send_event({"type": "response.output_audio.delta",
                        "response_id": response_id, "item_id": item_id,
                        "delta": audio})
            self._delay()
        status = "cancelled" if cancel_event.is_set() else "completed"
        send_event({"type": "response.done",
                    "response": {"id": response_id, "status": status,
                                 "model": session.get("model"),
                                 "output": [{
                                     "type": "message",
                                     "id": "msg-" + item_id,
                                     "role": "assistant",
                                     "content": [{"type": "audio",
                                                  "transcript": transcript}],
                                 }]}})


class MockThreadingHTTPServer(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        # Clients that hang up mid-stream (curl | head, cancelled UI tasks) are
        # normal here; only report real bugs.
        exc = sys.exc_info()[1]
        if isinstance(exc, (BrokenPipeError, ConnectionResetError, TimeoutError)):
            return
        super().handle_error(request, client_address)


# ---------------------------------------------------------------------------
# CLI / entrypoint
# ---------------------------------------------------------------------------

def build_parser():
    parser = argparse.ArgumentParser(
        description="Zero-dependency mock OpenAI-compatible server for local-ai-chat")
    parser.add_argument("--host", default="127.0.0.1",
                        help="bind address (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8089,
                        help="listen port; 0 picks an ephemeral port and prints "
                             "MOCK_SERVER_PORT=<port> (default: 8089)")
    parser.add_argument("--preset", choices=sorted(PRESETS), default="all",
                        help="model/endpoint preset (default: all)")
    parser.add_argument("--api-key", default=None,
                        help="require this bearer token; 401 on mismatch")
    parser.add_argument("--require-header", action="append", default=[],
                        type=parse_require_header, metavar="NAME:VALUE",
                        help="require an exact custom header (repeatable)")
    parser.add_argument("--reasoning-mode", choices=REASONING_MODES,
                        default="reasoning_content",
                        help="reasoning field spelling for chat deltas")
    parser.add_argument("--latency-ms", type=int, default=0,
                        help="artificial delay per response/SSE chunk")
    parser.add_argument("--fail-endpoint", action="append", default=[],
                        choices=sorted(FAIL_NAMES), metavar="NAME",
                        help="return 503 for this endpoint (repeatable)")
    parser.add_argument("--tls-cert", default=None, help="PEM cert for HTTPS/WSS")
    parser.add_argument("--tls-key", default=None, help="PEM key for HTTPS/WSS")
    parser.add_argument("--require-v1", action="store_true",
                        help="disable the /models alias (only /v1/models)")
    return parser


def build_server(args, config):
    server = MockThreadingHTTPServer((args.host, args.port), MockRequestHandler)
    server.daemon_threads = True
    server.config = config
    server.require_v1 = args.require_v1
    server.image_store = {}
    if args.tls_cert:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(args.tls_cert, args.tls_key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    return server


def main(argv=None):
    args = build_parser().parse_args(argv)
    config = ServerConfig()
    config.preset = args.preset
    config.api_key = args.api_key
    config.require_headers = list(args.require_header)
    config.reasoning_mode = args.reasoning_mode
    config.latency_ms = max(0, args.latency_ms)
    config.fail_endpoints = set(args.fail_endpoint)
    config._initial = {
        "preset": args.preset,
        "reasoning_mode": args.reasoning_mode,
        "latency_ms": config.latency_ms,
        "fail_endpoints": set(args.fail_endpoint),
    }

    server = build_server(args, config)
    port = server.server_address[1]
    scheme = "https" if args.tls_cert else "http"
    if args.port == 0:
        print("MOCK_SERVER_PORT=%d" % port, flush=True)
    else:
        print("Mock server listening on %s://%s:%d (preset=%s)"
              % (scheme, args.host, port, args.preset), flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
