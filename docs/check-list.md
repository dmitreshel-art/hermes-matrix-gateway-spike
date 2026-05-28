# Чек-лист spike Hermes Matrix Gateway

## 1. Базовый запуск

- [ ] `.env` заполнен.
- [ ] Проверены обязательные параметры: `MATRIX_HOMESERVER`, `MATRIX_ACCESS_TOKEN` (или `MATRIX_PASSWORD`), `MATRIX_ALLOWED_USERS`.
- [ ] Проверены параметры поведения: `MATRIX_REQUIRE_MENTION`, `MATRIX_FREE_RESPONSE_ROOMS`, `MATRIX_AUTO_THREAD`, `MATRIX_DM_MENTION_THREADS`, `MATRIX_REACTIONS`.
- [ ] Для E2EE при необходимости задан `MATRIX_RECOVERY_KEY`.
- [ ] `docker compose up --build` выполняется без ошибки.
- [ ] `assistant-gateway-stub` отвечает на `/health`.
- [ ] `hermes-matrix-gateway` подключается к Matrix.
- [ ] Бот виден в Matrix-клиенте.

## 2. Штатный proxy mode

- [ ] Hermes вызывает `POST /v1/chat/completions`.
- [ ] Stub получает headers.
- [ ] Stub получает body.
- [ ] Stub получает `X-Hermes-Session-Id`, если Hermes его передает.
- [ ] Stub возвращает обычный JSON-ответ.
- [ ] Stub возвращает streaming-ответ при `stream=true`.
- [ ] Ответ доходит до Matrix.

## 3. Текст

- [ ] Текст в DM принят.
- [ ] Текст в E2EE DM принят.
- [ ] Ответ в E2EE DM отправлен.
- [ ] После перезапуска контейнера E2EE продолжает работать.

## 4. Группы и threads

- [ ] В групповой комнате виден фактический отправитель.
- [ ] Сообщения разных пользователей не смешиваются.
- [ ] Mention gating работает: при `MATRIX_REQUIRE_MENTION=true` бот отвечает только на mention в room.
- [ ] Free-response комнаты работают: `MATRIX_FREE_RESPONSE_ROOMS` позволяет отвечать без mention.
- [ ] Thread metadata доступна или понятен участок для доработки.
- [ ] Auto-threading проверен: при `MATRIX_AUTO_THREAD=true` ответы уходят в thread.
- [ ] Поведение DM mention threads проверено: `MATRIX_DM_MENTION_THREADS`.
- [ ] Реакции во время обработки проверены: `MATRIX_REACTIONS=true/false`.

## 5. Медиа

- [ ] Изображение скачано.
- [ ] Encrypted image расшифровано.
- [ ] Local path доступен контейнеру stub.
- [ ] MIME type определен.
- [ ] Размер файла фиксируется.

## 6. Voice / STT / TTS

- [ ] Voice message скачан.
- [ ] Voice flag определен.
- [ ] Audio local path доступен stub.
- [ ] Тестовый STT handler может получить файл.
- [ ] Тестовый TTS/audio-файл отправляется обратно в Matrix.

## 7. Файлы

- [ ] Входящий файл скачан.
- [ ] Filename сохранен.
- [ ] MIME type сохранен.
- [ ] Исходящий файл отправлен обратно в Matrix.

## 8. Итоговое решение

- [ ] Заполнена таблица возможностей штатного proxy mode.
- [ ] Зафиксирован минимальный участок доработки Hermes.
- [ ] Подтверждено, что MatrixAdapter можно использовать.
- [ ] Принято решение A/B/C/D.
