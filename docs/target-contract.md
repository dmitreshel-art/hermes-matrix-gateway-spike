# Целевой контракт Hermes Matrix Gateway → Assistant Gateway

## 1. Входящее текстовое событие

```json
{
  "platform": "matrix",
  "matrix_user_id": "@ivan:matrix.company.ru",
  "room_id": "!room:matrix.company.ru",
  "event_id": "$event_id",
  "thread_id": null,
  "session_id": "matrix:@ivan:matrix.company.ru:!room:matrix.company.ru",
  "message_type": "text",
  "text": "текст сообщения",
  "media": [],
  "metadata": {
    "encrypted": true,
    "is_direct": true,
    "is_thread": false
  }
}
```

## 2. Изображение

```json
{
  "platform": "matrix",
  "matrix_user_id": "@ivan:matrix.company.ru",
  "room_id": "!room:matrix.company.ru",
  "event_id": "$event_id",
  "thread_id": null,
  "session_id": "matrix:@ivan:matrix.company.ru:!room:matrix.company.ru",
  "message_type": "image",
  "text": "что на картинке?",
  "media": [
    {
      "kind": "image",
      "mime_type": "image/png",
      "local_path": "/data/media/cache/img_001.png",
      "original_name": "image.png",
      "size_bytes": 123456
    }
  ],
  "metadata": {
    "encrypted": true,
    "is_direct": true,
    "is_thread": false
  }
}
```

## 3. Голосовое сообщение

```json
{
  "platform": "matrix",
  "matrix_user_id": "@ivan:matrix.company.ru",
  "room_id": "!room:matrix.company.ru",
  "event_id": "$event_id",
  "thread_id": null,
  "session_id": "matrix:@ivan:matrix.company.ru:!room:matrix.company.ru",
  "message_type": "voice",
  "text": null,
  "media": [
    {
      "kind": "audio",
      "mime_type": "audio/ogg",
      "local_path": "/data/media/cache/voice_001.ogg",
      "original_name": "voice.ogg",
      "size_bytes": 123456,
      "is_voice_message": true
    }
  ],
  "metadata": {
    "encrypted": true,
    "is_direct": true,
    "is_thread": false
  }
}
```

# Целевой контракт Assistant Gateway → Hermes Matrix Gateway

## Текст

```json
{
  "type": "text",
  "text": "Ответ агента"
}
```

## Аудио

```json
{
  "type": "audio",
  "text": "Текстовый fallback",
  "media": {
    "kind": "audio",
    "mime_type": "audio/ogg",
    "local_path": "/data/media/cache/tts_answer.ogg",
    "as_voice_message": true
  }
}
```

## Файл

```json
{
  "type": "file",
  "text": "Файл сформирован",
  "media": {
    "kind": "file",
    "mime_type": "application/pdf",
    "local_path": "/data/media/cache/result.pdf",
    "filename": "result.pdf"
  }
}
```
