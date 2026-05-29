from __future__ import annotations

import json
import os
import time
import uuid
from typing import Any, AsyncIterator

import httpx
from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse

from app.envelope import format_user_reply, hermes_openai_to_envelope

app = FastAPI(title="Matrix Dispatch (Hermes → Backend)", version="0.1.0")

GATEWAY_PROXY_KEY = os.getenv("GATEWAY_PROXY_KEY", "spike-secret")
BACKEND_URL = os.getenv("BACKEND_URL", "http://assistant-gateway-stub:8080").rstrip("/")
BACKEND_MATRIX_PATH = os.getenv("BACKEND_MATRIX_PATH", "/matrix/events")
USER_REPLY_MODE = os.getenv("DISPATCH_USER_REPLY_MODE", "summary")  # summary | passthrough


def _now() -> int:
    return int(time.time())


def _auth_ok(authorization: str | None) -> bool:
    if not GATEWAY_PROXY_KEY:
        return True
    if not authorization:
        return False
    return authorization == f"Bearer {GATEWAY_PROXY_KEY}"


async def _forward_to_backend(envelope: dict[str, Any]) -> dict[str, Any]:
    headers: dict[str, str] = {"Content-Type": "application/json"}
    if GATEWAY_PROXY_KEY:
        headers["Authorization"] = f"Bearer {GATEWAY_PROXY_KEY}"
    async with httpx.AsyncClient(timeout=120.0) as client:
        resp = await client.post(
            f"{BACKEND_URL}{BACKEND_MATRIX_PATH}",
            json=envelope,
            headers=headers,
        )
        resp.raise_for_status()
        return resp.json()


def _backend_text(backend_json: dict[str, Any], envelope: dict[str, Any]) -> str:
    if USER_REPLY_MODE == "passthrough":
        return json.dumps(backend_json, ensure_ascii=False, default=str)
    if backend_json.get("type") == "text" and backend_json.get("text"):
        return str(backend_json["text"])
    return json.dumps(backend_json, ensure_ascii=False, default=str)


def _chat_completion_response(payload: dict[str, Any], text: str) -> dict[str, Any]:
    model = payload.get("model") or "matrix-dispatch"
    return {
        "id": f"chatcmpl-dispatch-{uuid.uuid4().hex[:12]}",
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
        "usage": {"prompt_tokens": 0, "completion_tokens": 0, "total_tokens": 0},
    }


async def _chat_completion_stream(payload: dict[str, Any], text: str) -> AsyncIterator[bytes]:
    model = payload.get("model") or "matrix-dispatch"
    completion_id = f"chatcmpl-dispatch-{uuid.uuid4().hex[:12]}"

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
    chunk_size = 120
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
    return {
        "status": "ok",
        "backend_url": BACKEND_URL,
        "backend_matrix_path": BACKEND_MATRIX_PATH,
        "user_reply_mode": USER_REPLY_MODE,
    }


@app.post("/v1/chat/completions", response_model=None)
async def openai_chat_completions(
    request: Request,
    authorization: str | None = Header(default=None),
    x_hermes_session_id: str | None = Header(default=None),
) -> JSONResponse | StreamingResponse:
    if not _auth_ok(authorization):
        raise HTTPException(status_code=401, detail="Invalid or missing bearer token")

    payload = await request.json()
    envelope = hermes_openai_to_envelope(payload, session_id=x_hermes_session_id)

    try:
        backend_json = await _forward_to_backend(envelope)
    except httpx.HTTPError as exc:
        raise HTTPException(status_code=502, detail=f"Backend error: {exc}") from exc

    backend_line = _backend_text(backend_json, envelope)
    reply = format_user_reply(envelope, backend_line)

    if bool(payload.get("stream")):
        return StreamingResponse(
            _chat_completion_stream(payload, reply),
            media_type="text/event-stream",
        )
    return JSONResponse(_chat_completion_response(payload, reply))


@app.post("/chat/completions", response_model=None)
async def openai_alias(
    request: Request,
    authorization: str | None = Header(default=None),
    x_hermes_session_id: str | None = Header(default=None),
) -> JSONResponse | StreamingResponse:
    return await openai_chat_completions(request, authorization, x_hermes_session_id)
