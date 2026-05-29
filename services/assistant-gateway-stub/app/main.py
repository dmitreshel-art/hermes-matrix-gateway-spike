from __future__ import annotations

import json
import os
import time
import uuid
from pathlib import Path
from typing import Any, AsyncIterator

from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse

app = FastAPI(title="Hermes Matrix Gateway Spike Stub", version="0.1.0")

EVENT_LOG_PATH = Path(os.getenv("EVENT_LOG_PATH", "/data/logs/events.jsonl"))
MEDIA_ROOT = Path(os.getenv("MEDIA_ROOT", "/data/media/cache"))
GATEWAY_PROXY_KEY = os.getenv("GATEWAY_PROXY_KEY", "spike-secret")
STUB_RESPONSE_MODE = os.getenv("STUB_RESPONSE_MODE", "echo")

SENSITIVE_HEADERS = {"authorization", "cookie", "x-api-key"}


def _now() -> int:
    return int(time.time())


def _ensure_dirs() -> None:
    EVENT_LOG_PATH.parent.mkdir(parents=True, exist_ok=True)
    MEDIA_ROOT.mkdir(parents=True, exist_ok=True)


def _safe_headers(headers: dict[str, str]) -> dict[str, str]:
    result: dict[str, str] = {}
    for key, value in headers.items():
        if key.lower() in SENSITIVE_HEADERS:
            result[key] = "<redacted>"
        else:
            result[key] = value
    return result


def _append_event(entry: dict[str, Any]) -> None:
    _ensure_dirs()
    with EVENT_LOG_PATH.open("a", encoding="utf-8") as fh:
        fh.write(json.dumps(entry, ensure_ascii=False, default=str) + "\n")


def _read_recent_events(limit: int = 50) -> list[dict[str, Any]]:
    if not EVENT_LOG_PATH.exists():
        return []
    lines = EVENT_LOG_PATH.read_text(encoding="utf-8").splitlines()[-limit:]
    events: list[dict[str, Any]] = []
    for line in lines:
        try:
            events.append(json.loads(line))
        except json.JSONDecodeError:
            events.append({"raw": line})
    return events


def _auth_ok(authorization: str | None) -> bool:
    if not GATEWAY_PROXY_KEY:
        return True
    if not authorization:
        return False
    return authorization == f"Bearer {GATEWAY_PROXY_KEY}"


def _extract_openai_text(payload: dict[str, Any]) -> str:
    messages = payload.get("messages") or []
    parts: list[str] = []
    for message in messages:
        role = message.get("role", "unknown")
        content = message.get("content", "")
        if isinstance(content, str):
            parts.append(f"{role}: {content}")
        elif isinstance(content, list):
            flat: list[str] = []
            for item in content:
                if isinstance(item, dict):
                    if item.get("type") in {"text", "input_text"}:
                        flat.append(str(item.get("text", "")))
                    elif item.get("type") in {"image_url", "input_image"}:
                        flat.append("<image>")
                    elif item.get("type"):
                        flat.append(f"<{item.get('type')}>")
                else:
                    flat.append(str(item))
            parts.append(f"{role}: " + " ".join(x for x in flat if x))
        else:
            parts.append(f"{role}: {content!r}")
    return "\n".join(parts).strip()


def _media_status(media: Any) -> list[dict[str, Any]]:
    if not isinstance(media, list):
        return []

    statuses: list[dict[str, Any]] = []
    root = MEDIA_ROOT.resolve()
    for item in media:
        if not isinstance(item, dict):
            continue
        local_path_raw = item.get("local_path") or item.get("path")
        status: dict[str, Any] = {
            "kind": item.get("kind"),
            "mime_type": item.get("mime_type"),
            "local_path": local_path_raw,
            "exists": False,
            "size_bytes": None,
            "error": None,
        }
        if local_path_raw:
            try:
                p = Path(str(local_path_raw)).resolve()
                if root not in p.parents and p != root:
                    raise ValueError(f"path is outside MEDIA_ROOT: {root}")
                if p.exists() and p.is_file():
                    status["exists"] = True
                    status["size_bytes"] = p.stat().st_size
            except Exception as exc:  # noqa: BLE001 - debug endpoint by design
                status["error"] = str(exc)
        statuses.append(status)
    return statuses


def _passthrough_text(payload: dict[str, Any]) -> str:
    """Return the inbound body unchanged (no stub prefixes or formatting)."""
    return json.dumps(payload, ensure_ascii=False, default=str)


def _envelope_ack_text(payload: dict[str, Any]) -> str:
    """Short backend ack for normalized Matrix envelope (no OpenAI noise)."""
    media = payload.get("media") or []
    media_note = f", media={len(media)}" if media else ""
    stt = (payload.get("metadata") or {}).get("stt_transcript")
    stt_note = f", stt=\"{stt[:80]}\"" if stt else ""
    return (
        f"stub: envelope ok | type={payload.get('message_type')} | "
        f"user={payload.get('matrix_user_id')} | room={payload.get('room_id')} | "
        f"text={payload.get('text')!r}{media_note}{stt_note}"
    )


def _build_stub_text(payload: dict[str, Any], *, mode: str, session_id: str | None = None) -> str:
    if mode == "passthrough":
        return _passthrough_text(payload)

    if mode == "ack" and ("matrix_user_id" in payload or payload.get("platform") == "matrix"):
        return _envelope_ack_text(payload)

    if mode == "text":
        return "Hermes spike stub: сообщение получено."

    if mode != "echo":
        return _passthrough_text(payload)

    if "matrix_user_id" in payload or "platform" in payload:
        media = _media_status(payload.get("media"))
        return (
            "Hermes spike stub: Matrix Event Envelope получен.\n"
            f"user={payload.get('matrix_user_id')}\n"
            f"room={payload.get('room_id')}\n"
            f"thread={payload.get('thread_id')}\n"
            f"type={payload.get('message_type')}\n"
            f"media_count={len(media)}\n"
            f"media_status={json.dumps(media, ensure_ascii=False)}"
        )

    text = _extract_openai_text(payload)
    return (
        "Hermes spike stub: OpenAI-compatible request получен.\n"
        f"session={session_id or '<none>'}\n"
        f"model={payload.get('model', '<none>')}\n"
        f"stream={payload.get('stream', False)}\n"
        f"messages=\n{text[:2000]}"
    )


def _chat_completion_response(payload: dict[str, Any], text: str) -> dict[str, Any]:
    model = payload.get("model") or "hermes-spike-stub"
    return {
        "id": f"chatcmpl-spike-{uuid.uuid4().hex[:12]}",
        "object": "chat.completion",
        "created": _now(),
        "model": model,
        "choices": [
            {
                "index": 0,
                "message": {"role": "assistant", "content": text},
                "finish_reason": "stop",
            }
        ],
        "usage": {
            "prompt_tokens": 0,
            "completion_tokens": 0,
            "total_tokens": 0,
        },
    }


async def _chat_completion_stream(payload: dict[str, Any], text: str) -> AsyncIterator[bytes]:
    model = payload.get("model") or "hermes-spike-stub"
    completion_id = f"chatcmpl-spike-{uuid.uuid4().hex[:12]}"

    def sse(obj: dict[str, Any] | str) -> bytes:
        if isinstance(obj, str):
            return f"data: {obj}\n\n".encode("utf-8")
        return ("data: " + json.dumps(obj, ensure_ascii=False) + "\n\n").encode("utf-8")

    yield sse(
        {
            "id": completion_id,
            "object": "chat.completion.chunk",
            "created": _now(),
            "model": model,
            "choices": [{"index": 0, "delta": {"role": "assistant"}, "finish_reason": None}],
        }
    )

    # Small chunks help verify whether Hermes handles streaming or waits for completion.
    chunk_size = 80
    for i in range(0, len(text), chunk_size):
        yield sse(
            {
                "id": completion_id,
                "object": "chat.completion.chunk",
                "created": _now(),
                "model": model,
                "choices": [
                    {
                        "index": 0,
                        "delta": {"content": text[i : i + chunk_size]},
                        "finish_reason": None,
                    }
                ],
            }
        )

    yield sse(
        {
            "id": completion_id,
            "object": "chat.completion.chunk",
            "created": _now(),
            "model": model,
            "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
        }
    )
    yield sse("[DONE]")


@app.get("/health")
def health() -> dict[str, Any]:
    _ensure_dirs()
    return {
        "status": "ok",
        "event_log_path": str(EVENT_LOG_PATH),
        "media_root": str(MEDIA_ROOT),
        "stub_response_mode": STUB_RESPONSE_MODE,
    }


@app.get("/debug/events")
def debug_events(limit: int = 50) -> dict[str, Any]:
    limit = max(1, min(limit, 500))
    return {"events": _read_recent_events(limit)}


@app.post("/debug/clear")
def debug_clear() -> dict[str, Any]:
    _ensure_dirs()
    EVENT_LOG_PATH.write_text("", encoding="utf-8")
    return {"status": "cleared"}


@app.get("/debug/media")
def debug_media(path: str) -> dict[str, Any]:
    root = MEDIA_ROOT.resolve()
    p = Path(path).resolve()
    if root not in p.parents and p != root:
        raise HTTPException(status_code=400, detail=f"Path is outside MEDIA_ROOT: {root}")
    if not p.exists():
        raise HTTPException(status_code=404, detail="File not found")
    return {
        "path": str(p),
        "exists": True,
        "is_file": p.is_file(),
        "size_bytes": p.stat().st_size if p.is_file() else None,
    }


@app.post("/v1/chat/completions", response_model=None)
async def openai_chat_completions(
    request: Request,
    authorization: str | None = Header(default=None),
    x_hermes_session_id: str | None = Header(default=None),
    x_hermes_session_key: str | None = Header(default=None),
) -> JSONResponse | StreamingResponse:
    if not _auth_ok(authorization):
        raise HTTPException(status_code=401, detail="Invalid or missing bearer token")

    payload = await request.json()
    entry = {
        "kind": "openai_chat_completions",
        "timestamp": _now(),
        "path": str(request.url.path),
        "headers": _safe_headers(dict(request.headers)),
        "x_hermes_session_id": x_hermes_session_id,
        "x_hermes_session_key": x_hermes_session_key,
        "payload": payload,
        "extracted_text": _extract_openai_text(payload),
    }
    _append_event(entry)

    text = _build_stub_text(payload, mode=STUB_RESPONSE_MODE, session_id=x_hermes_session_id)
    if bool(payload.get("stream")):
        return StreamingResponse(_chat_completion_stream(payload, text), media_type="text/event-stream")
    return JSONResponse(_chat_completion_response(payload, text))


@app.post("/chat/completions", response_model=None)
async def openai_chat_completions_alias(request: Request, authorization: str | None = Header(default=None)) -> JSONResponse | StreamingResponse:
    # Compatibility alias for clients that call /chat/completions directly.
    return await openai_chat_completions(request, authorization=authorization)


@app.post("/matrix/events")
async def matrix_events(request: Request, authorization: str | None = Header(default=None)) -> JSONResponse:
    # Extended contract endpoint for the custom Hermes dispatch layer.
    if GATEWAY_PROXY_KEY and authorization and not _auth_ok(authorization):
        raise HTTPException(status_code=401, detail="Invalid bearer token")

    payload = await request.json()
    media = _media_status(payload.get("media"))
    entry = {
        "kind": "matrix_event_envelope",
        "timestamp": _now(),
        "path": str(request.url.path),
        "headers": _safe_headers(dict(request.headers)),
        "payload": payload,
        "media_status": media,
    }
    _append_event(entry)

    text = _build_stub_text(payload, mode=STUB_RESPONSE_MODE)
    return JSONResponse({"type": "text", "text": text, "debug": {"media_status": media}})


@app.post("/{full_path:path}")
async def catch_all_post(full_path: str, request: Request) -> JSONResponse:
    # Helps discover the actual endpoint path used by Hermes if documentation/config differs.
    try:
        payload: Any = await request.json()
    except Exception:  # noqa: BLE001 - debug endpoint by design
        payload = await request.body()
        payload = payload.decode("utf-8", errors="replace")

    entry = {
        "kind": "catch_all_post",
        "timestamp": _now(),
        "path": f"/{full_path}",
        "headers": _safe_headers(dict(request.headers)),
        "payload": payload,
    }
    _append_event(entry)
    return JSONResponse({"status": "received", "path": f"/{full_path}"})
