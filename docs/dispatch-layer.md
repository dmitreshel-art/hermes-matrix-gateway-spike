# Matrix dispatch layer (Hermes → backend)

## Зачем

Штатный Hermes `GATEWAY_PROXY_URL` шлёт на backend **OpenAI Chat Completions** с system prompt агента и историей. Для Assistant Gateway нужен **нормализованный envelope** ([target-contract.md](target-contract.md)).

Сервис **`matrix-dispatch`** стоит между Hermes и stub/backend:

```text
Matrix → Hermes (E2EE, media cache, STT) → matrix-dispatch:8090
  → POST /matrix/events → assistant-gateway-stub (или prod backend)
  → короткий ответ в Matrix
```

## STT без агентской логики

Расшифровка голоса выполняется **в Hermes** (`_enrich_message_with_transcription`) до proxy, если настроен STT (например `OPENAI_API_KEY` в контейнере `hermes-matrix-gateway`).

Dispatch вытаскивает транскрипт из текста вида:

```text
[The user sent a voice message~ Here's what they said: "..."]
```

и кладёт в envelope:

- `text` — транскрипт
- `message_type` — `voice`
- `metadata.stt_transcript`, `metadata.stt_source=hermes_gateway`

Агентский runtime при этом **не** вызывается — только gateway + dispatch + stub.

## Переменные

| Переменная | Назначение |
|------------|------------|
| `GATEWAY_PROXY_URL` | Hermes → `http://matrix-dispatch:8090` |
| `BACKEND_URL` | Dispatch → stub, напр. `http://assistant-gateway-stub:8080` |
| `STUB_RESPONSE_MODE=ack` | Короткий ack на `/matrix/events` |
| `DISPATCH_USER_REPLY_MODE` | `summary` (читаемо в Matrix) или `passthrough` (сырой JSON backend) |

## Ответ в Element

В режиме `summary` пользователь видит, например:

```text
→ backend (text)
user: @tester:localhost
room: !xxx:localhost
text: привет

stub: envelope ok | type=text | user=... | room=... | text='привет'
```

Лог полного envelope: `http://localhost:8080/debug/events` (kind=`matrix_event_envelope`).
