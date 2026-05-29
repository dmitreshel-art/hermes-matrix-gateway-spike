from __future__ import annotations

import re
from typing import Any

ROOM_ID_RE = re.compile(r"(![^\s\)\]]+:[^\s\)\]]+)")


def _clean_token(value: str) -> str:
    return value.strip().rstrip(")*.,;]")
VOICE_TRANSCRIPT_RE = re.compile(
    r"Here's what they said:\s*\"([^\"]+)\"",
    re.IGNORECASE,
)
MEDIA_PATH_RE = re.compile(r"(/data/media/cache/[^\s\"'<>]+)")
SERVER_NAME_RE = re.compile(r"@([\w.-]+):(\S+)")


def _last_user_message(messages: list[dict[str, Any]]) -> tuple[str, list[dict[str, Any]]]:
    """Return text and multimodal parts from the last user turn."""
    for msg in reversed(messages):
        if msg.get("role") != "user":
            continue
        content = msg.get("content", "")
        if isinstance(content, str):
            return content.strip(), []
        if isinstance(content, list):
            texts: list[str] = []
            parts: list[dict[str, Any]] = []
            for item in content:
                if not isinstance(item, dict):
                    continue
                parts.append(item)
                t = item.get("type", "")
                if t in {"text", "input_text"}:
                    texts.append(str(item.get("text", "")))
            return " ".join(x for x in texts if x).strip(), parts
        return str(content).strip(), []
    return "", []


def _parse_system_context(system_text: str) -> dict[str, Any]:
    room_id = None
    rooms = [_clean_token(r) for r in ROOM_ID_RE.findall(system_text)]
    if rooms:
        room_id = rooms[-1]

    matrix_user_id = None
    is_direct = "DM with" in system_text or "(DM " in system_text
    user_match = re.search(r"\*\*User:\*\*\s*([^\s\)\n*]+)", system_text)
    if not user_match:
        user_match = re.search(r"DM with\s+([^\s\)\n]+)", system_text, re.I)
    if user_match:
        localpart = _clean_token(user_match.group(1))
        server = "localhost"
        sm = SERVER_NAME_RE.search(system_text)
        if sm:
            server = _clean_token(sm.group(2))
        elif room_id and ":" in room_id:
            server = room_id.rsplit(":", 1)[-1]
        matrix_user_id = f"@{localpart}:{server}"

    return {
        "room_id": room_id,
        "matrix_user_id": matrix_user_id,
        "metadata": {
            "encrypted": "encrypted" in system_text.lower() or "megolm" in system_text.lower(),
            "is_direct": is_direct,
            "is_thread": "thread" in system_text.lower(),
        },
    }


def _detect_message_type(text: str, media_paths: list[str], parts: list[dict[str, Any]]) -> str:
    lower = text.lower()
    if VOICE_TRANSCRIPT_RE.search(text) or any(
        p.get("type") in {"input_audio", "audio"} for p in parts
    ):
        return "voice"
    for p in parts:
        if p.get("type") in {"image_url", "input_image"}:
            return "image"
    for path in media_paths:
        pl = path.lower()
        if pl.endswith((".png", ".jpg", ".jpeg", ".gif", ".webp")):
            return "image"
        if pl.endswith((".ogg", ".opus", ".m4a", ".mp3", ".wav")):
            return "voice"
        if pl.endswith((".pdf", ".doc", ".docx", ".zip")):
            return "file"
    if media_paths:
        return "file"
    return "text"


def _build_media_entries(paths: list[str], message_type: str) -> list[dict[str, Any]]:
    import mimetypes
    from pathlib import Path

    entries: list[dict[str, Any]] = []
    for raw in paths:
        p = Path(raw)
        mime, _ = mimetypes.guess_type(str(p))
        kind = "audio" if message_type == "voice" else message_type
        if kind == "text":
            kind = "file"
        entry: dict[str, Any] = {
            "kind": kind,
            "mime_type": mime or "application/octet-stream",
            "local_path": str(raw),
            "original_name": p.name,
        }
        if message_type == "voice":
            entry["is_voice_message"] = True
        entries.append(entry)
    return entries


def hermes_openai_to_envelope(
    payload: dict[str, Any],
    *,
    session_id: str | None = None,
    event_id: str | None = None,
) -> dict[str, Any]:
    """Map Hermes proxy OpenAI body → target-contract envelope for Assistant Gateway."""
    messages = payload.get("messages") or []
    system_parts = [
        str(m.get("content", ""))
        for m in messages
        if m.get("role") == "system" and isinstance(m.get("content"), str)
    ]
    system_text = "\n".join(system_parts)
    ctx = _parse_system_context(system_text)

    user_text, user_parts = _last_user_message(messages)
    voice_match = VOICE_TRANSCRIPT_RE.search(user_text)
    transcript = voice_match.group(1).strip() if voice_match else None

    blob = str(payload)
    media_paths = list(dict.fromkeys(MEDIA_PATH_RE.findall(blob)))

    message_type = _detect_message_type(user_text, media_paths, user_parts)
    clean_text = transcript or user_text
    if voice_match and transcript:
        # Keep caption if user sent voice + text beyond the STT wrapper.
        message_type = "voice"

    room_id = ctx.get("room_id") or ""
    matrix_user_id = ctx.get("matrix_user_id") or ""
    meta = ctx.get("metadata") or {}

    session = session_id or (
        f"matrix:{matrix_user_id}:{room_id}" if matrix_user_id and room_id else None
    )

    envelope: dict[str, Any] = {
        "platform": "matrix",
        "matrix_user_id": matrix_user_id,
        "room_id": room_id,
        "event_id": event_id,
        "thread_id": None,
        "session_id": session,
        "message_type": message_type,
        "text": clean_text or None,
        "media": _build_media_entries(media_paths, message_type),
        "metadata": meta,
    }
    if transcript:
        envelope["metadata"]["stt_transcript"] = transcript
        envelope["metadata"]["stt_source"] = "hermes_gateway"
    return envelope


def format_user_reply(envelope: dict[str, Any], backend_text: str) -> str:
    """Short Matrix-facing line (not raw JSON)."""
    user = envelope.get("matrix_user_id") or "?"
    room = envelope.get("room_id") or "?"
    mtype = envelope.get("message_type") or "text"
    text = envelope.get("text") or ""
    preview = text if len(text) <= 120 else text[:117] + "..."
    return (
        f"→ backend ({mtype})\n"
        f"user: {user}\n"
        f"room: {room}\n"
        f"text: {preview}\n\n"
        f"{backend_text}"
    )
