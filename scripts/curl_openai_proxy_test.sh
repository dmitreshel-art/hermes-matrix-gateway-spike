#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
TOKEN="${GATEWAY_PROXY_KEY:-spike-secret}"

curl -sS -X POST "${BASE_URL}/v1/chat/completions" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -H "X-Hermes-Session-Id: local-test-session" \
  -d '{
    "model": "spike-test",
    "stream": false,
    "messages": [
      {"role": "user", "content": "Проверка штатного proxy endpoint"}
    ]
  }' | python -m json.tool
