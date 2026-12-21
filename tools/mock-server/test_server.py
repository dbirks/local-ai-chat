#!/usr/bin/env python3
"""unittest suite for tools/mock-server/server.py.

Every test boots the real server CLI on an ephemeral port (port=0), so the
suite also verifies the CLI contract, MOCK_SERVER_PORT handshake, and clean
shutdown. Pure standard library; no hangs (every socket has a timeout).
"""

import base64
import hashlib
import http.client
import json
import os
import socket
import struct
import subprocess
import sys
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SERVER = os.path.join(HERE, "server.py")
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class MockServerProcess:
    """Boots server.py --port 0 and parses the MOCK_SERVER_PORT handshake."""

    def __init__(self, extra_args=()):
        self.proc = subprocess.Popen(
            [sys.executable, SERVER, "--port", "0", *extra_args],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        line = self.proc.stdout.readline()
        if not line.startswith("MOCK_SERVER_PORT="):
            stderr = self.proc.stderr.read()
            raise RuntimeError("server failed to start: %r / %r" % (line, stderr))
        self.port = int(line.split("=", 1)[1].strip())
        # Wait until /health answers.
        deadline = time.time() + 10
        while time.time() < deadline:
            try:
                status, _, _ = self.request("GET", "/health")
                if status == 200:
                    return
            except OSError:
                time.sleep(0.05)
        raise RuntimeError("server did not become healthy")

    def request(self, method, path, body=None, headers=None, timeout=10):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=timeout)
        conn.request(method, path, body=body, headers=headers or {})
        response = conn.getresponse()
        data = response.read()
        result = (response.status, dict(response.getheaders()), data)
        conn.close()
        return result

    def stop(self):
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait(timeout=5)


def parse_sse(data):
    """Parse a text/event-stream body into a list of parsed payloads / strings."""
    events = []
    for block in data.decode("utf-8").split("\n\n"):
        for line in block.split("\n"):
            if line.startswith("data: "):
                payload = line[len("data: "):]
                events.append("[DONE]" if payload == "[DONE]" else json.loads(payload))
    return events


def build_multipart(boundary, fields, files):
    body = b""
    for name, value in fields:
        body += ("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n"
                 "%s\r\n" % (boundary, name, value)).encode()
    for name, filename, data, content_type in files:
        body += ("--%s\r\nContent-Disposition: form-data; name=\"%s\"; "
                 "filename=\"%s\"\r\nContent-Type: %s\r\n\r\n"
                 % (boundary, name, filename, content_type)).encode()
        body += data + b"\r\n"
    body += ("--%s--\r\n" % boundary).encode()
    return body


class WSClient:
    """Minimal blocking RFC 6455 client (masked text frames, unmasked reads)."""

    def __init__(self, port, path="/v1/realtime", timeout=10):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=timeout)
        self.sock.settimeout(timeout)
        self.key = base64.b64encode(os.urandom(16)).decode("ascii")
        request = (
            "GET %s HTTP/1.1\r\n"
            "Host: 127.0.0.1:%d\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            "Sec-WebSocket-Key: %s\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n" % (path, port, self.key))
        self.sock.sendall(request.encode())
        self.status_line, self.headers = self._read_handshake()
        self.buf = b""

    def _read_exact(self, n):
        data = b""
        while len(data) < n:
            chunk = self.sock.recv(n - len(data))
            if not chunk:
                raise ConnectionError("peer closed during handshake")
            data += chunk
        return data

    def _read_handshake(self):
        raw = b""
        while b"\r\n\r\n" not in raw:
            chunk = self.sock.recv(1)
            if not chunk:
                raise ConnectionError("peer closed during handshake")
            raw += chunk
        head, _, _ = raw.partition(b"\r\n\r\n")
        self.buf = raw.split(b"\r\n\r\n", 1)[1]
        lines = head.decode("latin-1").split("\r\n")
        headers = {}
        for line in lines[1:]:
            name, _, value = line.partition(":")
            headers[name.strip().lower()] = value.strip()
        return lines[0], headers

    def expected_accept(self):
        return base64.b64encode(
            hashlib.sha1((self.key + WS_GUID).encode()).digest()).decode()

    def send(self, payload, opcode=0x1):
        if isinstance(payload, str):
            payload = payload.encode("utf-8")
        mask = os.urandom(4)
        header = bytes([0x80 | opcode])
        n = len(payload)
        if n < 126:
            header += bytes([0x80 | n])
        elif n < 65536:
            header += bytes([0x80 | 126]) + struct.pack(">H", n)
        else:
            header += bytes([0x80 | 127]) + struct.pack(">Q", n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(header + mask + masked)

    def send_json(self, obj):
        self.send(json.dumps(obj))

    def recv_frame(self):
        while True:
            if len(self.buf) >= 2:
                b1, b2 = self.buf[0], self.buf[1]
                fin = bool(b1 & 0x80)
                opcode = b1 & 0x0F
                length = b2 & 0x7F
                offset = 2
                if length == 126:
                    if len(self.buf) < offset + 2:
                        self._fill(2)
                        continue
                    length = struct.unpack(">H", self.buf[offset:offset + 2])[0]
                    offset += 2
                elif length == 127:
                    if len(self.buf) < offset + 8:
                        self._fill(8)
                        continue
                    length = struct.unpack(">Q", self.buf[offset:offset + 8])[0]
                    offset += 8
                if len(self.buf) >= offset + length:
                    payload = self.buf[offset:offset + length]
                    self.buf = self.buf[offset + length:]
                    return fin, opcode, payload
            self._fill(4096)

    def _fill(self, n):
        chunk = self.sock.recv(n)
        if not chunk:
            raise ConnectionError("peer closed")
        self.buf += chunk

    def recv_event(self):
        """Return the next text-frame JSON event, skipping ping/pong."""
        while True:
            _fin, opcode, payload = self.recv_frame()
            if opcode == 0x1:
                return json.loads(payload.decode("utf-8"))
            if opcode == 0x8:
                return {"type": "__closed__"}

    def recv_until(self, event_type):
        events = []
        while True:
            event = self.recv_event()
            events.append(event)
            if event.get("type") == event_type:
                return events

    def close(self):
        try:
            self.send(b"", opcode=0x8)
            self.recv_event()
        except (OSError, ConnectionError):
            pass
        finally:
            self.sock.close()


RESET_CONTROL = json.dumps({"reset": True})


class MockServerTestCase(unittest.TestCase):
    """Base class: one server process per test class, control state reset per test."""

    server_args = ()

    @classmethod
    def setUpClass(cls):
        cls.srv = MockServerProcess(cls.server_args)

    @classmethod
    def tearDownClass(cls):
        cls.srv.stop()

    def setUp(self):
        self.control({"reset": True})

    def tearDown(self):
        try:
            self.control({"reset": True})
        except OSError:
            pass

    # -- HTTP helpers ---------------------------------------------------------

    def control(self, payload):
        status, _headers, data = self.srv.request(
            "POST", "/_mock/control", body=json.dumps(payload),
            headers={"Content-Type": "application/json"})
        self.assertEqual(status, 200, data)
        return json.loads(data)

    def get(self, path, headers=None):
        return self.srv.request("GET", path, headers=headers)

    def post_json(self, path, payload, headers=None):
        all_headers = {"Content-Type": "application/json"}
        all_headers.update(headers or {})
        return self.srv.request("POST", path, body=json.dumps(payload),
                                headers=all_headers)

    def assertJsonError(self, status, data, contains=None):
        self.assertGreaterEqual(status, 400)
        obj = json.loads(data)
        self.assertIn("error", obj)
        if contains:
            self.assertIn(contains, json.dumps(obj))
        return obj


class HealthDiscoveryTests(MockServerTestCase):

    def test_health(self):
        status, headers, data = self.get("/health")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data), {"status": "ok"})

    def test_models_list(self):
        status, _headers, data = self.get("/v1/models")
        self.assertEqual(status, 200)
        obj = json.loads(data)
        self.assertEqual(obj["object"], "list")
        ids = {m["id"] for m in obj["data"]}
        self.assertEqual(ids, {
            "qwen3-27b-instruct-2507-q4_k_m",
            "llama-3.3-70b-instruct",
            "openai/whisper-large-v3-turbo",
            "kokoro-82m",
            "flux.1-dev-fp8",
            "gpt-realtime-mini",
            "nomic-embed-text-v1.5",
        })
        for model in obj["data"]:
            self.assertEqual(model["object"], "model")
            self.assertEqual(model["owned_by"], "local-ai-chat-mock")

    def test_models_alias_path(self):
        status, _headers, _data = self.get("/models")
        self.assertEqual(status, 200)

    def test_model_info_shape(self):
        status, _headers, data = self.get("/model/info")
        self.assertEqual(status, 200)
        obj = json.loads(data)
        by_name = {entry["model_name"]: entry["model_info"] for entry in obj["data"]}
        self.assertIn("qwen3-27b-instruct-2507-q4_k_m", by_name)
        info = by_name["qwen3-27b-instruct-2507-q4_k_m"]
        self.assertEqual(info["mode"], "chat")
        self.assertTrue(info["supports_vision"])
        self.assertTrue(info["supports_reasoning"])
        self.assertFalse(info["supports_function_calling"])
        llama = by_name["llama-3.3-70b-instruct"]
        self.assertTrue(llama["supports_function_calling"])
        self.assertEqual(by_name["openai/whisper-large-v3-turbo"]["mode"],
                         "audio_transcription")
        self.assertEqual(by_name["kokoro-82m"]["mode"], "audio_speech")
        self.assertEqual(by_name["flux.1-dev-fp8"]["mode"], "image_generation")
        self.assertEqual(by_name["nomic-embed-text-v1.5"]["mode"], "embedding")
        self.assertEqual(info["litellm_params"]["api_key"], "REDACTED")

    def test_model_info_v1_alias_and_controlled_status(self):
        status, _headers, _data = self.get("/v1/model/info")
        self.assertEqual(status, 200)
        self.control({"model_info_status": 404})
        status, _headers, _data = self.get("/model/info")
        self.assertEqual(status, 404)
        self.control({"model_info_status": 403})
        status, _headers, _data = self.get("/model/info")
        self.assertEqual(status, 403)

    def test_unknown_route_404(self):
        status, _headers, data = self.get("/nope")
        self.assertJsonError(status, data, "Unknown route")

    def test_requests_inspection(self):
        self.get("/health")
        status, _headers, data = self.get("/_mock/requests")
        self.assertEqual(status, 200)
        entries = json.loads(data)["requests"]
        self.assertTrue(entries)
        self.assertTrue(any(e["path"] == "/health" and e["status"] == 200
                            for e in entries))
        for entry in entries:
            self.assertLessEqual(set(entry), {"ts", "method", "path", "status"})


CHAT_MODEL = "qwen3-27b-instruct-2507-q4_k_m"


class ChatTests(MockServerTestCase):

    def chat(self, content, stream=False, **extra):
        messages = [{"role": "user", "content": content}]
        payload = {"model": CHAT_MODEL, "messages": messages, "stream": stream}
        payload.update(extra)
        return self.post_json("/v1/chat/completions", payload)

    def test_non_stream_reply(self):
        status, _headers, data = self.chat("hello homelab")
        self.assertEqual(status, 200)
        obj = json.loads(data)
        self.assertEqual(obj["object"], "chat.completion")
        self.assertEqual(obj["model"], CHAT_MODEL)
        choice = obj["choices"][0]
        self.assertEqual(choice["finish_reason"], "stop")
        self.assertEqual(choice["message"]["role"], "assistant")
        self.assertIn("```swift", choice["message"]["content"])
        self.assertIn("reasoning_content", choice["message"])  # default mode
        self.assertGreater(obj["usage"]["total_tokens"], 0)

    def test_stream_sse_shape(self):
        status, headers, data = self.chat("hello", stream=True)
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "text/event-stream")
        events = parse_sse(data)
        self.assertEqual(events[-1], "[DONE]")
        chunks = [e for e in events[:-1]]
        self.assertEqual(chunks[0]["choices"][0]["delta"], {"role": "assistant"})
        content = "".join(c["choices"][0]["delta"].get("content", "")
                          for c in chunks)
        self.assertIn("swift", content)
        self.assertIn("```swift", content)
        finish = [c for c in chunks if c["choices"][0].get("finish_reason") == "stop"]
        self.assertEqual(len(finish), 1)
        self.assertIn("usage", finish[0])

    def test_reasoning_modes(self):
        for mode, key in (("reasoning_content", "reasoning_content"),
                          ("reasoning", "reasoning"),
                          ("thinking", "thinking")):
            with self.subTest(mode=mode):
                self.control({"reasoning_mode": mode})
                _status, _headers, data = self.chat("think please", stream=True)
                events = parse_sse(data)
                deltas = [c["choices"][0]["delta"] for c in events[:-1]
                          if c != "[DONE]"]
                reasoning = "".join(d.get(key, "") for d in deltas)
                self.assertTrue(reasoning)
                others = [k for k in ("reasoning_content", "reasoning",
                                      "thinking") if k != key]
                for d in deltas:
                    for other_key in others:
                        self.assertNotIn(other_key, d)
        with self.subTest(mode="think_tags"):
            self.control({"reasoning_mode": "think_tags"})
            _status, _headers, data = self.chat("think please", stream=True)
            events = parse_sse(data)
            content = "".join(c["choices"][0]["delta"].get("content", "")
                              for c in events[:-1] if c != "[DONE]")
            self.assertIn("<think>", content)
            self.assertIn("</think>", content)
        with self.subTest(mode="none"):
            self.control({"reasoning_mode": "none"})
            _status, _headers, data = self.chat("think please", stream=True)
            events = parse_sse(data)
            for c in events[:-1]:
                if c == "[DONE]":
                    continue
                delta = c["choices"][0]["delta"]
                for key in ("reasoning_content", "reasoning", "thinking"):
                    self.assertNotIn(key, delta)
                self.assertNotIn("<think>", delta.get("content", ""))

    def test_reasoning_mode_cli_flag(self):
        # The class server runs with the default; verify control mutation covers
        # every mode, and a CLI-driven server is covered by ReasoningFlagTests.
        self.control({"reasoning_mode": "thinking"})
        _status, _headers, data = self.chat("x", stream=False)
        self.assertIn("thinking", json.loads(data)["choices"][0]["message"])

    def test_error_fixture(self):
        status, _headers, data = self.chat("__ERROR_500__")
        self.assertJsonError(status, data, "Injected error fixture")

    def test_long_stream_fixture(self):
        _status, _headers, data = self.chat("__LONG_STREAM__", stream=True)
        events = parse_sse(data)
        self.assertEqual(events[-1], "[DONE]")
        content_chunks = [c for c in events[:-1]
                          if c != "[DONE]"
                          and c["choices"][0]["delta"].get("content")]
        self.assertEqual(len(content_chunks), 30)

    def test_midstream_error_fixture(self):
        _status, _headers, data = self.chat("__ERROR_MIDSTREAM__", stream=True)
        events = parse_sse(data)
        self.assertTrue(any("error" in e for e in events if e != "[DONE]"))
        self.assertNotIn("[DONE]", events)

    def test_vision_acknowledgement(self):
        content = [
            {"type": "text", "text": "what do you see?"},
            {"type": "image_url",
             "image_url": {"url": "data:image/jpeg;base64,/9j/4AAQSkZJRg=="}},
        ]
        status, _headers, data = self.chat(content)
        self.assertEqual(status, 200)
        message = json.loads(data)["choices"][0]["message"]
        self.assertIn("image", message["content"])

    def test_missing_messages_400(self):
        status, _headers, data = self.post_json(
            "/v1/chat/completions", {"model": CHAT_MODEL})
        self.assertJsonError(status, data, "'messages' is required")

    def test_invalid_json_400(self):
        status, _headers, data = self.srv.request(
            "POST", "/v1/chat/completions", body=b"{not json",
            headers={"Content-Type": "application/json"})
        self.assertJsonError(status, data, "Invalid JSON")


TINY_WAV = (b"RIFF\x24\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00"
            b"\x40\x1f\x00\x00\x40\x1f\x00\x00\x02\x00\x10\x00data\x00\x00\x00\x00")


class AudioTests(MockServerTestCase):

    def test_transcription_multipart(self):
        body = build_multipart(
            "mockboundary",
            [("model", "openai/whisper-large-v3-turbo"),
             ("response_format", "json")],
            [("file", "dictation.wav", TINY_WAV, "audio/wav")])
        status, _headers, data = self.srv.request(
            "POST", "/v1/audio/transcriptions", body=body,
            headers={"Content-Type":
                     "multipart/form-data; boundary=mockboundary"})
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data),
                         {"text": "Transcribed test prompt from homelab."})

    def test_transcription_missing_file_part(self):
        body = build_multipart("mockboundary",
                               [("model", "openai/whisper-large-v3-turbo")], [])
        status, _headers, data = self.srv.request(
            "POST", "/v1/audio/transcriptions", body=body,
            headers={"Content-Type":
                     "multipart/form-data; boundary=mockboundary"})
        self.assertJsonError(status, data, "file")

    def test_transcription_requires_multipart(self):
        status, _headers, data = self.post_json(
            "/v1/audio/transcriptions", {"model": "whisper"})
        self.assertJsonError(status, data, "multipart/form-data")

    def test_speech_wav(self):
        status, headers, data = self.post_json("/v1/audio/speech", {
            "model": "kokoro-82m", "input": "Hello there", "voice": "alloy",
            "response_format": "wav"})
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "audio/wav")
        self.assertTrue(data.startswith(b"RIFF"))
        self.assertIn(b"WAVE", data[:16])
        self.assertGreater(len(data), 1000)

    def test_speech_mp3(self):
        status, headers, data = self.post_json("/v1/audio/speech", {
            "model": "kokoro-82m", "input": "Hello there", "voice": "alloy",
            "response_format": "mp3"})
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "audio/mpeg")
        self.assertTrue(data.startswith(b"\xff\xfb"))
        self.assertEqual(len(data) % 417, 0)  # whole MPEG-1 Layer III frames

    def test_speech_default_is_wav(self):
        status, headers, data = self.post_json(
            "/v1/audio/speech", {"model": "kokoro-82m", "input": "hi"})
        self.assertEqual(status, 200)
        self.assertEqual(headers["Content-Type"], "audio/wav")

    def test_speech_missing_fields(self):
        status, _headers, data = self.post_json("/v1/audio/speech",
                                                {"model": "kokoro-82m"})
        self.assertJsonError(status, data, "input")

    def test_speech_unsupported_format(self):
        status, _headers, data = self.post_json("/v1/audio/speech", {
            "model": "kokoro-82m", "input": "hi", "response_format": "aac"})
        self.assertJsonError(status, data, "Unsupported response_format")


class ImageTests(MockServerTestCase):

    def test_image_b64_png(self):
        status, _headers, data = self.post_json("/v1/images/generations", {
            "model": "flux.1-dev-fp8", "prompt": "a warm homelab rack"})
        self.assertEqual(status, 200)
        obj = json.loads(data)
        self.assertGreater(obj["created"], 0)
        item = obj["data"][0]
        self.assertIn("revised_prompt", item)
        png = base64.b64decode(item["b64_json"])
        self.assertTrue(png.startswith(b"\x89PNG\r\n\x1a\n"))
        width, height = struct.unpack(">II", png[16:24])
        self.assertEqual((width, height), (64, 64))
        self.assertIn(b"IEND", png[-12:])

    def test_image_url_format(self):
        status, _headers, data = self.post_json("/v1/images/generations", {
            "model": "flux.1-dev-fp8", "prompt": "warm", "response_format": "url"})
        self.assertEqual(status, 200)
        item = json.loads(data)["data"][0]
        self.assertIn("url", item)
        path = urlparse_path(item["url"])
        status2, headers2, data2 = self.get(path)
        self.assertEqual(status2, 200)
        self.assertEqual(headers2["Content-Type"], "image/png")
        self.assertTrue(data2.startswith(b"\x89PNG\r\n\x1a\n"))

    def test_image_missing_prompt(self):
        status, _headers, data = self.post_json("/v1/images/generations",
                                                {"model": "flux.1-dev-fp8"})
        self.assertJsonError(status, data, "prompt")

    def test_image_unknown_mock_id_404(self):
        status, _headers, data = self.get("/v1/images/mock/deadbeef.png")
        self.assertJsonError(status, data, "Unknown mock image")


def urlparse_path(url):
    from urllib.parse import urlparse
    return urlparse(url).path


class RealtimeWebSocketTests(MockServerTestCase):

    def setUp(self):
        super().setUp()
        self.clients = []

    def tearDown(self):
        for client in self.clients:
            client.close()
        self.clients = []
        super().tearDown()

    def connect(self, path="/v1/realtime"):
        client = WSClient(self.srv.port, path=path)
        self.clients.append(client)
        return client

    def test_handshake_accept_hash(self):
        client = self.connect()
        self.assertIn("101", client.status_line)
        self.assertEqual(client.headers.get("sec-websocket-accept"),
                         client.expected_accept())
        self.assertEqual(client.headers.get("upgrade", "").lower(), "websocket")

    def test_session_created(self):
        client = self.connect()
        event = client.recv_event()
        self.assertEqual(event["type"], "session.created")
        self.assertEqual(event["session"]["audio"]["output"]["format"], "pcm16")
        self.assertEqual(event["session"]["audio"]["output"]["sample_rate"], 24000)

    def test_non_upgrade_request_rejected(self):
        status, _headers, data = self.get("/v1/realtime")
        self.assertJsonError(status, data, "WebSocket Upgrade")

    def test_session_update(self):
        client = self.connect()
        client.recv_event()  # session.created
        client.send_json({"type": "session.update",
                          "session": {"modalities": ["text"]}})
        event = client.recv_event()
        self.assertEqual(event["type"], "session.updated")
        self.assertEqual(event["session"]["modalities"], ["text"])

    def test_unknown_event_error(self):
        client = self.connect()
        client.recv_event()
        client.send_json({"type": "nope.nope"})
        event = client.recv_event()
        self.assertEqual(event["type"], "error")

    def test_full_response_flow(self):
        client = self.connect()
        client.recv_event()  # session.created
        audio = base64.b64encode(b"\x00\x01" * 480).decode()
        client.send_json({"type": "input_audio_buffer.append", "audio": audio})
        client.send_json({"type": "input_audio_buffer.commit"})
        committed = client.recv_event()
        self.assertEqual(committed["type"], "input_audio_buffer.committed")
        client.send_json({"type": "response.create"})
        events = client.recv_until("response.done")
        types = [e["type"] for e in events]
        self.assertIn("response.created", types)
        transcript = "".join(e["delta"] for e in events
                             if e["type"] == "response.output_audio_transcript.delta")
        self.assertIn("mock realtime voice", transcript)
        audio_deltas = [e for e in events
                        if e["type"] == "response.output_audio.delta"]
        self.assertTrue(audio_deltas)
        pcm = base64.b64decode(audio_deltas[0]["delta"])
        self.assertGreater(len(pcm), 0)
        self.assertEqual(len(pcm) % 2, 0)  # PCM16 alignment
        done = events[-1]
        self.assertEqual(done["response"]["status"], "completed")

    def test_response_cancel_stops_stream(self):
        self.control({"latency_ms": 60})
        client = self.connect()
        client.recv_event()
        client.send_json({"type": "response.create"})
        client.send_json({"type": "response.cancel"})
        events = client.recv_until("response.done")
        done = events[-1]
        self.assertEqual(done["response"]["status"], "cancelled")
        transcript_deltas = [e for e in events
                             if e["type"] == "response.output_audio_transcript.delta"]
        self.assertLess(len(transcript_deltas), 12)  # stream stopped early

    def test_ping_pong(self):
        client = self.connect()
        client.recv_event()
        client.send(b"ping!", opcode=0x9)
        # Read frames until we see the pong (server may interleave nothing else).
        while True:
            _fin, opcode, payload = client.recv_frame()
            if opcode == 0xA:
                self.assertEqual(payload, b"ping!")
                break

    def test_close_handshake(self):
        client = self.connect()
        client.recv_event()
        client.send(b"", opcode=0x8)
        event = client.recv_event()
        self.assertEqual(event["type"], "__closed__")

    def test_fragmented_message(self):
        client = self.connect()
        client.recv_event()
        complete = ('{"type": "session.update", "session": '
                    '{"modalities": ["text", "audio"]}}')
        cut = 30
        client.sock.sendall(_fragment(complete[:cut].encode(), fin=False))
        client.sock.sendall(_fragment(complete[cut:].encode(), fin=True,
                                      opcode=0x0))
        event = client.recv_event()
        self.assertEqual(event["type"], "session.updated")


def _fragment(payload, fin, opcode=0x1):
    mask = os.urandom(4)
    header = bytes([(0x80 if fin else 0x00) | opcode])
    n = len(payload)
    header += bytes([0x80 | n])
    masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    return header + mask + masked


class AuthTests(MockServerTestCase):
    server_args = ("--api-key", "s3cret")

    def test_models_without_key_401(self):
        status, _headers, data = self.get("/v1/models")
        self.assertJsonError(status, data, "API key")

    def test_models_wrong_key_401(self):
        status, _headers, _data = self.get("/v1/models",
                                           headers={"Authorization": "Bearer nope"})
        self.assertEqual(status, 401)

    def test_models_with_key_ok(self):
        status, _headers, _data = self.get(
            "/v1/models", headers={"Authorization": "Bearer s3cret"})
        self.assertEqual(status, 200)

    def test_health_exempt(self):
        status, _headers, _data = self.get("/health")
        self.assertEqual(status, 200)

    def test_chat_requires_key(self):
        status, _headers, _data = self.post_json(
            "/v1/chat/completions", {"model": CHAT_MODEL,
                                     "messages": [{"role": "user",
                                                   "content": "hi"}]})
        self.assertEqual(status, 401)


class HeaderTests(MockServerTestCase):
    server_args = ("--require-header", "X-Homelab:yes")

    def test_missing_header_401(self):
        status, _headers, data = self.get("/v1/models")
        self.assertJsonError(status, data, "X-Homelab")

    def test_wrong_value_401(self):
        status, _headers, _data = self.get("/v1/models",
                                           headers={"X-Homelab": "no"})
        self.assertEqual(status, 401)

    def test_correct_header_ok(self):
        status, _headers, _data = self.get("/v1/models",
                                           headers={"X-Homelab": "yes"})
        self.assertEqual(status, 200)


class FaultFlagTests(MockServerTestCase):
    server_args = ("--fail-endpoint", "tts", "--fail-endpoint", "models")

    def test_tts_503(self):
        status, _headers, data = self.post_json(
            "/v1/audio/speech", {"model": "kokoro-82m", "input": "hi"})
        self.assertJsonError(status, data, "Injected failure")

    def test_models_503(self):
        status, _headers, data = self.get("/v1/models")
        self.assertJsonError(status, data, "Injected failure")

    def test_chat_still_ok(self):
        status, _headers, _data = self.post_json(
            "/v1/chat/completions", {"model": CHAT_MODEL,
                                     "messages": [{"role": "user",
                                                   "content": "hi"}]})
        self.assertEqual(status, 200)


class ControlFaultTests(MockServerTestCase):

    def test_control_fail_stt(self):
        self.control({"fail_endpoints": ["stt"]})
        body = build_multipart("b", [("model", "whisper")],
                               [("file", "a.wav", TINY_WAV, "audio/wav")])
        status, _headers, data = self.srv.request(
            "POST", "/v1/audio/transcriptions", body=body,
            headers={"Content-Type": "multipart/form-data; boundary=b"})
        self.assertJsonError(status, data, "Injected failure")
        self.control({"fail_endpoints": []})
        status, _headers, data = self.srv.request(
            "POST", "/v1/audio/transcriptions", body=body,
            headers={"Content-Type": "multipart/form-data; boundary=b"})
        self.assertEqual(status, 200)

    def test_control_offline(self):
        self.control({"offline": True})
        status, _headers, data = self.get("/v1/models")
        self.assertJsonError(status, data, "offline")
        status, _headers, _data = self.get("/health")
        self.assertEqual(status, 200)  # health stays reachable
        self.control({"offline": False})
        status, _headers, _data = self.get("/v1/models")
        self.assertEqual(status, 200)

    def test_control_invalid_preset_400(self):
        status, _headers, data = self.srv.request(
            "POST", "/_mock/control", body=json.dumps({"preset": "nope"}),
            headers={"Content-Type": "application/json"})
        self.assertJsonError(status, data, "unknown preset")

    def test_control_preset_filters_models_and_endpoints(self):
        self.control({"preset": "chat-stt-images"})
        status, _headers, data = self.get("/v1/models")
        ids = {m["id"] for m in json.loads(data)["data"]}
        self.assertIn("openai/whisper-large-v3-turbo", ids)
        self.assertIn("flux.1-dev-fp8", ids)
        self.assertNotIn("kokoro-82m", ids)
        status, _headers, data = self.post_json(
            "/v1/audio/speech", {"model": "kokoro-82m", "input": "hi"})
        self.assertJsonError(status, data, "not available in preset")

    def test_control_latency(self):
        self.control({"latency_ms": 250})
        start = time.time()
        status, _headers, _data = self.get("/health")
        elapsed = time.time() - start
        self.assertEqual(status, 200)
        self.assertGreaterEqual(elapsed, 0.2)


class ReasoningFlagTests(MockServerTestCase):
    server_args = ("--reasoning-mode", "thinking")

    def test_cli_reasoning_mode(self):
        status, _headers, data = self.post_json(
            "/v1/chat/completions",
            {"model": CHAT_MODEL, "stream": True,
             "messages": [{"role": "user", "content": "hi"}]})
        self.assertEqual(status, 200)
        events = parse_sse(data)
        deltas = [c["choices"][0]["delta"] for c in events[:-1] if c != "[DONE]"]
        self.assertTrue(any("thinking" in d for d in deltas))


class PresetCliTests(MockServerTestCase):
    server_args = ("--preset", "single-model")

    def test_single_model_preset(self):
        status, _headers, data = self.get("/v1/models")
        ids = {m["id"] for m in json.loads(data)["data"]}
        self.assertEqual(ids, {"qwen3-27b-instruct-2507-q4_k_m"})

    def test_stt_route_404_under_preset(self):
        body = build_multipart("b", [], [("file", "a.wav", TINY_WAV, "audio/wav")])
        status, _headers, data = self.srv.request(
            "POST", "/v1/audio/transcriptions", body=body,
            headers={"Content-Type": "multipart/form-data; boundary=b"})
        self.assertJsonError(status, data, "not available in preset")


if __name__ == "__main__":
    unittest.main(verbosity=2)
