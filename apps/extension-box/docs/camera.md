# Camera iframe

**Файлы:** `camera/camera.html`, `camera/camera.js`

## Назначение

Отображает видео с веб-камеры. Загружается в iframe внутри оверлея.

## Почему iframe?

Content script не может запросить камеру без повторного разрешения на каждом сайте. 

iframe с `src="chrome-extension://..."` имеет origin расширения, поэтому:
1. Разрешение на камеру запрашивается один раз
2. Сохраняется для всего расширения
3. Работает на любом сайте без повторных запросов

## HTML структура

```html
<video id="video" autoplay muted playsinline></video>
<div class="no-camera" id="no-camera">
  📷 Нет доступа
</div>
```

## Логика

```javascript
async function startCamera() {
  try {
    const stream = await navigator.mediaDevices.getUserMedia({
      video: { width: 320, height: 320, facingMode: 'user' }
    });
    video.srcObject = stream;
  } catch (err) {
    // Показываем заглушку "Нет доступа"
  }
}
```

## Стили

- Видео отзеркалено (`transform: scaleX(-1)`) — как в зеркале
- Круглая форма через `border-radius: 50%`
- Чёрный фон при загрузке

## Остановка камеры

При получении сообщения `'stop'` через `postMessage`:

```javascript
window.addEventListener('message', (e) => {
  if (e.data === 'stop') {
    stream.getTracks().forEach(t => t.stop());
  }
});
```

## Атрибут allow

iframe должен иметь атрибут `allow="camera"` для доступа к камере:

```html
<iframe src="chrome-extension://ID/camera/camera.html" allow="camera"></iframe>
```
