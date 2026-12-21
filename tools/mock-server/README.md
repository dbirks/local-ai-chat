# Mock OpenAI-Compatible Server

Zero-dependency Python 3 server implementing all 6 OpenAI-compatible endpoints plus LiteLLM `/model/info`, RFC 6455 WebSocket `/v1/realtime`, and runtime fault injection (`/_mock/control`).

## Usage

```bash
python3 tools/mock-server/server.py --port 8089
```

Flags: `--host`, `--port` (`0` prints `MOCK_SERVER_PORT=<port>`), `--preset` (`all`, `chat-only`, `chat-stt`, `chat-stt-images`, `chat-realtime`, `single-model`), `--api-key`, `--require-header Name:Value`, `--reasoning-mode` (`reasoning_content`, `reasoning`, `thinking`, `think_tags`, `none`), `--latency-ms`, `--fail-endpoint`, `--tls-cert`, `--tls-key`.

## Tests

```bash
python3 -m unittest discover -s tools/mock-server -v
```
