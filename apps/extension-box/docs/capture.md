# Capture Page

**Файлы:** `capture/capture.html`, `capture/capture.js`

## Назначение

Страница расширения, которая:
1. Запрашивает разрешение на захват экрана
2. Ведёт запись (MediaRecorder)
3. Сохраняет видео

## Почему отдельная страница?

Разрешение на `getDisplayMedia()` привязано к origin. Если запрашивать на обычном сайте — придётся выдавать разрешение на каждом сайте отдельно.

Страница расширения имеет origin `chrome-extension://ID/`, и разрешение сохраняется для всего расширения.

## URL параметры

```
capture.html?tabId=123&settings={...}
```

- `tabId` — ID вкладки, откуда начали запись (для возврата)
- `settings` — JSON с настройками (source, enableMic, enableCamera)

## Поток работы

```
1. Открывается страница
         │
         ▼
2. requestCapture()
   - getDisplayMedia() → выбор экрана/окна
   - getUserMedia({ audio }) → микрофон (если включён)
         │
         ▼
3. startRecording()
   - Создаёт MediaRecorder
   - Начинает запись
         │
         ▼
4. Отправляет RECORDING_STARTED в background
         │
         ▼
5. Переключается на исходную вкладку
         │
         ▼
6. Работает в фоне, отправляет TIMER_UPDATE каждую секунду
         │
         ▼
7. При остановке:
   - Создаёт Blob из чанков
   - Скачивает файл
   - Отправляет RECORDING_STOPPED
```

## MediaRecorder

```javascript
const mimeType = MediaRecorder.isTypeSupported('video/webm;codecs=vp9')
  ? 'video/webm;codecs=vp9'
  : 'video/webm';

mediaRecorder = new MediaRecorder(combinedStream, { mimeType });
mediaRecorder.start(1000); // Чанки по 1 секунде
```

## Обработка сообщений

| Тип | Действие |
|-----|----------|
| `STOP_FROM_POPUP` | Останавливает запись |
| `PAUSE_FROM_POPUP` | Пауза/возобновление |

## Важно

- Страница должна оставаться открытой во время записи
- При закрытии — запись прервётся
- Видео скачивается автоматически при остановке
