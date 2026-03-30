# Background Service Worker

**Файл:** `src/background.ts` → компилируется в `dist/background.js`

## Назначение

Центральный координатор расширения. Работает в фоне, управляет состоянием записи, инжектит оверлей на страницы.

## Состояние

```typescript
interface AppState {
  isRecording: boolean;      // Идёт ли запись
  isPaused: boolean;         // На паузе
  currentTime: string;       // Текущее время записи "MM:SS"
  captureTabId: number;      // ID вкладки capture/capture.html
  sourceTabId: number;       // ID вкладки откуда начали запись
  hasCamera: boolean;        // Включена ли камера
  injectedTabs: Set<number>; // Вкладки с инжектированным оверлеем
}
```

## Обработка сообщений

| Тип сообщения | Источник | Действие |
|---------------|----------|----------|
| `GET_STATE` | Popup | Возвращает текущее состояние |
| `START_RECORDING` | Popup | Открывает страницу захвата |
| `STOP_RECORDING` | Popup/Overlay | Останавливает запись |
| `PAUSE_RECORDING` | Popup/Overlay | Пауза/возобновление |
| `RECORDING_STARTED` | Capture | Инжектит оверлей на исходную вкладку |
| `RECORDING_STOPPED` | Capture | Убирает оверлеи, сбрасывает состояние |
| `TIMER_UPDATE` | Capture | Обновляет время на всех оверлеях |
| `OVERLAY_STOP` | Overlay | Останавливает запись |
| `OVERLAY_PAUSE` | Overlay | Пауза/возобновление |

## Инжекция оверлея

```typescript
async function injectOverlay(tabId: number) {
  // 1. Проверяем что не системная страница
  // 2. Инжектим CSS
  // 3. Инжектим JS
  // 4. Отправляем INIT_OVERLAY с настройками
}
```

## Слушатели событий

### `chrome.tabs.onActivated`
При переключении вкладки — инжектит оверлей на новую активную (если запись идёт).

### `chrome.tabs.onUpdated`
При перезагрузке страницы — переинжектит оверлей.

## Badge

При записи показывает "REC" красным цветом на иконке расширения.
