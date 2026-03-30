# Overlay (Content Script)

**Файлы:** `content/overlay.js`, `content/overlay.css`

## Назначение

Виджет управления записью, который инжектится на веб-страницы. Показывает таймер, камеру, кнопки паузы и остановки.

## Когда инжектится

1. При начале записи — на исходную вкладку
2. При переключении на другую вкладку — на новую активную
3. При перезагрузке страницы — переинжектится

## Структура виджета

```
┌─────────────────┐
│      ⋮⋮        │  ← Ручка для перетаскивания
├─────────────────┤
│   ┌───────┐    │
│   │  📷   │    │  ← Камера (iframe)
│   └───────┘    │
├─────────────────┤
│ 🔴 00:00 ⏸️ ⏹️ │  ← Таймер и кнопки
└─────────────────┘
```

## HTML генерация

```javascript
widget.innerHTML = `
  <div class="sr-drag-handle">⋮⋮</div>
  ${hasCamera ? `
    <div class="sr-camera-wrapper">
      <iframe src="${chrome.runtime.getURL('camera/camera.html')}" 
              allow="camera"></iframe>
    </div>
  ` : ''}
  <div class="sr-controls-wrapper">
    <div class="sr-timer">
      <span class="sr-dot"></span>
      <span class="sr-time">00:00</span>
    </div>
    <div class="sr-buttons">
      <button class="sr-btn sr-pause">⏸️</button>
      <button class="sr-btn sr-stop">⏹️</button>
    </div>
  </div>
`;
```

## Обработка сообщений

| Тип | Действие |
|-----|----------|
| `INIT_OVERLAY` | Создаёт виджет с настройками |
| `UPDATE_TIME` | Обновляет таймер |
| `UPDATE_PAUSE` | Меняет иконку паузы |
| `REMOVE_OVERLAY` | Удаляет виджет |

## Drag & Drop

Виджет можно перетаскивать за ручку `⋮⋮`:

```javascript
function makeDraggable(element, handle) {
  handle.addEventListener('mousedown', (e) => {
    // Запоминаем начальную позицию
    // При mousemove — двигаем элемент
    // При mouseup — останавливаем
  });
}
```

Ограничения:
- Нельзя вытащить за пределы экрана
- При перетаскивании отключается выделение текста

## CSS изоляция

Все классы имеют префикс `sr-` чтобы не конфликтовать со стилями сайта.

z-index установлен максимальный (`2147483647`) чтобы виджет был поверх всего.

## Предотвращение повторной инжекции

```javascript
if (window.__SR_OVERLAY__) return;
window.__SR_OVERLAY__ = true;
```
