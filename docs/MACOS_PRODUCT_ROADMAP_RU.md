# Qreata macOS — roadmap и статус реализации

Обновлено: **31 августа 2026 года**. Статус сверён с текущей веткой
`feature/macos-transcription`; полный набор из 859 тестов проходит.

Это канонический исполняемый roadmap продукта. Исходные пользовательские сигналы,
аргументация приоритетов и конкурентный анализ находятся в
[исследовании рынка](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md).
DOCX рядом с исследованием — архивный экспорт; источником правды является Markdown.

## Как читать и обновлять

- [x] ✅ **Готово** — пользовательский сценарий реализован, покрыт тестами и доступен в
  установленном приложении.
- [ ] 🟡 **Частично** — есть рабочая часть или внутренний фундамент, но критерий исследования
  закрыт не полностью либо отсутствует live-acceptance.
- [ ] ⬜ **Не сделано** — пользовательского сценария в приложении пока нет.

Галочка ставится только для полностью закрытого сценария. Наличие модели, тестового класса
или скрытого backend-механизма само по себе не считается готовой фичей.

## Что делать дальше

Пока P0 не принят по критериям ниже, новые декоративные эффекты не приоритетны.

1. **Доказать длительную запись:** harness готов; diagnostic 60s корректно
   выявил разрывы дорожек и два `SCStream -3821` при ~1 GB свободного места.
   Повторить clean 60s и часовую 4K-сессию после освобождения минимум 10 GB.
2. **Вернуть и закончить экспорт исходных дорожек:** screen, camera, mic и system audio;
   текущий незавершённый вариант сохранён в `stash@{0}`, но не входит в продукт.
3. **Доделать meters до старта:** отдельные понятные уровни mic и system audio вместо
   только факта получения buffers.
4. **Replace Take реализован**; следующий шаг — live-приёмка на реальной речи после
   успешного 4K soak.

---

## P0 — фундамент доверия

Основание: [roadmap P0](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-roadmap-p0),
[потеря записи](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-reliability),
[звук](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-audio),
[семантика capture](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-capture-semantics),
[permissions](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-permissions).

### Capture engine

- [ ] 🟡 ScreenCaptureKit и H.264 через AVAssetWriter работают; аппаратный encoder нужно
  явно диагностировать и включить в acceptance-отчёт.
- [x] ✅ Display, Window, App и Area имеют отдельную семантику и точную identity без
  молчаливого fallback на другой источник.
- [ ] 🟡 1080p/4K и 30 fps реализованы; 60 fps и доказанный constant-timeline soak отсутствуют.
- [x] ✅ Screen, camera, mic и system audio записываются как отдельные внутренние дорожки.
- [x] ✅ Cursor move/click events сохраняются отдельно от экранного видео и используются
  preview/export.
- [x] ✅ Дорожки пишутся пятисекундными chunks; journal сохраняется атомарно; есть startup
  recovery и продолжения после смерти/hang ScreenCaptureKit stream.
- [x] ✅ Pause/resume и restart работают; «Добавить клип» пишет безопасный отдельный take,
  после Stop транзакционно добавляет его в текущий проект и сохраняет первый клип при ошибке.
  Handoff editor → recorder атомарно фиксирует target до демонтажа editor view;
  prepare/append/success пишутся в диагностический лог. Микрофон нового take
  транскрибируется в фоне, а сегменты и words добавляются в общий transcript со сдвигом
  session time; ошибка STT не откатывает уже сохранённое медиа.

Ключевая реализация: [Recorder](../apps/macos/QreataKit/Sources/Recorder),
[SessionHandleLive](../apps/macos/QreataKit/Sources/QreataApp/SessionHandleLive.swift),
[RecoveryCoordinator](../apps/macos/QreataKit/Sources/Recorder/RecoveryCoordinator.swift).

### Preflight и live-контроль

- [x] ✅ Есть статическая проверка Screen/Mic/Camera permissions с переходом в System Settings.
- [x] ✅ Активный preflight запускает production capture stack на временном проекте и
  проверяет реальные frames/audio buffers/writers выбранных устройств. Успешная
  проверка не показывает modal и автоматически продолжает запись; результат кэшируется
  на 15 минут только для точной конфигурации и выбранных устройств. Modal показывается
  только при проблеме и скрывает зелёные строки.
- [ ] 🟡 Live meters mic/system audio есть в recording HUD; до старта показывается факт
  получения buffers, но не полноценная шкала уровней.
- [x] ✅ Проверяются свободное место и расчётный резерв до открытия writers; состояние
  диска продолжает отслеживаться во время записи.
- [ ] 🟡 Health monitor показывает состояние дорожек, dropped rate и audio activity;
  отдельного пользовательского FPS-индикатора пока нет.
- [x] ✅ Есть Focus/DND reminder и исключение выбранных приложений из display capture.
- [x] ✅ Тихое зависание screen stream без `didStopWithError` обнаруживается watchdog и
  запускает bounded recovery; статичный экран поддерживает heartbeat и не считается hang.

Ключевая реализация: [active preflight](../apps/macos/QreataKit/Sources/QreataApp/ActiveRecordingPreflight.swift),
[live probe](../apps/macos/QreataKit/Sources/QreataApp/ActiveRecordingPreflightLive.swift),
[CaptureHealth](../apps/macos/QreataKit/Sources/Recorder/CaptureHealth.swift).

### Минимальный editor и export

- [x] ✅ Trim, split, delete и undo/redo работают на non-destructive segment model.
- [x] ✅ Несколько независимо записанных клипов объединяются в одной session-time шкале;
  screen/camera/mic/system audio, cursor, preview, waveform, transcription и export читают
  общую chunk timeline. Несовместимый canvas отклоняется без изменения исходного проекта.
- [x] ✅ Независимые gain/mute 0–200% для mic и system audio сохраняются в edit state,
  применяются немедленно в preview и теми же параметрами в export.
- [ ] 🟡 MP4/H.264 и quality presets есть; MOV и HEVC отсутствуют.
- [ ] 🟡 Export имеет progress и выполняется асинхронно; полноценные background queue,
  ETA и восстановление export job после перезапуска не закрыты.
- [ ] ⬜ Пользовательский экспорт отдельных raw tracks отсутствует.

Ключевая реализация: [EditModel](../apps/macos/QreataKit/Sources/EditModel),
[RenderEngine](../apps/macos/QreataKit/Sources/RenderEngine),
[export UI](../apps/macos/QreataKit/Sources/QreataApp/Views/ExportSheetView.swift).

### Acceptance P0

- [ ] 🟡 Crash recovery реализован и покрыт unit/integration tests, но сценарий принудительного
  завершения реального приложения во время записи ещё не оформлен как повторяемый acceptance.
- [ ] 🟡 Stale/disconnected дорожка определяется политикой за две секунды; нужны live-тесты
  физического отключения mic/camera и пропажи system audio.
- [ ] 🟡 Часовая 4K-запись не принята. Harness и chunk-aware drift/gap gate готовы;
  [60s diagnostic завершился FAIL](./acceptance/2026-08-31-4k-60s-failed.md) из-за разрывов на
  машине с критически малым свободным местом.
- [ ] 🟡 Window capture построен на точном SCK window filter; отдельный визуальный тест
  перекрывающего окна не зафиксирован.
- [ ] ⬜ Все четыре исходные дорожки нельзя экспортировать отдельно из UI.

---

## P1 — готовый ролик за минуты

Основание: [roadmap P1](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-roadmap-p1),
[ограничения редакторов](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-editor),
[редактируемая автоматизация](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-automation),
[editable recording model](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-editable-model).

- [x] ✅ Auto-zoom по кликам создаёт редактируемые timeline regions и не запекается в source.
- [ ] 🟡 Ручные zoom regions и pan/focus редактируются; smart framing отсутствует.
- [ ] 🟡 Cursor overlay и click emphasis работают; smoothing и hide-idle-cursor отсутствуют.
- [ ] 🟡 Фоны, padding и radius работают в preview/export; shadow и device/window frames отсутствуют.
- [ ] ⬜ Text, arrow, box, spotlight и blur/pixelate annotations отсутствуют.
- [ ] ⬜ Voice-over после записи отсутствует.
- [ ] 🟡 Локальная transcription, script panel и word-level cuts работают; captions как
  визуальная timeline-дорожка и SRT export отсутствуют.
- [ ] 🟡 Filler-word removal подключён; silence detection существует как модель, но полный
  preview/confirm workflow не принят.
- [ ] ⬜ Noise reduction, normalization и loudness target отсутствуют.
- [ ] ⬜ Canvas presets 16:9, 9:16, 1:1 и custom отсутствуют.
- [ ] ⬜ GIF export и social presets отсутствуют.
- [x] ✅ Replace Take: `Shift` + drag выделяет непрерывный диапазон; «Перезаписать»
  пишет crash-safe временный take, автоматически останавливается по session-time и
  транзакционно заменяет screen/camera/mic/system audio/cursor в edit timeline. Новый mic
  транскрибируется в фоне; старые слова скрываются edit segments. Короткий дубль не
  меняет проект; длинный ровно обрезается, поэтому общая edited duration сохраняется.
  Проверка: [core](../apps/macos/QreataKit/Tests/RecorderTests/ProjectTakeReplacerTests.swift),
  [handoff/lifecycle](../apps/macos/QreataKit/Tests/QreataAppTests/RecorderViewModelTests.swift),
  [selection](../apps/macos/QreataKit/Tests/EditModelTests/ReplaceTakeSelectionTests.swift).

### Acceptance P1

- [ ] ⬜ Зафиксированный 3-минутный demo нельзя гарантированно закончить без внешнего editor.
- [ ] ⬜ Нет одной команды для отключения всех автоматических эффектов.
- [ ] 🟡 Replace Take сохраняет cursor/audio timeline по модели и тестам; нужна live-приёмка
  громкости и перехода курсора на реальном дубле.
- [ ] ⬜ Caption timing нельзя править как отдельные объекты непосредственно на timeline.

---

## P2 — дифференциация

Основание: [roadmap P2](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-roadmap-p2),
[privacy workflow](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-privacy).

- [ ] ⬜ Несколько окон как scene и focus layout.
- [ ] ⬜ Intro/outro scenes, изображения, музыка и transitions.
- [ ] ⬜ Facecam recording после screen edit.
- [ ] ⬜ Automatic privacy scan и tracked redaction.
- [ ] ⬜ Auto-reframe для вертикального видео.
- [ ] ⬜ Step-by-step document с кадрами.
- [ ] ⬜ Bug-report package с metadata и markers.
- [ ] ⬜ Project templates Demo/Tutorial/Support/Bug Report.
- [ ] ⬜ Batch export разных aspect ratios.

---

## Уже сделано вне исходного feature-roadmap

Эти работы полезны продукту, но не должны маскировать незакрытый P0:

- [x] ✅ Единый branded UI, sidebar/editor/library и hover cursors на интерактивных элементах.
- [x] ✅ Русская и английская локализация с масштабируемыми string keys.
- [x] ✅ Библиотека записей, thumbnails, поиск, rename и выбор папки записей; компонентный
  dashboard показывает количество, занятое место и общую длительность; доступны явное и
  массовое удаление в Корзину либо безвозвратно с расчётом освобождаемого места.
  Проверка: [агрегаты и выбор](../apps/macos/QreataKit/Tests/QreataAppTests/RecordingsLibraryModelTests.swift),
  [размер и удаление](../apps/macos/QreataKit/Tests/QreataAppTests/RecordingsLibraryTests.swift).
- [x] ✅ Локальное лицензирование и perpetual dev/license flow.
- [x] ✅ Google Drive upload после export.
- [x] ✅ Camera bubble, virtual background, pause/stop HUD.

## Правило обновления roadmap

Каждая продуктовая задача должна в том же коммите:

1. обновить соответствующий checkbox;
2. приложить ссылку на тест или acceptance-артефакт;
3. не менять 🟡/⬜ на ✅, пока сценарий не доступен пользователю;
4. при изменении приоритета обновить и этот файл, и связанный вывод исследования;
5. сверять метрики с [разделом исследования](./research/MACOS_SCREEN_RECORDER_USER_RESEARCH_RU.md#research-product-metrics).
