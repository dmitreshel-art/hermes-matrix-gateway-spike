# Hermes Matrix Gateway Spike

Проект для технической проверки Hermes Matrix Gateway перед разработкой корпоративной платформы персональных ИИ-агентов с доступом через Matrix.

Цель spike — проверить, можно ли использовать Hermes как Matrix edge-layer: Matrix sync, E2EE, получение текста/медиа/voice, передача события во внешний backend и отправка ответа обратно в Matrix.

## 1. Что входит в проект

```text
hermes_matrix_gateway_spike/
  docker-compose.yml
  .env.example
  services/
    hermes-matrix-gateway/
      Dockerfile
    assistant-gateway-stub/
      Dockerfile
      requirements.txt
      app/main.py
  scripts/
    curl_openai_proxy_test.sh
    curl_matrix_envelope_test.sh
    show_logs.sh
  docs/
    check-list.md
    results-template.md
    target-contract.md
```

## 2. Режимы проверки

### Режим 1. Штатный Hermes proxy mode

Hermes запускается как gateway и получает переменные:

```text
GATEWAY_PROXY_URL=http://assistant-gateway-stub:8080
GATEWAY_PROXY_KEY=spike-secret
```

Stub реализует OpenAI-compatible endpoint:

```text
POST /v1/chat/completions
```

Он логирует весь фактический payload, headers и `X-Hermes-Session-Id` / `X-Hermes-Session-Key`, если Hermes их передает.

Этот режим нужен, чтобы понять, что штатный proxy mode реально отправляет наружу.

### Режим 2. Matrix dispatch layer (рекомендуется)

Сервис `matrix-dispatch` принимает штатный Hermes proxy (`POST /v1/chat/completions`), собирает нормализованный envelope и шлёт на stub:

```text
Hermes → matrix-dispatch:8090 → POST /matrix/events → assistant-gateway-stub
```

Подробнее: [docs/dispatch-layer.md](docs/dispatch-layer.md).

В `.env`:

```text
GATEWAY_PROXY_URL=http://matrix-dispatch:8090
STUB_RESPONSE_MODE=ack
```

### Режим 3. Прямой proxy на stub (legacy)

Stub также реализует `POST /v1/chat/completions` — Hermes шлёт туда OpenAI-формат напрямую (без нормализации).

## 3. Подготовка

Скопировать переменные окружения:

```bash
cp .env.example .env
```

Заполнить:

```text
MATRIX_HOMESERVER
MATRIX_ACCESS_TOKEN
MATRIX_USER_ID
MATRIX_ALLOWED_USERS
MATRIX_ALLOWED_ROOMS
```

Дополнительно рекомендуется заполнить:

```text
MATRIX_REQUIRE_MENTION
MATRIX_FREE_RESPONSE_ROOMS
MATRIX_AUTO_THREAD
MATRIX_DM_MENTION_THREADS
MATRIX_REACTIONS
MATRIX_RECOVERY_KEY
```

`MATRIX_ALLOWED_USERS` рекомендуется держать строго ограниченным. Если пользователь не входит в allow-list, gateway будет игнорировать сообщения.

`MATRIX_RECOVERY_KEY` полезен для E2EE с cross-signing: помогает автоматически верифицировать устройство бота после перезапуска и снижает риск проблем с расшифровкой в Element.

Для E2EE важно не терять volume:

```text
hermes_matrix_store
```

В нем хранится состояние Matrix-устройства и crypto store.

## 4. Запуск

```bash
docker compose up --build
```

Проверить stub:

```bash
curl http://localhost:8080/health
```

Посмотреть последние события:

```bash
curl http://localhost:8080/debug/events?limit=20
```

Очистить лог событий:

```bash
curl -X POST http://localhost:8080/debug/clear
```

## 5. Локальная проверка stub без Matrix

Проверить OpenAI-compatible endpoint:

```bash
./scripts/curl_openai_proxy_test.sh
```

Проверить расширенный envelope endpoint:

```bash
./scripts/curl_matrix_envelope_test.sh
```

Показать логи контейнера:

```bash
./scripts/show_logs.sh
```

## 6. Проверка через Matrix

После запуска:

1. Открыть Element или другой Matrix-клиент.
2. Написать боту в DM.
3. Проверить ответ бота.
4. Открыть `http://localhost:8080/debug/events?limit=20`.
5. Зафиксировать фактический payload в `docs/results-template.md`.

Затем проверить:

```text
1. текст в DM;
2. текст в E2EE-комнате;
3. групповой чат;
4. mention gating;
5. thread;
6. изображение;
7. изображение с подписью;
8. voice message;
9. файл;
10. отправку ответа обратно.
```

## 7. Что фиксировать по итогам

Главная таблица:

| Поле | Передается штатно | Нужно доработать |
|---|---|---|
| text |  |  |
| matrix_user_id |  |  |
| room_id |  |  |
| event_id |  |  |
| thread_id |  |  |
| media local_path |  |  |
| mime_type |  |  |
| voice flag |  |  |
| encrypted media |  |  |
| response text |  |  |
| response audio |  |  |
| response file |  |  |

Если штатный Hermes proxy mode не передает `matrix_user_id`, `room_id`, `event_id`, `thread_id` и media paths, итоговое решение — расширять dispatch слой Hermes.

## 8. Ожидаемое решение после spike

Ожидаемое решение:

```text
Hermes MatrixAdapter используется как основа Matrix edge-layer.
Штатный proxy mode проверяется, но не считается достаточным заранее.
Для продукта реализуется расширенный dispatch слой Hermes → Assistant Gateway.
Агентская логика, маршрутизация, память и инструменты остаются в нашем backend.
```
