# Результаты spike Hermes Matrix Gateway

## 1. Окружение

| Параметр | Значение |
|---|---|
| Дата проверки | 2026-05-28 |
| Matrix homeserver | http://localhost:18008 (server_name localhost) |
| Matrix-клиент | Element http://localhost:8081 |
| Hermes version | hermes-agent[matrix] (Dockerfile pip) |
| Docker host OS | Microsoft Windows NT 10.0.26200.0 |
| E2EE включено | true (`.env` MATRIX_ENCRYPTION=true); DM created with megolm |

## 2. Проверка штатного proxy mode

| Поле | Передается штатно | Нужно доработать | Комментарий |
|---|---|---|---|
| text | PASS | | В `messages[].role=user.content` (текст сообщения) |
| matrix_user_id | PARTIAL | да | Только localpart `tester` в system context, не `@tester:localhost` |
| room_id | PARTIAL | да | `!room:localhost` только внутри system prompt, не отдельное JSON-поле |
| event_id | FAIL | да | Не передаётся в OpenAI payload |
| thread_id | FAIL | да | Не передаётся |
| media local_path | FAIL | да | Не наблюдалось для text-сценария |
| mime_type | FAIL | да | — |
| voice flag | FAIL | да | — |
| encrypted media | N/A | | Не тестировалось (только text) |
| response text | PASS | | Stub echo доставлен в group (plaintext); DM — megolm-события от бота |
| response audio | N/A | | Не тестировалось |
| response file | N/A | | Не тестировалось |

Дополнительно в headers: `X-Hermes-Session-Id` **PASS**; `X-Hermes-Session-Key` отсутствует. Запросы с `stream: true`.

## 3. Сценарии

| Сценарий | Статус | Фактический результат | Что доработать |
|---|---|---|---|
| Текст в DM | PASS | Stub `openai_chat_completions` ×1; бот: reaction + encrypted reply + in_reply_to | Явные `matrix_user_id`/`event_id` в proxy payload |
| Текст в E2EE-комнате | PARTIAL | Комната DM с `m.megolm.v1.aes-sha2`; ответ бота — `m.room.encrypted` | Автопроверка plaintext через CS API без ключей tester; проверить в Element |
| Групповая комната | PASS | Public room `!HELErycGPiuPQpPyOr:localhost`, invite bot, mention → stub + 2 события бота | — |
| Mention gating | PASS | `MATRIX_REQUIRE_MENTION=true`; group с `@hermes_bot:localhost` → stub вызван | DM: mention в body + `m.mentions` |
| Matrix thread | N/A | | Не запускалось |
| Изображение | N/A | | |
| Изображение с подписью | N/A | | |
| Voice message | N/A | | |
| STT | N/A | | |
| TTS-ответ | N/A | | |
| Файл входящий | N/A | | |
| Файл исходящий | N/A | | |

## 4. Фактические payload

### 4.1. Текст

Пример DM (после `scripts/matrix_integration_test.ps1`, поля без секретов):

```json
{
  "kind": "openai_chat_completions",
  "x_hermes_session_id": "20260528_164415_998a66c1",
  "payload": {
    "model": "hermes-agent",
    "stream": true,
    "messages": [
      {
        "role": "system",
        "content": "## Current Session Context\n\n**Source:** Matrix (DM with tester)\n**User:** tester\n**Connected Platforms:** ...\n**Delivery options...** `!WTfdBCTPoKAJWbsJBk:localhost` ..."
      },
      {
        "role": "user",
        "content": "Spike integration DM ping 23:44:14"
      }
    ]
  }
}
```

Пример group (mention):

```json
{
  "kind": "openai_chat_completions",
  "x_hermes_session_id": "20260528_164449_2c426d7e",
  "payload": {
    "model": "hermes-agent",
    "stream": true,
    "messages": [
      {
        "role": "system",
        "content": "... Back to this chat (!HELErycGPiuPQpPyOr:localhost) ..."
      },
      {
        "role": "user",
        "content": "Spike group test mention 23:44:48"
      }
    ]
  }
}
```

### 4.2. Изображение

```json

```

### 4.3. Voice

```json

```

### 4.4. Thread

```json

```

## 5. Итоговое решение

Выбрано решение:

```text
B (предварительно)
```

Описание решения:

```text
MatrixAdapter Hermes подключается и вызывает штатный proxy mode.
Payload OpenAI содержит текст и контекст комнаты в system message, но не нормализованные matrix_user_id / room_id / event_id.
Для MVP нужен расширенный dispatch → /matrix/events (или доработка proxy).
```

## 6. Минимальная доработка Hermes

```text
Добавить в тело proxy-запроса (или отдельный envelope): matrix_user_id, room_id, event_id, thread_id, media metadata.
Либо использовать POST /matrix/events из custom dispatch слоя.
```

## 7. Вывод для ТЗ на MVP

```text
Hermes пригоден как Matrix edge-layer для текста и ответов (в т.ч. E2EE outbound).
Штатный GATEWAY_PROXY_URL недостаточен для контракта Assistant Gateway без парсинга system prompt.
```
