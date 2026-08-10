# macOS App — Plan 4: RenderEngine (экспорт MP4 со всеми эффектами)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Экспорт `.qreataproj` + `EditState` в финальный MP4: трим/склейка, zoom с интерполяцией, фон (solid/gradient/blur/image), padding/скругление, кружочек камеры с точной синхронизацией по host-time якорям, аудио-микс (системный звук + микрофон). Плюс команда `qreata-smoke export` для безлюдной E2E-проверки.

**Architecture:** Новый SwiftPM-таргет `RenderEngine` (deps: EditModel). Оффлайн-пайплайн AVAssetReader→CIContext→AVAssetWriter (НЕ кастомный AVVideoCompositing — полный контроль тайминга, переиспользование чистых функций EditModel). Вся математика кадров — чистые, полностью тестируемые типы (`RenderPlan`, `LayoutMath`); IO-цикл — тонкая Live-обёртка. Аудио — отдельно через AVMutableComposition + export, затем mux видео+аудио. **Канон таймбазы (обязателен):** EditState в session-времени; файловое время дорожки = sessionTime + leadIn, leadIn = sessionStartHostTime − trackStartHostTime (может быть ОТРИЦАТЕЛЬНЫМ; nil-якоря → 0); итоговое файловое время клампится ≥ 0. Референс — доккомент PlayerController.swift:12-32. Манифест может ссылаться на неполные файлы (контракт «persist всегда») — экспорт обязан быть устойчив: дорожка без кадров в диапазоне → кружочек скрыт/тишина, не краш.

**Tech Stack:** Swift, AVFoundation (Reader/Writer/Composition), Core Image (Metal-backed CIContext), XCTest. Спека: `docs/superpowers/specs/2026-08-09-macos-app-design.md` (5.4).

## Global Constraints

- macOS 14, tools 5.10. CRAP < 5 для чистых модулей (полное покрытие; гейт ≥95 остаётся), Live-обёртки — компилируемость + smoke-CLI (суффикс Live / `qreata-smoke` уже в игнор-регексе; добавить туда `RenderLoop` при создании).
- Выход: MP4, H.264 (битрейт по `RecordingConfiguration`-таблице для размера вывода — взять videoBitrate от ближайшего пресета по высоте, хелпером), AAC 48kHz stereo 128k, faststart. Размер вывода = manifest.width/height (чётные), fps = manifest.fps.
- Экспорт НЕ разрушает исходники проекта (пишет во внешний путь).
- Прогресс 0…1 и отмена (Task cancellation) обязательны в API.
- `swift test` чистый; `swift build` ноль warnings; коммиты на английском; .build/dist не коммитить.
- Код из брифа — референс: адаптируй под SDK, сохраняя семантику; отличия — в отчёт.

---

### Task 1: Таргет RenderEngine + RenderPlan (чистый план рендера)

**Files:**
- Modify: `apps/macos/QreataKit/Package.swift` (target RenderEngine deps EditModel; testTarget RenderEngineTests; product library)
- Create: `apps/macos/QreataKit/Sources/RenderEngine/RenderPlan.swift`
- Test: `apps/macos/QreataKit/Tests/RenderEngineTests/RenderPlanTests.swift`

**Interfaces (Produces):**
```swift
public struct TrackLeadIns: Equatable {
    public let screen: Double; public let camera: Double; public let mic: Double
    public init(manifest: ProjectManifest)  // sessionStart − trackStart; nil → 0
}
public struct SegmentReadRange: Equatable {  // диапазон чтения одного сегмента в файловом времени дорожки
    public let segmentID: String
    public let fileStart: Double   // clamp ≥0
    public let fileEnd: Double     // > fileStart; если после клампа пусто — диапазон length 0 (валиден, пропускается)
}
public struct FrameSpec: Equatable {
    public let outputTime: Double   // время в выходном файле (edited-шкала)
    public let sourceTime: Double   // session-время исходника
}
public struct RenderPlan: Equatable {
    public let width: Int; public let height: Int; public let fps: Int
    public let videoBitrate: Int
    public let editedDuration: Double
    public let frames: [FrameSpec]              // fps кадров/с: outputTime k/fps, k=0..<ceil(duration*fps)
    public let screenRanges: [SegmentReadRange] // по сегментам, с leadIn.screen
    public let cameraRanges: [SegmentReadRange] // с leadIn.camera (пусто если камеры нет)
    public let micRanges: [SegmentReadRange]    // с leadIn.mic (пусто если mic нет)
    public init(state: EditState, manifest: ProjectManifest)
}
```
- sourceTime кадра = `Timeline.sourceTime(forEdited: outputTime, in: segments)`.
- Битрейт: хелпер `bitrate(forHeight:)` — 720→4M, 1080→8M, 2160→16M, иначе 10M (ближайший не нужен: пороги ≤720/≤1080/≤2160/выше).
- width/height приводятся к чётным вниз.

**Tests (обязательные кейсы):** leadIns из якорей реального вида (session 87877.855 / screen 87869.66 → 8.195; camera 87874.97 → 2.885; nil → 0; отрицательный: screen 87880 → −2.145); frames count/шаг для duration 2.0 fps 30 → 60 кадров, outputTime k/30, sourceTime через маппинг с вырезкой (2 сегмента); screenRanges для сегментов [1,3],[5,6] при leadIn 8.195 → [9.195,11.195],[13.195,14.195]; отрицательный leadIn −2 у камеры для сегмента [1,3] → [0,1] (кламп нуля съедает начало, length>0), сегмент [0,1.5] → [0,0] пустой-валидный; битрейт-таблица; нечётные размеры → чётные.

- [ ] Step 1: тесты (RED). - [ ] Step 2: реализация. - [ ] Step 3: GREEN + build. - [ ] Step 4: Commit `feat(macos): RenderEngine target with pure render plan`

---

### Task 2: LayoutMath — пиксельная геометрия кадра

**Files:**
- Create: `apps/macos/QreataKit/Sources/RenderEngine/LayoutMath.swift`
- Test: `apps/macos/QreataKit/Tests/RenderEngineTests/LayoutMathTests.swift`

**Interfaces (Produces):**
```swift
public struct FrameLayout: Equatable {
    public let videoRect: CGRect      // куда рисуется экран (после padding)
    public let cornerRadius: CGFloat  // в пикселях вывода
    public let zoomScale: CGFloat     // итоговый scale
    public let zoomOffset: CGPoint    // сдвиг центра (формула превью: (50−focus)/100*(scale−1)*dim, кламп ±(scale−1)*dim/2)
    public let bubbleRect: CGRect?    // кружочек: nil если скрыт
    public let bubbleShape: CameraShape?
}
public enum LayoutMath {
    public static func frameLayout(atSource t: Double, state: EditState,
                                   outputWidth: Int, outputHeight: Int) -> FrameLayout
}
```
- padding: `state.videoPadding/4` пунктов превью → в долях: инсет = videoPadding/4 / 100 * min(W,H)? НЕТ — фиксируем канон: инсет в пикселях = `videoPadding / 200 * min(W,H)` с каждой стороны (0→0, 100→по 0.5·min/2… проверь: 100/200=0.5·min — слишком много). Канон: инсет = `videoPadding / 100 * min(W,H) * 0.25` (100 → четверть меньшей стороны с каждой стороны). Это НОВЫЙ канон (превью подгонится в Плане 5), зафиксируй тестами.
- cornerRadius: `videoBorderRadius / 48 * min(W,H) * 0.05` — тоже канон (48 → 5% меньшей стороны).
- zoom: `ZoomInterpolation.transform(at: t, regions:)`; scale как есть; offset по формуле превью в пикселях videoRect.
- bubble: `CameraLayerLogic.isVisible` → nil если скрыт; размер = `size/100 * min(W,H)`, центр = (x%, y%) от полного кадра, кламп внутрь кадра.

**Tests:** identity (нет zoom/padding/radius) → videoRect = весь кадр, offset 0; padding 100 на 1920×1080 → инсет 270 со всех сторон; zoom 2 focus (100,50) → offset.x = −videoRect.width/2 (кламп впритык); bubble у края клампится внутрь; hiddenRange → bubbleRect nil; enabled=false → nil.

- [ ] TDD → Commit `feat(macos): frame layout math for export compositor`

---

### Task 3: BackgroundSpec + парсинг цветов (чистое) и CI-генератор (тонкое)

**Files:**
- Create: `apps/macos/QreataKit/Sources/RenderEngine/BackgroundSpec.swift` (чистое, тестируется)
- Create: `apps/macos/QreataKit/Sources/RenderEngine/BackgroundImageLive.swift` (CIImage-генерация, вне гейта — имя с Live)
- Test: `apps/macos/QreataKit/Tests/RenderEngineTests/BackgroundSpecTests.swift`

**Interfaces:** `struct RGBA: Equatable {r,g,b,a: Double}` + `enum BackgroundSpec { case solid(RGBA); case gradient(from: RGBA, to: RGBA, angleDegrees: Double); case blurPlaceholder; case image(URL) }` + `static func parse(_ state: BackgroundState, projectURL: URL) -> BackgroundSpec` (hex #RGB/#RRGGBB, некорректный → solid тёмный #141418; blur v1 = blurPlaceholder → рендер тёмной подложкой, реальный blur видео — после; image: относительный/абсолютный URL). `BackgroundImageLive.makeImage(spec:width:height:) -> CIImage` (solid — CIColor; gradient — CILinearGradient по углу; image — CIImage(contentsOf:) с aspect-fill, при ошибке — тёмный solid).

**Tests:** hex-парсинг (#fff, #F43F5E, мусор → дефолт); gradient спец из BackgroundState; blur → blurPlaceholder.

- [ ] TDD → Commit `feat(macos): background spec parsing and CI background generator`

---

### Task 4: AudioMixPlan (чистое) + AudioMixBuilderLive

**Files:**
- Create: `apps/macos/QreataKit/Sources/RenderEngine/AudioMixPlan.swift`
- Create: `apps/macos/QreataKit/Sources/RenderEngine/AudioMixBuilderLive.swift`
- Test: `apps/macos/QreataKit/Tests/RenderEngineTests/AudioMixPlanTests.swift`

**Interfaces:** `struct AudioInsertion: Equatable { track: AudioTrackKind (screenAudio|mic); fileStart: Double; duration: Double; at: Double }`; `enum AudioMixPlanner { static func insertions(plan: RenderPlan) -> [AudioInsertion] }` — для каждого сегмента обе дорожки (если есть) вставляются в выходную позицию (накопленная edited-позиция сегмента), из файловых диапазонов plan.screenRanges/micRanges; пустые (length 0) пропускаются. `AudioMixBuilderLive.buildComposition(insertions:screenURL:micURL:) throws -> AVMutableComposition` — тонкий аппликатор (insertTimeRange; отсутствующая аудиодорожка в файле → пропуск вставки с FileLog).

**Tests:** два сегмента → позиции `at` стыкуются встык; length-0 пропущен; только screen (mic nil) — только screenAudio-вставки.

- [ ] TDD → Commit `feat(macos): audio mix plan and composition builder`

---

### Task 5: RenderLoopLive — видеоцикл Reader→CI→Writer

**Files:**
- Create: `apps/macos/QreataKit/Sources/RenderEngine/RenderLoopLive.swift`

**Semantics (компилируемость; проверка — Task 7/8):**
- Вход: projectURL, RenderPlan, EditState, BackgroundSpec, выходной URL временного видео (без аудио), progress: (Double)->Void, isCancelled: ()->Bool.
- AVAssetWriter H.264 (plan.videoBitrate, размер plan.width×height, fps через frame timestamps k/fps), expectsMediaDataInRealTime=false, requestMediaDataWhenReady-памп либо синхронный цикл с `while !input.isReadyForMoreMediaData { usleep }` — проще синхронный.
- Чтение: по plan.screenRanges — AVAssetReader на сегмент (timeRange из fileStart/fileEnd), выдаёт кадры последовательно; «текущий кадр для t» = последний кадр с PTS ≤ t+leadIn (держим один буфер вперёд). Аналогично камера (отдельные ридеры по cameraRanges). Дорожка кончилась/пуста → для экрана держим последний кадр (freeze), для камеры → нет кадра → bubble не рисуем.
- Компоновка кадра (CIContext, metal): background → screen CIImage: aspect-fit в layout.videoRect, затем zoomScale/zoomOffset (вокруг центра videoRect), скругление через CIBlendWithMask (rounded-rect mask, generуй CGContext'ом кэшированно) → bubble: camera CIImage aspect-fill в bubbleRect с маской формы. Рендер в CVPixelBuffer из writer'ова pool, append с PTS = outputTime.
- progress = кадры/всего; isCancelled → cancelWriting, удалить файл, throw CancellationError.
- Маленькие функции; FileLog на стадиях (begin, каждые 10%, end/err).

- [ ] Реализация (build чистый, тесты не сломаны) → Commit `feat(macos): offline video render loop via reader/writer with Core Image compositing`

---

### Task 6: Exporter — фасад (видео → аудио → mux)

**Files:**
- Create: `apps/macos/QreataKit/Sources/RenderEngine/Exporter.swift` (фасад; оркестрация — тонкая, но план-этапы и деление прогресса — чистые и протестированные)
- Test: `apps/macos/QreataKit/Tests/RenderEngineTests/ExporterProgressTests.swift`

**Interfaces:** `public struct ExportRequest { projectURL, state: EditState, manifest: ProjectManifest, outputURL }`; `public final class Exporter { public init(); public func export(_ req: ExportRequest, progress: @escaping (Double)->Void) async throws }`:
1. RenderPlan/BackgroundSpec построить; временная папка.
2. Видео (RenderLoopLive) → tmp/video.mp4 — прогресс маппится в 0…0.7 (чистый хелпер `ProgressMap.stage(_:into:)` — протестировать маппинг границ).
3. Аудио: AudioMixPlanner+Builder → AVAssetExportSession (m4a) → 0.7…0.85.
4. Mux: AVMutableComposition (видеотрек из tmp-видео + аудиотрек из tmp-аудио) → AVAssetExportSession passthrough → outputURL (faststart) → 0.85…1.0.
5. Ошибки любой стадии → чистка tmp, проброс. Отмена — на каждой стадии.
- Если аудио-вставок нет вообще (нет дорожек) — mux пропускается, tmp-видео переименовывается в output.

**Tests:** ProgressMap (0/0.5/1 в границы стадий); построение стадий из запроса без камеры/без mic (структурный план стадий как данные — тестируемо без IO).

- [ ] TDD (чистые части) + реализация → Commit `feat(macos): export facade with staged progress and muxing`

---

### Task 7: qreata-smoke export + безлюдная E2E-проверка

**Files:**
- Modify: `apps/macos/QreataKit/Package.swift` (qreata-smoke deps += RenderEngine)
- Modify: `apps/macos/QreataKit/Sources/qreata-smoke/main.swift`

**Semantics:** команда `export <project.qreataproj> <out.mp4>` — грузит манифест/edit.json (ProjectStore), запускает Exporter, печатает прогресс каждые 10% и итог: размер файла, длительность (AVAsset), размер кадра. Exit 1 при ошибке. НИКАКИХ TCC-разрешений не требует (чтение файлов).
**Верификация исполнителем (обязательная, реальными данными):** прогнать на `~/Movies/Qreata/20260810-170515.qreataproj` (есть на диске: screen 19с с якорями, camera полная, mic): `swift run qreata-smoke export ... /tmp/qreata-export-test.mp4`; проверить ffprobe/afinfo: длительность == editedDuration манифеста (±0.2с), видеотрек 1728×1080 30fps, аудиотрек есть; файл открывается (AVAsset playable). Приложить вывод в отчёт. Также прогнать с изменённым edit.json во временной копии проекта (сегмент-вырезка + zoom-регион + кружочек) — длительность соответствует урезанной.

- [ ] Реализация + E2E прогон → Commit `feat(macos): smoke CLI export command with real-project verification`

---

### Task 8: Кнопка «Экспорт» в приложении

**Files:**
- Create: `apps/macos/QreataKit/Sources/QreataApp/ExportViewModel.swift` (тестируется с фейком экспортёра)
- Create: `apps/macos/QreataKit/Sources/QreataApp/Views/ExportSheetView.swift`
- Modify: `apps/macos/QreataKit/Sources/QreataApp/Views/EffectsPanelView.swift` (кнопка активна)
- Modify: Package.swift (QreataApp deps += RenderEngine)

**Semantics:** протокол `Exporting { func export(...) async throws }` (Live = Exporter); `ExportViewModel` (@MainActor, tested): phase idle/choosing/exporting(progress)/done(URL)/failed(String); `start()` → NSSavePanel (mp4, имя по дате) — в VM панель за замыканием-инжектом; отмена; по done — кнопка «Показать в Finder» (NSWorkspace). `ExportSheetView`: прогресс-бар в стиле Theme, русские строки («Экспорт видео», «Отменить», «Готово!», «Показать в Finder»). Сохранить перед экспортом (viewModel.saveIfNeeded).
**Tests:** happy path фазы+прогресс; ошибка → failed с русским текстом; отмена → idle.

- [ ] TDD VM + вьюха + wiring → Commit `feat(macos): export UI with progress sheet`

---

### Task 9: Финал — ревью, сборка, ручная проверка (минимальная)

- [ ] Контроллер: финальное ревью ветки, мерж, установка в /Applications.
- [ ] Евгений: открыть проект → «Экспорт» → получить MP4 → посмотреть глазами (эффекты вожжены, звук на месте, кружочек синхронен). Это единственная ручная точка плана.
