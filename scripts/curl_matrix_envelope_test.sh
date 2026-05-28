#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
TOKEN="${GATEWAY_PROXY_KEY:-spike-secret}"

curl -sS -X POST "${BASE_URL}/matrix/events" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d '{
    "platform": "matrix",
    "matrix_user_id": "@ivan:matrix.company.ru",
    "room_id": "!room:matrix.company.ru",
    "event_id": "$event_id",
    "thread_id": null,
    "session_id": "matrix:@ivan:matrix.company.ru:!room:matrix.company.ru",
    "message_type": "text",
    "text": "Проверка расширенного Matrix Event Envelope",
    "media": [],
    "metadata": {
      "encrypted": true,
      "is_direct": true,
      "is_thread": false
    }
  }' | python -m json.tool
