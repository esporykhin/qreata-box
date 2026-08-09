# macOS App — Plan 2: модуль Recorder (запись в .qreataproj)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Мультитрек-запись: экран (ScreenCaptureKit, без курсора) + камера + микрофон + курсор-метаданные, собранные в пакет `.qreataproj`, с проверкой смоук-CLI.

**Architecture:** Новый SwiftPM-таргет `Recorder` (зависит от `EditModel`). Всё, что тестируемо без железа — чистые юниты: пресеты качества, файловый IO проекта (через temp-директории), аккумулятор курсор-событий (часы инжектируются), оркестратор записи (трек-рекордеры за протоколом, в тестах — фейки). Обёртки над ScreenCaptureKit/AVFoundation — тонкие классы за тем же протоколом, покрываются смоук-CLI (`qreata-smoke`), который запускает человек (нужны TCC-разрешения).

**Tech Stack:** Swift, SwiftPM, XCTest, ScreenCaptureKit, AVFoundation. Спека: `docs/superpowers/specs/2026-08-09-macos-app-design.md` (раздел 5.2).

## Global Constraints

- Платформа macOS 14, tools-version 5.10 (существующий `apps/macos/QreataKit/Package.swift`).
- CRAP < 5: сложность ≤ 4, ветвления в маленьких хелперах; чистая логика отделена от IO.
- Канонические имена файлов пакета: `screen.mp4`, `camera.mp4`, `mic.m4a`, `cursor.json`, `edit.json`, `project.json` (манифест).
- Все public-типы с явными public-инициализаторами.
- Тесты: `swift test` из `apps/macos/QreataKit`, чистый вывод. IO-тесты — только во временных директориях (`FileManager.default.temporaryDirectory`), с уборкой в `tearDown`.
- SCK/AVFoundation-обёртки юнит-тестами не покрываются — их корректность проверяет смоук-CLI (Task 8); гейт покрытия (`scripts/check-coverage.sh`) исключает файлы с суффиксом `Live` (регекс обновляется в Task 8).
- Код из брифа — референс: если реальный API SDK (Xcode 26.6 / Swift 6.3) отличается, адаптируй, сохранив семантику и интерфейсы, и зафиксируй отличия в отчёте.
- Коммиты на английском. Никогда не коммитить .build/.

---

### Task 1: Таргет Recorder + RecordingConfiguration (пресеты качества)

**Files:**
- Modify: `apps/macos/QreataKit/Package.swift`
- Create: `apps/macos/QreataKit/Sources/Recorder/RecordingConfiguration.swift`
- Test: `apps/macos/QreataKit/Tests/RecorderTests/RecordingConfigurationTests.swift`

**Interfaces:**
- Consumes: ничего из EditModel (самостоятельный тип).
- Produces:
  - Таргет `Recorder` (deps: `EditModel`) + тест-таргет `RecorderTests`.
  - `enum QualityPreset: String, CaseIterable, Codable { case p720, p1080, p4k, native }`
  - `struct RecordingConfiguration: Equatable { var preset: QualityPreset; var fps: Int; var captureCamera: Bool; var captureMic: Bool }` — public init с дефолтами `preset: .p1080, fps: 30, captureCamera: false, captureMic: false`.
  - `func dimensions(nativeWidth: Int, nativeHeight: Int, scaleFactor: Double) -> (width: Int, height: Int)` — для p720/p1080/p4k: вписать native-соотношение сторон в целевую высоту (720/1080/2160), ширина кратна 2; для native: `native × min(scaleFactor, 2)`, оба кратны 2.
  - `var videoBitrate: Int` — p720: 4_000_000, p1080: 8_000_000, p4k: 16_000_000, native: 10_000_000.
  - `static let audioBitrate = 128_000`

- [ ] **Step 1: Обновить Package.swift**

```swift
// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QreataKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EditModel", targets: ["EditModel"]),
        .library(name: "Recorder", targets: ["Recorder"])
    ],
    targets: [
        .target(name: "EditModel"),
        .target(name: "Recorder", dependencies: ["EditModel"]),
        .testTarget(name: "EditModelTests", dependencies: ["EditModel"]),
        .testTarget(name: "RecorderTests", dependencies: ["Recorder"])
    ]
)
```

- [ ] **Step 2: Падающие тесты**

```swift
import XCTest
@testable import Recorder

final class RecordingConfigurationTests: XCTestCase {
    func testDefaults() {
        let c = RecordingConfiguration()
        XCTAssertEqual(c.preset, .p1080)
        XCTAssertEqual(c.fps, 30)
        XCTAssertFalse(c.captureCamera)
        XCTAssertFalse(c.captureMic)
    }

    func testFixedPresetFitsAspect() {
        let c = RecordingConfiguration(preset: .p1080)
        // 16:10 дисплей 3456×2234 → высота 1080, ширина 1670.4 → 1670 (кратно 2)
        let d = c.dimensions(nativeWidth: 3456, nativeHeight: 2234, scaleFactor: 2)
        XCTAssertEqual(d.height, 1080)
        XCTAssertEqual(d.width, 1670)
        XCTAssertEqual(d.width % 2, 0)
    }

    func testNativeUsesScaleCappedAtTwo() {
        let c = RecordingConfiguration(preset: .native)
        let d = c.dimensions(nativeWidth: 1728, nativeHeight: 1117, scaleFactor: 3)
        XCTAssertEqual(d.width, 3456)
        XCTAssertEqual(d.height, 2234)
    }

    func testEvenDimensions() {
        let c = RecordingConfiguration(preset: .p720)
        // 4:3 1024×768 → высота 720, ширина 960
        let d = c.dimensions(nativeWidth: 1024, nativeHeight: 768, scaleFactor: 1)
        XCTAssertEqual(d, .init(width: 960, height: 720))
        // нечётная целевая ширина округляется вниз до чётной
        let odd = c.dimensions(nativeWidth: 1366, nativeHeight: 768, scaleFactor: 1)
        XCTAssertEqual(odd.width % 2, 0)
        XCTAssertEqual(odd.height, 720)
    }

    func testBitrates() {
        XCTAssertEqual(RecordingConfiguration(preset: .p720).videoBitrate, 4_000_000)
        XCTAssertEqual(RecordingConfiguration(preset: .p1080).videoBitrate, 8_000_000)
        XCTAssertEqual(RecordingConfiguration(preset: .p4k).videoBitrate, 16_000_000)
        XCTAssertEqual(RecordingConfiguration(preset: .native).videoBitrate, 10_000_000)
        XCTAssertEqual(RecordingConfiguration.audioBitrate, 128_000)
    }
}
```

(`dimensions` возвращает кортеж; для `XCTAssertEqual(d, .init(...))` объяви `struct Dimensions: Equatable { public let width: Int; public let height: Int }` и возвращай его — так тесты и API чище. Обнови сигнатуру в остальных задачах соответственно: везде используется `Dimensions`.)

- [ ] **Step 3: RED** — `cd apps/macos/QreataKit && swift test 2>&1 | tail -5`, ошибка компиляции.

- [ ] **Step 4: Реализация**

```swift
public struct Dimensions: Equatable {
    public let width: Int
    public let height: Int
    public init(width: Int, height: Int) { self.width = width; self.height = height }
}

public enum QualityPreset: String, CaseIterable, Codable {
    case p720, p1080, p4k, native

    var targetHeight: Int? {
        switch self {
        case .p720: 720
        case .p1080: 1080
        case .p4k: 2160
        case .native: nil
        }
    }
}

public struct RecordingConfiguration: Equatable {
    public var preset: QualityPreset
    public var fps: Int
    public var captureCamera: Bool
    public var captureMic: Bool

    public static let audioBitrate = 128_000

    public init(preset: QualityPreset = .p1080, fps: Int = 30,
                captureCamera: Bool = false, captureMic: Bool = false) {
        self.preset = preset; self.fps = fps
        self.captureCamera = captureCamera; self.captureMic = captureMic
    }

    public var videoBitrate: Int {
        switch preset {
        case .p720: 4_000_000
        case .p1080: 8_000_000
        case .p4k: 16_000_000
        case .native: 10_000_000
        }
    }

    public func dimensions(nativeWidth: Int, nativeHeight: Int,
                           scaleFactor: Double) -> Dimensions {
        guard let targetHeight = preset.targetHeight else {
            let scale = min(scaleFactor, 2)
            return Dimensions(width: even(Double(nativeWidth) * scale),
                              height: even(Double(nativeHeight) * scale))
        }
        let width = Double(nativeWidth) * Double(targetHeight) / Double(nativeHeight)
        return Dimensions(width: even(width), height: targetHeight)
    }

    private func even(_ value: Double) -> Int { Int(value) / 2 * 2 }
}
```

Проверь ожидания тестов против реализации (1728×3=5184? нет: native со scale cap 2 → 1728×2=3456 ✓; 3456×1080/2234=1670.7 → even → 1670 ✓).

- [ ] **Step 5: GREEN** — `swift test 2>&1 | tail -5` (все таргеты).

- [ ] **Step 6: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): Recorder target with quality preset configuration"
```

---

### Task 2: ProjectStore — создание/чтение/запись .qreataproj

**Files:**
- Create: `apps/macos/QreataKit/Sources/Recorder/ProjectStore.swift`
- Test: `apps/macos/QreataKit/Tests/RecorderTests/ProjectStoreTests.swift`

**Interfaces:**
- Consumes: `ProjectManifest`, `EditState`, `CursorTimeline` (EditModel).
- Produces:
  - `enum ProjectStoreError: Error, Equatable { case notAProject(URL), corruptManifest(URL) }`
  - `struct ProjectStore` (public init()) — методы:
    - `func create(at url: URL, manifest: ProjectManifest) throws` — создаёт директорию `<url>` (расширение `.qreataproj` добавляет вызывающий), пишет `project.json` (манифест) и `edit.json` (`EditState.initial(duration: manifest.durationSeconds, now: manifest.createdAt)`).
    - `func loadManifest(from url: URL) throws -> ProjectManifest` — читает `project.json`; `notAProject` если файла нет, `corruptManifest` если не декодируется.
    - `func loadEditState(from url: URL) throws -> EditState` / `func saveEditState(_ state: EditState, to url: URL) throws`
    - `func saveCursorTimeline(_ timeline: CursorTimeline, to url: URL) throws` — пишет `cursor.json`.
    - `func mediaURL(in url: URL, file: String) -> URL` — `<url>/<file>`.
  - JSON-кодирование: `JSONEncoder` с `.sortedKeys` (детерминизм для тестов и diff).

- [ ] **Step 1: Падающие тесты**

```swift
import XCTest
import EditModel
@testable import Recorder

final class ProjectStoreTests: XCTestCase {
    var dir: URL!
    let store = ProjectStore()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-test-\(UUID().uuidString)/Rec.qreataproj")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeManifest() -> ProjectManifest {
        ProjectManifest.standard(duration: 10, width: 1920, height: 1080, fps: 30,
                                 hasCamera: true, hasMic: true, hasCursor: true,
                                 now: "2026-08-09T10:00:00.000Z")
    }

    func testCreateWritesManifestAndInitialEditState() throws {
        try store.create(at: dir, manifest: makeManifest())
        let manifest = try store.loadManifest(from: dir)
        XCTAssertEqual(manifest, makeManifest())
        let state = try store.loadEditState(from: dir)
        XCTAssertEqual(state.segments.first?.end, 10)
        XCTAssertEqual(state.updatedAt, "2026-08-09T10:00:00.000Z")
    }

    func testEditStateRoundTrip() throws {
        try store.create(at: dir, manifest: makeManifest())
        var state = try store.loadEditState(from: dir)
        state.videoPadding = 24
        try store.saveEditState(state, to: dir)
        XCTAssertEqual(try store.loadEditState(from: dir).videoPadding, 24)
    }

    func testCursorTimelineSave() throws {
        try store.create(at: dir, manifest: makeManifest())
        let timeline = CursorTimeline(events: [CursorEvent(t: 1, x: 0.5, y: 0.5, type: .down)])
        try store.saveCursorTimeline(timeline, to: dir)
        let data = try Data(contentsOf: dir.appendingPathComponent("cursor.json"))
        XCTAssertEqual(try JSONDecoder().decode(CursorTimeline.self, from: data), timeline)
    }

    func testLoadManifestErrors() throws {
        XCTAssertThrowsError(try store.loadManifest(from: dir)) {
            XCTAssertEqual($0 as? ProjectStoreError, .notAProject(self.dir))
        }
        try store.create(at: dir, manifest: makeManifest())
        try "not json".data(using: .utf8)!.write(to: dir.appendingPathComponent("project.json"))
        XCTAssertThrowsError(try store.loadManifest(from: dir)) {
            XCTAssertEqual($0 as? ProjectStoreError, .corruptManifest(self.dir))
        }
    }

    func testMediaURL() {
        XCTAssertEqual(store.mediaURL(in: dir, file: "screen.mp4"),
                       dir.appendingPathComponent("screen.mp4"))
    }
}
```

- [ ] **Step 2: RED.** — `swift test 2>&1 | tail -5`

- [ ] **Step 3: Реализация**

```swift
import Foundation
import EditModel

public enum ProjectStoreError: Error, Equatable {
    case notAProject(URL)
    case corruptManifest(URL)
}

public struct ProjectStore {
    public init() {}

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }

    public func create(at url: URL, manifest: ProjectManifest) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try encoder.encode(manifest).write(to: url.appendingPathComponent("project.json"))
        let state = EditState.initial(duration: manifest.durationSeconds,
                                      now: manifest.createdAt)
        try saveEditState(state, to: url)
    }

    public func loadManifest(from url: URL) throws -> ProjectManifest {
        let file = url.appendingPathComponent("project.json")
        guard let data = try? Data(contentsOf: file) else { throw ProjectStoreError.notAProject(url) }
        guard let manifest = try? JSONDecoder().decode(ProjectManifest.self, from: data)
        else { throw ProjectStoreError.corruptManifest(url) }
        return manifest
    }

    public func loadEditState(from url: URL) throws -> EditState {
        let data = try Data(contentsOf: url.appendingPathComponent("edit.json"))
        return try JSONDecoder().decode(EditState.self, from: data)
    }

    public func saveEditState(_ state: EditState, to url: URL) throws {
        try encoder.encode(state).write(to: url.appendingPathComponent("edit.json"))
    }

    public func saveCursorTimeline(_ timeline: CursorTimeline, to url: URL) throws {
        try encoder.encode(timeline).write(to: url.appendingPathComponent("cursor.json"))
    }

    public func mediaURL(in url: URL, file: String) -> URL {
        url.appendingPathComponent(file)
    }
}
```

- [ ] **Step 4: GREEN.** — `swift test 2>&1 | tail -5`

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): ProjectStore for .qreataproj bundle IO"
```

---

### Task 3: CursorEventAccumulator — сбор событий курсора

**Files:**
- Create: `apps/macos/QreataKit/Sources/Recorder/CursorEventAccumulator.swift`
- Test: `apps/macos/QreataKit/Tests/RecorderTests/CursorEventAccumulatorTests.swift`

**Interfaces:**
- Consumes: `CursorEvent`, `CursorEventType`, `CursorTimeline` (EditModel).
- Produces:
  - `struct CursorEventAccumulator` — value-тип, время задаёт вызывающий (относительные секунды от старта записи, вычисляет оркестратор):
    - `init(moveSampleInterval: Double = 1.0/60.0)`
    - `mutating func recordMove(t: Double, x: Double, y: Double)` — move-события прореживаются: событие записывается, только если `t - lastMoveT >= moveSampleInterval` (первое — всегда); координаты клампятся в 0…1.
    - `mutating func recordClick(t: Double, x: Double, y: Double, down: Bool)` — всегда записывается (`.down`/`.up`), кламп координат.
    - `mutating func recordKey(t: Double)` — `.key` с x=0, y=0.
    - `var timeline: CursorTimeline` — события в порядке добавления.

- [ ] **Step 1: Падающие тесты**

```swift
import XCTest
import EditModel
@testable import Recorder

final class CursorEventAccumulatorTests: XCTestCase {
    func testMoveThrottling() {
        var acc = CursorEventAccumulator(moveSampleInterval: 0.1)
        acc.recordMove(t: 0.00, x: 0.1, y: 0.1)  // первое — записано
        acc.recordMove(t: 0.05, x: 0.2, y: 0.2)  // < 0.1 от последнего — отброшено
        acc.recordMove(t: 0.10, x: 0.3, y: 0.3)  // записано
        XCTAssertEqual(acc.timeline.events.map(\.t), [0.00, 0.10])
    }

    func testClicksAlwaysRecordedAndClamped() {
        var acc = CursorEventAccumulator()
        acc.recordClick(t: 0.01, x: 1.5, y: -0.5, down: true)
        acc.recordClick(t: 0.02, x: 0.5, y: 0.5, down: false)
        XCTAssertEqual(acc.timeline.events.map(\.type), [.down, .up])
        XCTAssertEqual(acc.timeline.events[0].x, 1.0)
        XCTAssertEqual(acc.timeline.events[0].y, 0.0)
    }

    func testKeyEvent() {
        var acc = CursorEventAccumulator()
        acc.recordKey(t: 3)
        XCTAssertEqual(acc.timeline.events, [CursorEvent(t: 3, x: 0, y: 0, type: .key)])
    }

    func testMoveClamp() {
        var acc = CursorEventAccumulator()
        acc.recordMove(t: 0, x: -1, y: 2)
        XCTAssertEqual(acc.timeline.events[0].x, 0)
        XCTAssertEqual(acc.timeline.events[0].y, 1)
    }
}
```

- [ ] **Step 2: RED.**

- [ ] **Step 3: Реализация**

```swift
import EditModel

public struct CursorEventAccumulator {
    private var events: [CursorEvent] = []
    private var lastMoveT: Double?
    private let moveSampleInterval: Double

    public init(moveSampleInterval: Double = 1.0 / 60.0) {
        self.moveSampleInterval = moveSampleInterval
    }

    public var timeline: CursorTimeline { CursorTimeline(events: events) }

    public mutating func recordMove(t: Double, x: Double, y: Double) {
        guard shouldSampleMove(at: t) else { return }
        lastMoveT = t
        events.append(CursorEvent(t: t, x: clamp01(x), y: clamp01(y), type: .move))
    }

    public mutating func recordClick(t: Double, x: Double, y: Double, down: Bool) {
        events.append(CursorEvent(t: t, x: clamp01(x), y: clamp01(y),
                                  type: down ? .down : .up))
    }

    public mutating func recordKey(t: Double) {
        events.append(CursorEvent(t: t, x: 0, y: 0, type: .key))
    }

    private func shouldSampleMove(at t: Double) -> Bool {
        guard let last = lastMoveT else { return true }
        return t - last >= moveSampleInterval
    }

    private func clamp01(_ v: Double) -> Double { min(1, max(0, v)) }
}
```

- [ ] **Step 4: GREEN.**  - [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): cursor event accumulator with move throttling"
```

---

### Task 4: Протоколы трек-рекордеров + RecordingError

**Files:**
- Create: `apps/macos/QreataKit/Sources/Recorder/TrackRecorder.swift`
- Test: `apps/macos/QreataKit/Tests/RecorderTests/TrackRecorderTests.swift`

**Interfaces:**
- Produces:
  - `enum RecordingError: Error, Equatable { case permissionDenied(String), deviceUnavailable(String), writerFailed(String) }`
  - `public protocol TrackRecorder: AnyObject { func start(outputURL: URL) async throws; func stop() async throws }` — контракт: `start` возвращается когда трек реально пишет; `stop` финализирует файл.
  - `struct RecordedTrackResult: Equatable { public let file: String; public init(file: String) }` (имя файла внутри пакета).
  - Никакой логики — задача фиксирует контракт и типы ошибок, тест — только на Equatable/описания ошибок (компилируемость протокола проверяется конформером-заглушкой в тестах Task 5).

- [ ] **Step 1: Тест**

```swift
import XCTest
@testable import Recorder

final class TrackRecorderTests: XCTestCase {
    func testRecordingErrorEquatable() {
        XCTAssertEqual(RecordingError.permissionDenied("screen"),
                       RecordingError.permissionDenied("screen"))
        XCTAssertNotEqual(RecordingError.permissionDenied("screen"),
                          RecordingError.deviceUnavailable("screen"))
    }

    func testRecordedTrackResult() {
        XCTAssertEqual(RecordedTrackResult(file: "screen.mp4"),
                       RecordedTrackResult(file: "screen.mp4"))
    }
}
```

- [ ] **Step 2: RED.** - [ ] **Step 3: Реализация** (типы из Interfaces, дословно). - [ ] **Step 4: GREEN.** - [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): track recorder protocol and recording errors"
```

---

### Task 5: RecordingSession — оркестратор мультитрек-записи

**Files:**
- Create: `apps/macos/QreataKit/Sources/Recorder/RecordingSession.swift`
- Test: `apps/macos/QreataKit/Tests/RecorderTests/RecordingSessionTests.swift`

**Interfaces:**
- Consumes: `TrackRecorder`, `ProjectStore`, `ProjectManifest`, `RecordingConfiguration`, `Dimensions`.
- Produces:
  - `struct RecordingTracks { public let screen: TrackRecorder; public let camera: TrackRecorder?; public let mic: TrackRecorder?; public init(...) }`
  - `public final class RecordingSession`:
    - `init(store: ProjectStore, tracks: RecordingTracks, configuration: RecordingConfiguration, clock: @escaping () -> Double = { Date().timeIntervalSinceReferenceDate }, now: @escaping () -> String = { ISO8601DateFormatter().string(from: Date()) })`
    - `func start(projectURL: URL, dimensions: Dimensions) async throws` — запоминает URL/размеры/время старта (`clock()`), стартует все треки (screen обязателен; camera/mic — если не nil). Если любой `start` кинул — уже стартовавшие треки останавливаются, ошибка пробрасывается.
    - `func elapsed() -> Double` — `clock() - startTime` (0 до старта).
    - `var cursor: CursorEventAccumulator` — public var, оркестратор владеет аккумулятором; вызывающий (UI/CLI) передаёт события с `t: session.elapsed()`.
    - `func stop() async throws -> URL` — останавливает треки (в обратном порядке), строит `ProjectManifest.standard(duration: elapsed(), width:, height:, fps: configuration.fps, hasCamera:, hasMic:, hasCursor: true, now: now())`, вызывает `store.create`, сохраняет `cursor.timeline`, возвращает URL пакета.
  - Семантика длительности: duration манифеста = elapsed на момент stop.

- [ ] **Step 1: Падающие тесты** (фейковый рекордер фиксирует вызовы)

```swift
import XCTest
import EditModel
@testable import Recorder

final class FakeRecorder: TrackRecorder {
    var started: URL?
    var stopped = false
    var failOnStart = false
    func start(outputURL: URL) async throws {
        if failOnStart { throw RecordingError.deviceUnavailable("fake") }
        started = outputURL
    }
    func stop() async throws { stopped = true }
}

final class RecordingSessionTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-session-\(UUID().uuidString)/Rec.qreataproj")
    }
    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeSession(camera: FakeRecorder? = nil, mic: FakeRecorder? = nil,
                     screen: FakeRecorder = FakeRecorder(),
                     clockValues: [Double] = [100, 130]) -> RecordingSession {
        var values = clockValues
        return RecordingSession(
            store: ProjectStore(),
            tracks: RecordingTracks(screen: screen, camera: camera, mic: mic),
            configuration: RecordingConfiguration(captureCamera: camera != nil,
                                                  captureMic: mic != nil),
            clock: { values.isEmpty ? 0 : values.removeFirst() },
            now: { "2026-08-09T10:00:00.000Z" })
    }

    func testStartRoutesTracksToCanonicalFiles() async throws {
        let screen = FakeRecorder(); let camera = FakeRecorder(); let mic = FakeRecorder()
        let s = makeSession(camera: camera, mic: mic, screen: screen)
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))
        XCTAssertEqual(screen.started?.lastPathComponent, "screen.mp4")
        XCTAssertEqual(camera.started?.lastPathComponent, "camera.mp4")
        XCTAssertEqual(mic.started?.lastPathComponent, "mic.m4a")
    }

    func testStopWritesProjectWithElapsedDuration() async throws {
        let s = makeSession()  // clock: start=100, stop=130 → duration 30
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 1920, height: 1080))
        let url = try await s.stop()
        let manifest = try ProjectStore().loadManifest(from: url)
        XCTAssertEqual(manifest.durationSeconds, 30)
        XCTAssertEqual(manifest.width, 1920)
        XCTAssertNil(manifest.cameraFile)
        XCTAssertEqual(manifest.cursorFile, "cursor.json")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: url.appendingPathComponent("cursor.json").path))
    }

    func testStartFailureStopsAlreadyStartedTracks() async {
        let screen = FakeRecorder()
        let camera = FakeRecorder(); camera.failOnStart = true
        let s = makeSession(camera: camera, screen: screen)
        do {
            try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
            XCTFail("expected throw")
        } catch {
            XCTAssertTrue(screen.stopped)
        }
    }

    func testCursorEventsLandInSavedTimeline() async throws {
        let s = makeSession(clockValues: [100, 105, 130])  // start, elapsed, stop
        try await s.start(projectURL: dir, dimensions: Dimensions(width: 100, height: 100))
        s.cursor.recordClick(t: s.elapsed(), x: 0.5, y: 0.5, down: true)  // t = 5
        let url = try await s.stop()
        let data = try Data(contentsOf: url.appendingPathComponent("cursor.json"))
        let timeline = try JSONDecoder().decode(CursorTimeline.self, from: data)
        XCTAssertEqual(timeline.events.map(\.t), [5])
    }
}
```

- [ ] **Step 2: RED.**

- [ ] **Step 3: Реализация**

```swift
import Foundation
import EditModel

public struct RecordingTracks {
    public let screen: TrackRecorder
    public let camera: TrackRecorder?
    public let mic: TrackRecorder?
    public init(screen: TrackRecorder, camera: TrackRecorder? = nil,
                mic: TrackRecorder? = nil) {
        self.screen = screen; self.camera = camera; self.mic = mic
    }
}

public final class RecordingSession {
    private let store: ProjectStore
    private let tracks: RecordingTracks
    private let configuration: RecordingConfiguration
    private let clock: () -> Double
    private let now: () -> String

    private var projectURL: URL?
    private var dimensions = Dimensions(width: 0, height: 0)
    private var startTime: Double?
    public var cursor = CursorEventAccumulator()

    public init(store: ProjectStore, tracks: RecordingTracks,
                configuration: RecordingConfiguration,
                clock: @escaping () -> Double = { Date().timeIntervalSinceReferenceDate },
                now: @escaping () -> String = { ISO8601DateFormatter().string(from: Date()) }) {
        self.store = store; self.tracks = tracks
        self.configuration = configuration; self.clock = clock; self.now = now
    }

    public func elapsed() -> Double {
        guard let startTime else { return 0 }
        return clock() - startTime
    }

    public func start(projectURL: URL, dimensions: Dimensions) async throws {
        self.projectURL = projectURL
        self.dimensions = dimensions
        try FileManager.default.createDirectory(at: projectURL,
                                                withIntermediateDirectories: true)
        startTime = clock()
        var started: [TrackRecorder] = []
        do {
            for (recorder, file) in activeTracks() {
                try await recorder.start(outputURL: projectURL.appendingPathComponent(file))
                started.append(recorder)
            }
        } catch {
            for recorder in started.reversed() { try? await recorder.stop() }
            throw error
        }
    }

    public func stop() async throws -> URL {
        guard let projectURL else { throw RecordingError.writerFailed("not started") }
        let duration = elapsed()
        for (recorder, _) in activeTracks().reversed() { try await recorder.stop() }
        let manifest = ProjectManifest.standard(
            duration: duration, width: dimensions.width, height: dimensions.height,
            fps: configuration.fps, hasCamera: tracks.camera != nil,
            hasMic: tracks.mic != nil, hasCursor: true, now: now())
        try store.create(at: projectURL, manifest: manifest)
        try store.saveCursorTimeline(cursor.timeline, to: projectURL)
        return projectURL
    }

    private func activeTracks() -> [(TrackRecorder, String)] {
        var list: [(TrackRecorder, String)] = [(tracks.screen, "screen.mp4")]
        if let camera = tracks.camera { list.append((camera, "camera.mp4")) }
        if let mic = tracks.mic { list.append((mic, "mic.m4a")) }
        return list
    }
}
```

- [ ] **Step 4: GREEN.** - [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): recording session orchestrator with track lifecycle"
```

---

### Task 6: Live-рекордеры экрана (ScreenCaptureKit) — ScreenTrackRecorderLive

**Files:**
- Create: `apps/macos/QreataKit/Sources/Recorder/ScreenTrackRecorderLive.swift`
- Create: `apps/macos/QreataKit/Sources/Recorder/DisplayInfo.swift`

**Interfaces:**
- Consumes: `TrackRecorder`, `RecordingConfiguration`, `Dimensions`, `RecordingError`.
- Produces:
  - `struct DisplayInfo { public let displayID: CGDirectDisplayID; public let width: Int; public let height: Int; public let scaleFactor: Double }` + `static func mainDisplay() async throws -> DisplayInfo` (через `SCShareableContent.current`).
  - `final class ScreenTrackRecorderLive: NSObject, TrackRecorder, SCStreamOutput` — захват основного дисплея:
    - `init(display: DisplayInfo, configuration: RecordingConfiguration, dimensions: Dimensions)`
    - `SCStreamConfiguration`: `width/height` из `dimensions`, `showsCursor = false`, `minimumFrameInterval = CMTime(value: 1, timescale: Int32(configuration.fps))`, `capturesAudio = true` (системный звук в дорожку экрана).
    - Запись через `AVAssetWriter` (`.mp4`): видео H.264 (`AVVideoCodecType.h264`, `AVVideoAverageBitRateKey: configuration.videoBitrate`), аудио AAC 48kHz stereo (`AVVideoAverageBitRateKey → AVEncoderBitRateKey: RecordingConfiguration.audioBitrate`).
    - `start(outputURL:)`: собрать writer + `SCStream`, `addStreamOutput(self, type: .screen …)` и `.audio`, `try await stream.startCapture()`; первый видеосэмпл стартует сессию writer'а (`startSession(atSourceTime:)`).
    - `stop()`: `try await stream.stopCapture()`, `finishWriting`.
    - Ошибки маппить в `RecordingError.permissionDenied("screen")` (SCStreamError user declined) / `.writerFailed`.
- Это тонкая IO-обёртка: юнит-тестов нет, проверка — смоук-CLI (Task 8). Файл обязан компилироваться; сложную логику (маппинг ошибок, конфиг writer'а) выносить в маленькие чистые функции внутри файла.
- Референс-код в брифе не даётся целиком: точная сигнатура SCK API проверяется по SDK; семантика зафиксирована выше. Всё непонятное — DONE_WITH_CONCERNS с вопросами, не гадать.

- [ ] **Step 1: Реализация** (компилируемость: `swift build 2>&1 | tail -3` без ошибок и warnings).
- [ ] **Step 2: Прогнать `swift test`** — существующие тесты не сломаны.
- [ ] **Step 3: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): live screen track recorder via ScreenCaptureKit"
```

---

### Task 7: Live-рекордеры камеры и микрофона

**Files:**
- Create: `apps/macos/QreataKit/Sources/Recorder/CameraTrackRecorderLive.swift`
- Create: `apps/macos/QreataKit/Sources/Recorder/MicTrackRecorderLive.swift`

**Interfaces:**
- Consumes: `TrackRecorder`, `RecordingError`, `RecordingConfiguration`.
- Produces:
  - `final class CameraTrackRecorderLive: NSObject, TrackRecorder` — `AVCaptureSession` (`.high`), default video device → `AVCaptureMovieFileOutput` в `camera.mp4`; `start` ждёт `fileOutput(_:didStartRecordingTo:)`; ошибки → `.deviceUnavailable("camera")` / `.permissionDenied("camera")`.
  - `final class MicTrackRecorderLive: NSObject, TrackRecorder` — `AVAudioRecorder` (или AVCaptureSession+AudioDataOutput, на выбор реализатора — простейший работающий вариант) в `mic.m4a`: AAC (`kAudioFormatMPEG4AAC`), 48kHz, `RecordingConfiguration.audioBitrate`.
- Тонкие IO-обёртки: юнит-тестов нет, компилируемость + смоук (Task 8). Неясности → DONE_WITH_CONCERNS.

- [ ] **Step 1: Реализация** (`swift build` чисто). - [ ] **Step 2: `swift test` не сломан.** - [ ] **Step 3: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): live camera and microphone track recorders"
```

---

### Task 8: Смоук-CLI qreata-smoke + гейт покрытия для Live-файлов

**Files:**
- Modify: `apps/macos/QreataKit/Package.swift` (добавить executable-таргет)
- Create: `apps/macos/QreataKit/Sources/qreata-smoke/main.swift`
- Modify: `apps/macos/QreataKit/scripts/check-coverage.sh` (исключить `Live|qreata-smoke` из подсчёта)

**Interfaces:**
- Consumes: всё из Recorder.
- Produces: executable `qreata-smoke`:
  - `swift run qreata-smoke record [seconds]` (default 5) — пишет экран (+камера при `--camera`, +микрофон при `--mic`) в `~/Desktop/QreataSmoke-<timestamp>.qreataproj`, двигая запись через `RecordingSession`; по завершении печатает манифест и размеры файлов.
  - `swift run qreata-smoke validate <path.qreataproj>` — читает манифест/edit.json/cursor.json через `ProjectStore`, печатает сводку, exit 1 при ошибке.
  - Курсор-события в смоуке: `NSEvent.addGlobalMonitorForEvents` (mouseMoved/click) → `session.cursor` с `t: session.elapsed()`; если Accessibility-разрешения нет — предупреждение, запись продолжается без курсора.

- [ ] **Step 1: Package.swift** — добавить `.executableTarget(name: "qreata-smoke", dependencies: ["Recorder", "EditModel"])` и `.executable(name: "qreata-smoke", targets: ["qreata-smoke"])` в products.
- [ ] **Step 2: main.swift** — разбор аргументов маленькими функциями; сборка `RecordingSession` из live-рекордеров (`DisplayInfo.mainDisplay()` → `configuration.dimensions(...)`).
- [ ] **Step 3: check-coverage.sh** — `-ignore-filename-regex 'Tests|.build|Live|qreata-smoke'`.
- [ ] **Step 4: Проверка**: `swift build` чисто; `swift test` зелёный; `./scripts/check-coverage.sh` ≥ 95; `swift run qreata-smoke validate /nonexistent` печатает ошибку и exit 1 (это можно проверить без TCC-разрешений).
- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): qreata-smoke CLI for manual recording verification"
```

---

### Task 9: Ручной смоук-тест записи (человек у клавиатуры)

**Files:** нет (только отчёт).

Выполняется Евгением по инструкции контроллера:
- [ ] **Step 1:** `cd apps/macos/QreataKit && swift run qreata-smoke record 5` — при первом запуске macOS попросит разрешение Screen Recording для терминала; выдать и перезапустить команду.
- [ ] **Step 2:** `swift run qreata-smoke record 5 --camera --mic` (разрешения Camera/Microphone).
- [ ] **Step 3:** `swift run qreata-smoke validate ~/Desktop/QreataSmoke-*.qreataproj` — сводка без ошибок.
- [ ] **Step 4:** Открыть `screen.mp4`/`camera.mp4` в QuickTime — картинка и звук на месте, длительность ~5 с, курсора на экранном видео НЕТ.
- [ ] Контроллер фиксирует результат в леджере; провалы уходят в фикс-луп Task 6/7.
