# macOS App — Plan 1: каркас apps/macos + модуль EditModel

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Создать SwiftPM-каркас нативного приложения и полностью реализовать чистый модуль EditModel (модель данных + математика таймлайна) с ~100% покрытием.

**Architecture:** EditModel — чистый Swift-модуль без UI и IO: Codable-структуры состояния редактирования (совместимые по JSON с веб-схемой `VideoEditState`), операции над сегментами/zoom-регионами с инвариантами, маппинг времени edited↔source, интерполяция zoom, undo/redo. Все последующие модули (Recorder, RenderEngine, UI) зависят от него.

**Tech Stack:** Swift (tools-version 5.10), SwiftPM, XCTest. Спека: `docs/superpowers/specs/2026-08-09-macos-app-design.md`.

## Global Constraints

- Минимальная платформа: macOS 14.
- CRAP < 5 для каждой функции: цикломатическая сложность ≤ 4 при 100% покрытии ветвей тестами; функции маленькие, ветвления выносить в отдельные функции.
- JSON-совместимость с веб-схемой `packages/contracts/src/video-library.ts:31-79`: имена полей в точности `segments`, `zoomRegions`, `startTime`, `endTime`, `zoom`, `x`, `y`, `easeIn`, `easeOut`, `background.type` со значениями `"solid"|"gradient"|"blur"|"image"`, `videoPadding`, `videoBorderRadius`, `updatedAt`.
- Минимальная длина сегмента: 0.5 c (константа `Timeline.minSegmentLength`).
- Диапазоны: zoom 1.2–4.0; x,y 0–100; easeIn/easeOut 0–1; videoPadding 0–100; videoBorderRadius 0–48.
- Тесты запускать из `apps/macos/QreataKit`: `swift test 2>&1 | tail -20`.
- Коммиты после каждой задачи, сообщения на английском.

---

### Task 1: SwiftPM-каркас

**Files:**
- Create: `apps/macos/QreataKit/Package.swift`
- Create: `apps/macos/QreataKit/Sources/EditModel/EditModel.swift` (пустой маркер модуля)
- Create: `apps/macos/QreataKit/Tests/EditModelTests/SmokeTests.swift`

**Interfaces:**
- Produces: SwiftPM-пакет `QreataKit` с таргетом `EditModel` и тест-таргетом.

- [ ] **Step 1: Создать Package.swift**

```swift
// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "QreataKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "EditModel", targets: ["EditModel"])
    ],
    targets: [
        .target(name: "EditModel"),
        .testTarget(name: "EditModelTests", dependencies: ["EditModel"])
    ]
)
```

`Sources/EditModel/EditModel.swift`:

```swift
public enum EditModelModule {
    public static let name = "EditModel"
}
```

`Tests/EditModelTests/SmokeTests.swift`:

```swift
import XCTest
@testable import EditModel

final class SmokeTests: XCTestCase {
    func testModuleLoads() {
        XCTAssertEqual(EditModelModule.name, "EditModel")
    }
}
```

- [ ] **Step 2: Проверить сборку и тесты**

Run: `cd apps/macos/QreataKit && swift test 2>&1 | tail -5`
Expected: `Test Suite 'All tests' passed`, 1 test.

- [ ] **Step 3: Commit**

```bash
git add apps/macos
git commit -m "feat(macos): scaffold QreataKit SwiftPM package with EditModel target"
```

---

### Task 2: Codable-типы EditState с JSON-совместимостью

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/EditState.swift`
- Delete: `apps/macos/QreataKit/Sources/EditModel/EditModel.swift` (маркер больше не нужен; удалить и `SmokeTests.swift`)
- Test: `apps/macos/QreataKit/Tests/EditModelTests/EditStateCodableTests.swift`

**Interfaces:**
- Produces:
  - `struct EditSegment: Codable, Equatable, Identifiable { var id: String; var start: Double; var end: Double }`
  - `struct ZoomRegion: Codable, Equatable, Identifiable { var id: String; var startTime: Double; var endTime: Double; var zoom: Double; var x: Double; var y: Double; var easeIn: Double; var easeOut: Double }`
  - `enum BackgroundType: String, Codable { case solid, gradient, blur, image }`
  - `struct BackgroundState: Codable, Equatable { var type: BackgroundType; var color: String?; var gradientFrom: String?; var gradientTo: String?; var gradientAngle: Double?; var blurAmount: Double?; var imageUrl: String? }`
  - `struct CameraLayer: Codable, Equatable { var enabled: Bool; var shape: CameraShape; var x: Double; var y: Double; var size: Double; var hiddenRanges: [TimeRange] }`
  - `enum CameraShape: String, Codable { case circle, rounded, square }`
  - `struct TimeRange: Codable, Equatable { var start: Double; var end: Double }`
  - `struct EditState: Codable, Equatable { var version: Int; var segments: [EditSegment]; var zoomRegions: [ZoomRegion]; var background: BackgroundState; var videoPadding: Double; var videoBorderRadius: Double; var cameraLayer: CameraLayer?; var updatedAt: String }`
  - `extension EditState { static func initial(duration: Double, now: String) -> EditState }` — один сегмент 0…duration, пустые регионы, фон `.solid` цвет `"#0f172a"`, padding 0, radius 0, cameraLayer nil.

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class EditStateCodableTests: XCTestCase {
    // JSON из веб-версии должен декодироваться без потерь
    func testDecodesWebEditStateJSON() throws {
        let json = """
        {"version":1,
         "segments":[{"id":"s1","start":0,"end":12.5}],
         "zoomRegions":[{"id":"z1","startTime":1,"endTime":3,"zoom":2.0,
                         "x":50,"y":40,"easeIn":0.5,"easeOut":0.5}],
         "background":{"type":"gradient","gradientFrom":"#111","gradientTo":"#222","gradientAngle":45},
         "videoPadding":16,"videoBorderRadius":12,
         "updatedAt":"2026-08-09T10:00:00.000Z"}
        """.data(using: .utf8)!
        let state = try JSONDecoder().decode(EditState.self, from: json)
        XCTAssertEqual(state.segments, [EditSegment(id: "s1", start: 0, end: 12.5)])
        XCTAssertEqual(state.zoomRegions.first?.zoom, 2.0)
        XCTAssertEqual(state.background.type, .gradient)
        XCTAssertNil(state.cameraLayer) // web-JSON без cameraLayer валиден
    }

    func testRoundTripPreservesState() throws {
        var state = EditState.initial(duration: 10, now: "2026-08-09T10:00:00.000Z")
        state.cameraLayer = CameraLayer(
            enabled: true, shape: .circle, x: 90, y: 90, size: 20,
            hiddenRanges: [TimeRange(start: 2, end: 4)])
        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(EditState.self, from: data)
        XCTAssertEqual(decoded, state)
    }

    func testInitialStateHasSingleFullSegment() {
        let state = EditState.initial(duration: 42, now: "t")
        XCTAssertEqual(state.segments.count, 1)
        XCTAssertEqual(state.segments[0].start, 0)
        XCTAssertEqual(state.segments[0].end, 42)
        XCTAssertEqual(state.version, 1)
    }
}
```

- [ ] **Step 2: Запустить, убедиться что падают**

Run: `cd apps/macos/QreataKit && swift test 2>&1 | tail -5`
Expected: ошибка компиляции — типы не определены.

- [ ] **Step 3: Реализовать типы**

`EditState.swift` — объявить все структуры из блока Interfaces (поля — сохранённые свойства, без CodingKeys: имена совпадают с JSON). Реализация `initial`:

```swift
public static func initial(duration: Double, now: String) -> EditState {
    EditState(
        version: 1,
        segments: [EditSegment(id: "s1", start: 0, end: duration)],
        zoomRegions: [],
        background: BackgroundState(type: .solid, color: "#0f172a",
                                    gradientFrom: nil, gradientTo: nil,
                                    gradientAngle: nil, blurAmount: nil, imageUrl: nil),
        videoPadding: 0,
        videoBorderRadius: 0,
        cameraLayer: nil,
        updatedAt: now)
}
```

Все типы и поля `public`, с public-инициализаторами (memberwise-инициализаторы в Swift internal — написать явные).

- [ ] **Step 4: Тесты зелёные**

Run: `cd apps/macos/QreataKit && swift test 2>&1 | tail -5`
Expected: PASS, 3 теста.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): EditState Codable types compatible with web VideoEditState JSON"
```

---

### Task 3: Timeline — длительность и маппинг времени

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/Timeline.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/TimelineTests.swift`

**Interfaces:**
- Consumes: `EditSegment` (Task 2).
- Produces:
  - `enum Timeline` (namespace) c `static let minSegmentLength: Double = 0.5`
  - `static func editedDuration(_ segments: [EditSegment]) -> Double` — сумма длин.
  - `static func sourceTime(forEdited t: Double, in segments: [EditSegment]) -> Double` — t в «склеенной» шкале → время исходника; t за пределами клампится в последний кадр.
  - `static func editedTime(forSource t: Double, in segments: [EditSegment]) -> Double` — обратный маппинг; если t внутри вырезанного участка — начало следующего сегмента (в edited-шкале), если после всех — editedDuration.

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class TimelineTests: XCTestCase {
    // два сегмента: [1,3] и [5,6] → edited-длительность 3
    let segs = [EditSegment(id: "a", start: 1, end: 3),
                EditSegment(id: "b", start: 5, end: 6)]

    func testEditedDuration() {
        XCTAssertEqual(Timeline.editedDuration(segs), 3, accuracy: 1e-9)
        XCTAssertEqual(Timeline.editedDuration([]), 0)
    }

    func testEditedToSource() {
        XCTAssertEqual(Timeline.sourceTime(forEdited: 0, in: segs), 1)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 1.5, in: segs), 2.5)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 2.0, in: segs), 5)   // граница
        XCTAssertEqual(Timeline.sourceTime(forEdited: 2.5, in: segs), 5.5)
        XCTAssertEqual(Timeline.sourceTime(forEdited: 99, in: segs), 6)    // кламп
    }

    func testSourceToEdited() {
        XCTAssertEqual(Timeline.editedTime(forSource: 1, in: segs), 0)
        XCTAssertEqual(Timeline.editedTime(forSource: 2.5, in: segs), 1.5)
        XCTAssertEqual(Timeline.editedTime(forSource: 4, in: segs), 2)     // в вырезке → старт "b"
        XCTAssertEqual(Timeline.editedTime(forSource: 5.5, in: segs), 2.5)
        XCTAssertEqual(Timeline.editedTime(forSource: 99, in: segs), 3)    // после всех
        XCTAssertEqual(Timeline.editedTime(forSource: 0.5, in: segs), 0)   // до первого
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`, ошибка компиляции.

- [ ] **Step 3: Реализация**

```swift
public enum Timeline {
    public static let minSegmentLength: Double = 0.5

    public static func editedDuration(_ segments: [EditSegment]) -> Double {
        segments.reduce(0) { $0 + ($1.end - $1.start) }
    }

    public static func sourceTime(forEdited t: Double, in segments: [EditSegment]) -> Double {
        var remaining = max(0, t)
        for seg in segments {
            let len = seg.end - seg.start
            if remaining < len { return seg.start + remaining }
            remaining -= len
        }
        return segments.last?.end ?? 0
    }

    public static func editedTime(forSource t: Double, in segments: [EditSegment]) -> Double {
        var accumulated: Double = 0
        for seg in segments {
            if t < seg.start { return accumulated }
            if t < seg.end { return accumulated + (t - seg.start) }
            accumulated += seg.end - seg.start
        }
        return accumulated
    }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): timeline duration and edited<->source time mapping"
```

---

### Task 4: Операции над сегментами — split, delete, trim

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/SegmentOperations.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/SegmentOperationsTests.swift`

**Interfaces:**
- Consumes: `EditSegment`, `Timeline.minSegmentLength`, `Timeline.sourceTime(forEdited:in:)` (Tasks 2–3).
- Produces (все — чистые функции, возвращают новый массив или nil если операция невалидна):
  - `enum SegmentOperations`
  - `static func split(_ segments: [EditSegment], atEdited t: Double, newId: () -> String) -> [EditSegment]?` — делит сегмент под edited-временем t на два; nil, если любая из половин короче `minSegmentLength`. Новый правый сегмент получает id из `newId()`.
  - `static func delete(_ segments: [EditSegment], id: String) -> [EditSegment]?` — nil, если сегмент не найден или это последний оставшийся.
  - `static func trim(_ segments: [EditSegment], id: String, newStart: Double, newEnd: Double) -> [EditSegment]?` — заменяет границы сегмента; nil при нарушении инвариантов (длина < min, пересечение с соседями, выход за границы соседних вырезок недопустим — новые границы должны оставаться в пределах (prev.end, next.start), где prev/next — соседние сегменты, или 0/∞ на краях).

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class SegmentOperationsTests: XCTestCase {
    let segs = [EditSegment(id: "a", start: 1, end: 3),
                EditSegment(id: "b", start: 5, end: 6)]

    func testSplitMiddle() {
        let out = SegmentOperations.split(segs, atEdited: 1.0, newId: { "n" })
        XCTAssertEqual(out, [EditSegment(id: "a", start: 1, end: 2),
                             EditSegment(id: "n", start: 2, end: 3),
                             EditSegment(id: "b", start: 5, end: 6)])
    }

    func testSplitTooCloseToEdgeReturnsNil() {
        XCTAssertNil(SegmentOperations.split(segs, atEdited: 0.2, newId: { "n" }))  // левая часть 0.2 < 0.5
        XCTAssertNil(SegmentOperations.split(segs, atEdited: 1.8, newId: { "n" }))  // правая часть 0.2
    }

    func testDelete() {
        XCTAssertEqual(SegmentOperations.delete(segs, id: "a"),
                       [EditSegment(id: "b", start: 5, end: 6)])
        XCTAssertNil(SegmentOperations.delete(segs, id: "missing"))
        XCTAssertNil(SegmentOperations.delete([segs[0]], id: "a"))  // последний нельзя
    }

    func testTrimValid() {
        let out = SegmentOperations.trim(segs, id: "a", newStart: 0.5, newEnd: 3.5)
        XCTAssertEqual(out?.first, EditSegment(id: "a", start: 0.5, end: 3.5))
    }

    func testTrimInvalid() {
        XCTAssertNil(SegmentOperations.trim(segs, id: "a", newStart: 2.8, newEnd: 3))    // < 0.5
        XCTAssertNil(SegmentOperations.trim(segs, id: "a", newStart: 1, newEnd: 5.5))    // залез на "b"
        XCTAssertNil(SegmentOperations.trim(segs, id: "b", newStart: 2.5, newEnd: 6))    // залез на "a"
        XCTAssertNil(SegmentOperations.trim(segs, id: "a", newStart: -1, newEnd: 3))     // < 0
        XCTAssertNil(SegmentOperations.trim(segs, id: "zzz", newStart: 1, newEnd: 2))    // нет id
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

Каждую проверку инварианта — отдельной маленькой функцией (`isLongEnough`, `fitsBetweenNeighbors`), чтобы сложность каждой функции оставалась ≤ 4:

```swift
public enum SegmentOperations {
    public static func split(_ segments: [EditSegment], atEdited t: Double,
                             newId: () -> String) -> [EditSegment]? {
        let source = Timeline.sourceTime(forEdited: t, in: segments)
        guard let idx = segments.firstIndex(where: { source > $0.start && source < $0.end })
        else { return nil }
        let seg = segments[idx]
        guard isLongEnough(seg.start, source), isLongEnough(source, seg.end) else { return nil }
        var out = segments
        out[idx] = EditSegment(id: seg.id, start: seg.start, end: source)
        out.insert(EditSegment(id: newId(), start: source, end: seg.end), at: idx + 1)
        return out
    }

    public static func delete(_ segments: [EditSegment], id: String) -> [EditSegment]? {
        guard segments.count > 1, segments.contains(where: { $0.id == id }) else { return nil }
        return segments.filter { $0.id != id }
    }

    public static func trim(_ segments: [EditSegment], id: String,
                            newStart: Double, newEnd: Double) -> [EditSegment]? {
        guard let idx = segments.firstIndex(where: { $0.id == id }),
              newStart >= 0, isLongEnough(newStart, newEnd),
              fits(segments, idx: idx, start: newStart, end: newEnd) else { return nil }
        var out = segments
        out[idx] = EditSegment(id: id, start: newStart, end: newEnd)
        return out
    }

    static func isLongEnough(_ start: Double, _ end: Double) -> Bool {
        end - start >= Timeline.minSegmentLength
    }

    static func fits(_ segments: [EditSegment], idx: Int, start: Double, end: Double) -> Bool {
        let prevEnd = idx > 0 ? segments[idx - 1].end : 0
        let nextStart = idx < segments.count - 1 ? segments[idx + 1].start : .infinity
        return start >= prevEnd && end <= nextStart
    }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): segment split/delete/trim operations with invariants"
```

---

### Task 5: Операции над zoom-регионами

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/ZoomOperations.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/ZoomOperationsTests.swift`

**Interfaces:**
- Consumes: `ZoomRegion` (Task 2).
- Produces:
  - `enum ZoomOperations`
  - `static func add(_ regions: [ZoomRegion], startTime: Double, endTime: Double, x: Double, y: Double, id: String) -> [ZoomRegion]?` — добавляет регион (zoom по умолчанию 2.0, easeIn/easeOut 0.5), сортирует по startTime; nil при длине < 0.5 c или пересечении с существующим.
  - `static func update(_ regions: [ZoomRegion], id: String, mutate: (inout ZoomRegion) -> Void) -> [ZoomRegion]?` — применяет изменение и клампит поля в допустимые диапазоны (zoom 1.2–4.0, x/y 0–100, easeIn/easeOut 0–1); nil если id не найден или после мутации регион пересекается с соседями/длина < 0.5.
  - `static func remove(_ regions: [ZoomRegion], id: String) -> [ZoomRegion]` — удаление (отсутствующий id — no-op).
  - `static func clamp(_ region: ZoomRegion) -> ZoomRegion` — кламп всех полей (используется `update`, публична для UI).

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class ZoomOperationsTests: XCTestCase {
    let regions = [ZoomRegion(id: "z1", startTime: 1, endTime: 3, zoom: 2,
                              x: 50, y: 50, easeIn: 0.5, easeOut: 0.5)]

    func testAddSortedNoOverlap() {
        let out = ZoomOperations.add(regions, startTime: 4, endTime: 6, x: 10, y: 20, id: "z2")
        XCTAssertEqual(out?.map(\.id), ["z1", "z2"])
        let out2 = ZoomOperations.add(regions, startTime: 0, endTime: 0.9, x: 0, y: 0, id: "z0")
        XCTAssertEqual(out2?.map(\.id), ["z0", "z1"])
    }

    func testAddRejectsOverlapAndShort() {
        XCTAssertNil(ZoomOperations.add(regions, startTime: 2, endTime: 5, x: 0, y: 0, id: "n"))
        XCTAssertNil(ZoomOperations.add(regions, startTime: 4, endTime: 4.2, x: 0, y: 0, id: "n"))
    }

    func testUpdateClampsValues() {
        let out = ZoomOperations.update(regions, id: "z1") { $0.zoom = 99; $0.x = -5 }
        XCTAssertEqual(out?.first?.zoom, 4.0)
        XCTAssertEqual(out?.first?.x, 0)
    }

    func testUpdateRejectsBadTimes() {
        XCTAssertNil(ZoomOperations.update(regions, id: "z1") { $0.endTime = 1.2 }) // < 0.5
        XCTAssertNil(ZoomOperations.update(regions, id: "nope") { _ in })
    }

    func testRemove() {
        XCTAssertEqual(ZoomOperations.remove(regions, id: "z1"), [])
        XCTAssertEqual(ZoomOperations.remove(regions, id: "nope"), regions)
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

Вспомогательные маленькие функции: `overlaps(_:with:)` (проверка пересечения интервалов), `clampField`. `add` строит регион, вставляет, сортирует, валидирует через общий `isValid(regions)`; `update` мутирует копию, клампит, валидирует тем же `isValid`.

```swift
public enum ZoomOperations {
    public static func add(_ regions: [ZoomRegion], startTime: Double, endTime: Double,
                           x: Double, y: Double, id: String) -> [ZoomRegion]? {
        let region = clamp(ZoomRegion(id: id, startTime: startTime, endTime: endTime,
                                      zoom: 2.0, x: x, y: y, easeIn: 0.5, easeOut: 0.5))
        let out = (regions + [region]).sorted { $0.startTime < $1.startTime }
        return isValid(out) ? out : nil
    }

    public static func update(_ regions: [ZoomRegion], id: String,
                              mutate: (inout ZoomRegion) -> Void) -> [ZoomRegion]? {
        guard let idx = regions.firstIndex(where: { $0.id == id }) else { return nil }
        var out = regions
        mutate(&out[idx])
        out[idx] = clamp(out[idx])
        out.sort { $0.startTime < $1.startTime }
        return isValid(out) ? out : nil
    }

    public static func remove(_ regions: [ZoomRegion], id: String) -> [ZoomRegion] {
        regions.filter { $0.id != id }
    }

    public static func clamp(_ r: ZoomRegion) -> ZoomRegion {
        var out = r
        out.zoom = min(4.0, max(1.2, r.zoom))
        out.x = min(100, max(0, r.x))
        out.y = min(100, max(0, r.y))
        out.easeIn = min(1, max(0, r.easeIn))
        out.easeOut = min(1, max(0, r.easeOut))
        return out
    }

    static func isValid(_ sorted: [ZoomRegion]) -> Bool {
        for (i, r) in sorted.enumerated() {
            if r.endTime - r.startTime < Timeline.minSegmentLength { return false }
            if i > 0 && r.startTime < sorted[i - 1].endTime { return false }
        }
        return true
    }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): zoom region add/update/remove with clamping and overlap checks"
```

---

### Task 6: Интерполяция zoom (ease-in/ease-out)

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/ZoomInterpolation.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/ZoomInterpolationTests.swift`

**Interfaces:**
- Consumes: `ZoomRegion` (Task 2).
- Produces:
  - `struct ZoomTransform: Equatable { var scale: Double; var focusX: Double; var focusY: Double }` — focusX/focusY в 0–100 (%).
  - `enum ZoomInterpolation`
  - `static func transform(at sourceTime: Double, regions: [ZoomRegion]) -> ZoomTransform` — вне регионов `ZoomTransform(scale: 1, focusX: 50, focusY: 50)`; внутри — scale интерполируется от 1 до `region.zoom` за ramp-время `easeIn * 1.0` c от начала региона (smoothstep-кривая `t*t*(3-2*t)`) и обратно к 1 за `easeOut * 1.0` c до конца; focus интерполируется от центра (50,50) к (x,y) той же кривой. Ramp-окна клампятся: `rampIn + rampOut ≤ длительность региона` (при нехватке делятся пропорционально).
  - `static func smoothstep(_ t: Double) -> Double` — публичная (нужна RenderEngine).

Семантика зафиксирована здесь (в вебе реальной интерполяции не было — это новый канон).

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class ZoomInterpolationTests: XCTestCase {
    // регион 2–6 c, zoom 3, focus (80,20), easeIn 0.5 → ramp 0.5c, easeOut 1.0 → ramp 1.0c
    let regions = [ZoomRegion(id: "z", startTime: 2, endTime: 6, zoom: 3,
                              x: 80, y: 20, easeIn: 0.5, easeOut: 1.0)]

    func testOutsideRegionIsIdentity() {
        XCTAssertEqual(ZoomInterpolation.transform(at: 0, regions: regions),
                       ZoomTransform(scale: 1, focusX: 50, focusY: 50))
        XCTAssertEqual(ZoomInterpolation.transform(at: 6.01, regions: regions).scale, 1)
    }

    func testPlateauIsFullZoom() {
        let t = ZoomInterpolation.transform(at: 4, regions: regions) // после ramp-in, до ramp-out
        XCTAssertEqual(t.scale, 3, accuracy: 1e-9)
        XCTAssertEqual(t.focusX, 80, accuracy: 1e-9)
        XCTAssertEqual(t.focusY, 20, accuracy: 1e-9)
    }

    func testRampInMidpoint() {
        // середина ramp-in (2.25c): smoothstep(0.5)=0.5 → scale 1 + (3-1)*0.5 = 2
        let t = ZoomInterpolation.transform(at: 2.25, regions: regions)
        XCTAssertEqual(t.scale, 2, accuracy: 1e-9)
        XCTAssertEqual(t.focusX, 65, accuracy: 1e-9) // 50 + (80-50)*0.5
    }

    func testRampOutMidpoint() {
        // ramp-out 5–6 c, середина 5.5: scale 3 → 1, на середине 2
        let t = ZoomInterpolation.transform(at: 5.5, regions: regions)
        XCTAssertEqual(t.scale, 2, accuracy: 1e-9)
    }

    func testZeroEaseIsInstant() {
        let hard = [ZoomRegion(id: "h", startTime: 1, endTime: 2, zoom: 2,
                               x: 50, y: 50, easeIn: 0, easeOut: 0)]
        XCTAssertEqual(ZoomInterpolation.transform(at: 1.0, regions: hard).scale, 2)
        XCTAssertEqual(ZoomInterpolation.transform(at: 2.0, regions: hard).scale, 2)
    }

    func testRampsShrinkProportionallyWhenRegionShort() {
        // регион 1c, easeIn 1 (1c) + easeOut 1 (1c) → делятся пропорционально: по 0.5c
        let short = [ZoomRegion(id: "s", startTime: 0, endTime: 1, zoom: 2,
                                x: 50, y: 50, easeIn: 1, easeOut: 1)]
        XCTAssertEqual(ZoomInterpolation.transform(at: 0.5, regions: short).scale, 2, accuracy: 1e-9)
    }

    func testSmoothstep() {
        XCTAssertEqual(ZoomInterpolation.smoothstep(0), 0)
        XCTAssertEqual(ZoomInterpolation.smoothstep(1), 1)
        XCTAssertEqual(ZoomInterpolation.smoothstep(0.5), 0.5, accuracy: 1e-9)
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

Разбить на маленькие функции: `activeRegion(at:)`, `rampWindows(for:)` (возвращает `(rampIn, rampOut)` с пропорциональным сжатием), `progress(at:in:)` (0–1 через smoothstep), `mix(_:_:_:)` (линейная интерполяция). `transform` — композиция этих функций, сложность ≤ 3.

```swift
public struct ZoomTransform: Equatable {
    public var scale: Double
    public var focusX: Double
    public var focusY: Double
    public init(scale: Double, focusX: Double, focusY: Double) {
        self.scale = scale; self.focusX = focusX; self.focusY = focusY
    }
}

public enum ZoomInterpolation {
    public static func transform(at t: Double, regions: [ZoomRegion]) -> ZoomTransform {
        guard let r = regions.first(where: { t >= $0.startTime && t <= $0.endTime })
        else { return ZoomTransform(scale: 1, focusX: 50, focusY: 50) }
        let p = progress(at: t, in: r)
        return ZoomTransform(scale: mix(1, r.zoom, p),
                             focusX: mix(50, r.x, p),
                             focusY: mix(50, r.y, p))
    }

    public static func smoothstep(_ t: Double) -> Double {
        let c = min(1, max(0, t))
        return c * c * (3 - 2 * c)
    }

    static func rampWindows(for r: ZoomRegion) -> (rampIn: Double, rampOut: Double) {
        let dur = r.endTime - r.startTime
        let wantIn = r.easeIn, wantOut = r.easeOut
        let total = wantIn + wantOut
        guard total > dur, total > 0 else { return (wantIn, wantOut) }
        return (wantIn * dur / total, wantOut * dur / total)
    }

    static func progress(at t: Double, in r: ZoomRegion) -> Double {
        let (rampIn, rampOut) = rampWindows(for: r)
        let inP = rampIn > 0 ? smoothstep((t - r.startTime) / rampIn) : 1
        let outP = rampOut > 0 ? smoothstep((r.endTime - t) / rampOut) : 1
        return min(inP, outP)
    }

    static func mix(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): zoom transform interpolation with smoothstep easing"
```

---

### Task 7: CameraLayer — видимость и кламп

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/CameraLayerLogic.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/CameraLayerLogicTests.swift`

**Interfaces:**
- Consumes: `CameraLayer`, `TimeRange` (Task 2).
- Produces:
  - `enum CameraLayerLogic`
  - `static func isVisible(_ layer: CameraLayer?, atSource t: Double) -> Bool` — false если layer nil или `enabled == false` или t внутри любого `hiddenRanges` (границы включительно).
  - `static func clamp(_ layer: CameraLayer) -> CameraLayer` — x/y в 0–100, size в 5–50.
  - `static func toggleHidden(_ layer: CameraLayer, range: TimeRange) -> CameraLayer` — добавляет диапазон, либо удаляет пересекающиеся с ним (тоггл: если range пересекает существующие — убрать их, иначе добавить); результат отсортирован по start.

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class CameraLayerLogicTests: XCTestCase {
    let layer = CameraLayer(enabled: true, shape: .circle, x: 90, y: 90, size: 20,
                            hiddenRanges: [TimeRange(start: 2, end: 4)])

    func testVisibility() {
        XCTAssertTrue(CameraLayerLogic.isVisible(layer, atSource: 1))
        XCTAssertFalse(CameraLayerLogic.isVisible(layer, atSource: 3))
        XCTAssertFalse(CameraLayerLogic.isVisible(layer, atSource: 2)) // граница
        XCTAssertFalse(CameraLayerLogic.isVisible(nil, atSource: 1))
        var off = layer; off.enabled = false
        XCTAssertFalse(CameraLayerLogic.isVisible(off, atSource: 1))
    }

    func testClamp() {
        var bad = layer; bad.x = 150; bad.size = 2
        let out = CameraLayerLogic.clamp(bad)
        XCTAssertEqual(out.x, 100)
        XCTAssertEqual(out.size, 5)
    }

    func testToggleHiddenAddsAndRemoves() {
        let added = CameraLayerLogic.toggleHidden(layer, range: TimeRange(start: 6, end: 8))
        XCTAssertEqual(added.hiddenRanges.map(\.start), [2, 6])
        let removed = CameraLayerLogic.toggleHidden(layer, range: TimeRange(start: 3, end: 5))
        XCTAssertEqual(removed.hiddenRanges, [])
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

```swift
public enum CameraLayerLogic {
    public static func isVisible(_ layer: CameraLayer?, atSource t: Double) -> Bool {
        guard let layer, layer.enabled else { return false }
        return !layer.hiddenRanges.contains { t >= $0.start && t <= $0.end }
    }

    public static func clamp(_ layer: CameraLayer) -> CameraLayer {
        var out = layer
        out.x = min(100, max(0, layer.x))
        out.y = min(100, max(0, layer.y))
        out.size = min(50, max(5, layer.size))
        return out
    }

    public static func toggleHidden(_ layer: CameraLayer, range: TimeRange) -> CameraLayer {
        var out = layer
        let overlapping = layer.hiddenRanges.filter { $0.start <= range.end && range.start <= $0.end }
        if overlapping.isEmpty {
            out.hiddenRanges = (layer.hiddenRanges + [range]).sorted { $0.start < $1.start }
        } else {
            out.hiddenRanges = layer.hiddenRanges.filter { r in !overlapping.contains(r) }
        }
        return out
    }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): camera layer visibility, clamping and hidden-range toggle"
```

---

### Task 8: CursorTimeline — модель и выборка

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/CursorTimeline.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/CursorTimelineTests.swift`

**Interfaces:**
- Produces:
  - `enum CursorEventType: String, Codable { case move, down, up, key }`
  - `struct CursorEvent: Codable, Equatable { var t: Double; var x: Double; var y: Double; var type: CursorEventType }` (x/y в 0–1, доля кадра)
  - `struct CursorTimeline: Codable, Equatable { var events: [CursorEvent] }` (события отсортированы по t)
  - `func position(at t: Double) -> (x: Double, y: Double)?` — линейная интерполяция между соседними move/down/up событиями; nil если событий нет; до первого — позиция первого, после последнего — последнего.
  - `func clicks(in range: TimeRange) -> [CursorEvent]` — события `down` в диапазоне (для v2 auto-zoom, фиксируем сейчас).

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class CursorTimelineTests: XCTestCase {
    let timeline = CursorTimeline(events: [
        CursorEvent(t: 1, x: 0.0, y: 0.0, type: .move),
        CursorEvent(t: 2, x: 1.0, y: 0.5, type: .move),
        CursorEvent(t: 2.5, x: 1.0, y: 0.5, type: .down),
    ])

    func testPositionInterpolates() {
        let p = timeline.position(at: 1.5)
        XCTAssertEqual(p?.x ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(p?.y ?? -1, 0.25, accuracy: 1e-9)
    }

    func testPositionClampsToEnds() {
        XCTAssertEqual(timeline.position(at: 0)?.x, 0.0)
        XCTAssertEqual(timeline.position(at: 99)?.x, 1.0)
        XCTAssertNil(CursorTimeline(events: []).position(at: 1))
    }

    func testClicksInRange() {
        XCTAssertEqual(timeline.clicks(in: TimeRange(start: 2, end: 3)).count, 1)
        XCTAssertEqual(timeline.clicks(in: TimeRange(start: 0, end: 1)).count, 0)
    }

    func testJSONFormat() throws {
        let data = try JSONEncoder().encode(timeline)
        let decoded = try JSONDecoder().decode(CursorTimeline.self, from: data)
        XCTAssertEqual(decoded, timeline)
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

`position(at:)` — бинарный поиск не обязателен (линейный проход допустим, вызовы редкие в v1); выделить `interpolate(between:and:at:)` отдельной функцией.

```swift
public enum CursorEventType: String, Codable { case move, down, up, key }

public struct CursorEvent: Codable, Equatable {
    public var t: Double
    public var x: Double
    public var y: Double
    public var type: CursorEventType
    public init(t: Double, x: Double, y: Double, type: CursorEventType) {
        self.t = t; self.x = x; self.y = y; self.type = type
    }
}

public struct CursorTimeline: Codable, Equatable {
    public var events: [CursorEvent]
    public init(events: [CursorEvent]) { self.events = events }

    public func position(at t: Double) -> (x: Double, y: Double)? {
        let positional = events.filter { $0.type != .key }
        guard let first = positional.first, let last = positional.last else { return nil }
        if t <= first.t { return (first.x, first.y) }
        if t >= last.t { return (last.x, last.y) }
        guard let next = positional.firstIndex(where: { $0.t >= t }) else { return (last.x, last.y) }
        return Self.interpolate(between: positional[next - 1], and: positional[next], at: t)
    }

    public func clicks(in range: TimeRange) -> [CursorEvent] {
        events.filter { $0.type == .down && $0.t >= range.start && $0.t <= range.end }
    }

    static func interpolate(between a: CursorEvent, and b: CursorEvent,
                            at t: Double) -> (x: Double, y: Double) {
        guard b.t > a.t else { return (b.x, b.y) }
        let p = (t - a.t) / (b.t - a.t)
        return (a.x + (b.x - a.x) * p, a.y + (b.y - a.y) * p)
    }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): cursor timeline model with position interpolation"
```

---

### Task 9: Undo/redo — EditHistory

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/EditHistory.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/EditHistoryTests.swift`

**Interfaces:**
- Consumes: `EditState` (Task 2).
- Produces:
  - `struct EditHistory` — value-тип:
    - `init(initial: EditState)`
    - `var current: EditState { get }`
    - `mutating func push(_ state: EditState)` — новое состояние (сбрасывает redo-хвост; states, равные current, игнорируются; глубина ограничена 100 — старейшие вытесняются).
    - `mutating func undo() -> EditState?` / `mutating func redo() -> EditState?` — nil если нечего; возвращают новое current.
    - `var canUndo: Bool` / `var canRedo: Bool`

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class EditHistoryTests: XCTestCase {
    func makeState(_ padding: Double) -> EditState {
        var s = EditState.initial(duration: 10, now: "t")
        s.videoPadding = padding
        return s
    }

    func testUndoRedoFlow() {
        var h = EditHistory(initial: makeState(0))
        h.push(makeState(1))
        h.push(makeState(2))
        XCTAssertEqual(h.current.videoPadding, 2)
        XCTAssertEqual(h.undo()?.videoPadding, 1)
        XCTAssertEqual(h.undo()?.videoPadding, 0)
        XCTAssertNil(h.undo())
        XCTAssertEqual(h.redo()?.videoPadding, 1)
    }

    func testPushClearsRedoTail() {
        var h = EditHistory(initial: makeState(0))
        h.push(makeState(1))
        _ = h.undo()
        h.push(makeState(5))
        XCTAssertFalse(h.canRedo)
        XCTAssertEqual(h.current.videoPadding, 5)
    }

    func testDuplicatePushIgnored() {
        var h = EditHistory(initial: makeState(0))
        h.push(makeState(0))
        XCTAssertFalse(h.canUndo)
    }

    func testDepthLimit() {
        var h = EditHistory(initial: makeState(0))
        for i in 1...150 { h.push(makeState(Double(i))) }
        var undos = 0
        while h.undo() != nil { undos += 1 }
        XCTAssertEqual(undos, 100)
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

```swift
public struct EditHistory {
    private var past: [EditState] = []
    private var future: [EditState] = []
    public private(set) var current: EditState
    private let maxDepth = 100

    public init(initial: EditState) { current = initial }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public mutating func push(_ state: EditState) {
        guard state != current else { return }
        past.append(current)
        if past.count > maxDepth { past.removeFirst() }
        current = state
        future = []
    }

    public mutating func undo() -> EditState? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        current = previous
        return current
    }

    public mutating func redo() -> EditState? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        current = next
        return current
    }
}
```

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): edit history with undo/redo and depth limit"
```

---

### Task 10: Манифест проекта .qreataproj

**Files:**
- Create: `apps/macos/QreataKit/Sources/EditModel/ProjectManifest.swift`
- Test: `apps/macos/QreataKit/Tests/EditModelTests/ProjectManifestTests.swift`

**Interfaces:**
- Consumes: типы Task 2.
- Produces:
  - `struct ProjectManifest: Codable, Equatable` — описывает содержимое `.qreataproj` (файл `project.json` внутри пакета): `var version: Int; var createdAt: String; var screenFile: String; var cameraFile: String?; var micFile: String?; var cursorFile: String?; var durationSeconds: Double; var width: Int; var height: Int; var fps: Int`
  - `static func standard(duration: Double, width: Int, height: Int, fps: Int, hasCamera: Bool, hasMic: Bool, hasCursor: Bool, now: String) -> ProjectManifest` — канонические имена файлов: `screen.mp4`, `camera.mp4`, `mic.m4a`, `cursor.json`; nil для отключённых дорожек.
  - Это только модель: файловый IO (чтение/запись пакета) будет в модуле Recorder (Plan 2), здесь — schema-правда.

- [ ] **Step 1: Написать падающие тесты**

```swift
import XCTest
@testable import EditModel

final class ProjectManifestTests: XCTestCase {
    func testStandardManifest() {
        let m = ProjectManifest.standard(duration: 30, width: 1920, height: 1080, fps: 30,
                                         hasCamera: true, hasMic: false, hasCursor: true,
                                         now: "2026-08-09T10:00:00.000Z")
        XCTAssertEqual(m.screenFile, "screen.mp4")
        XCTAssertEqual(m.cameraFile, "camera.mp4")
        XCTAssertNil(m.micFile)
        XCTAssertEqual(m.cursorFile, "cursor.json")
        XCTAssertEqual(m.version, 1)
    }

    func testRoundTrip() throws {
        let m = ProjectManifest.standard(duration: 5, width: 1280, height: 720, fps: 30,
                                         hasCamera: false, hasMic: true, hasCursor: false,
                                         now: "t")
        let decoded = try JSONDecoder().decode(ProjectManifest.self,
                                               from: try JSONEncoder().encode(m))
        XCTAssertEqual(decoded, m)
        XCTAssertNil(decoded.cameraFile)
        XCTAssertEqual(decoded.micFile, "mic.m4a")
    }
}
```

- [ ] **Step 2: Убедиться что падают** — `swift test 2>&1 | tail -5`.

- [ ] **Step 3: Реализация**

```swift
public struct ProjectManifest: Codable, Equatable {
    public var version: Int
    public var createdAt: String
    public var screenFile: String
    public var cameraFile: String?
    public var micFile: String?
    public var cursorFile: String?
    public var durationSeconds: Double
    public var width: Int
    public var height: Int
    public var fps: Int

    public static func standard(duration: Double, width: Int, height: Int, fps: Int,
                                hasCamera: Bool, hasMic: Bool, hasCursor: Bool,
                                now: String) -> ProjectManifest {
        ProjectManifest(version: 1, createdAt: now,
                        screenFile: "screen.mp4",
                        cameraFile: hasCamera ? "camera.mp4" : nil,
                        micFile: hasMic ? "mic.m4a" : nil,
                        cursorFile: hasCursor ? "cursor.json" : nil,
                        durationSeconds: duration, width: width, height: height, fps: fps)
    }
}
```

(Явный public-инициализатор добавить, как в остальных типах.)

- [ ] **Step 4: Тесты зелёные** — `swift test 2>&1 | tail -5`.

- [ ] **Step 5: Commit**

```bash
git add -A apps/macos
git commit -m "feat(macos): .qreataproj project manifest model"
```

---

### Task 11: Проверка покрытия и CRAP-гейт

**Files:**
- Create: `apps/macos/QreataKit/scripts/check-coverage.sh`

**Interfaces:**
- Consumes: весь модуль EditModel.
- Produces: скрипт-гейт, используемый при приёмке каждого следующего плана.

- [ ] **Step 1: Скрипт покрытия**

```bash
#!/bin/bash
# Fails if EditModel line coverage < 95%
set -euo pipefail
cd "$(dirname "$0")/.."
swift test --enable-code-coverage > /dev/null 2>&1
BIN=$(swift build --show-bin-path)
PROF="$BIN/codecov/default.profdata"
XCTEST=$(find "$BIN" -name '*.xctest' | head -1)
COV=$(xcrun llvm-cov report "$XCTEST/Contents/MacOS/"* -instr-profile "$PROF" \
      -ignore-filename-regex 'Tests|.build' | awk '/^TOTAL/ {gsub("%","",$10); print $10}')
echo "EditModel line coverage: ${COV}%"
awk -v c="$COV" 'BEGIN { exit (c < 95) ? 1 : 0 }'
```

- [ ] **Step 2: Запустить и убедиться в проходе**

Run: `chmod +x apps/macos/QreataKit/scripts/check-coverage.sh && apps/macos/QreataKit/scripts/check-coverage.sh`
Expected: `EditModel line coverage: 9X%`, exit 0. Если < 95 — дописать тесты на непокрытые ветви (`xcrun llvm-cov show` покажет их) до прохода.

- [ ] **Step 3: Commit**

```bash
git add -A apps/macos
git commit -m "chore(macos): coverage gate script for EditModel"
```
