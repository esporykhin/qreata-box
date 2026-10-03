import CoreGraphics
import EditModel
import Foundation
import MediaEffects
import QuartzCore
import Recorder

/// What the recording pill's tools menu offers on top of element blur.
enum RecordingTool: String, CaseIterable, Identifiable, Sendable {
    case pen, marker, arrow, rectangle, laser, blurArea

    var id: String { rawValue }
    static let drawing: [RecordingTool] = [.pen, .marker, .arrow, .rectangle, .laser]

    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .marker: "highlighter"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .laser: "cursorarrow.rays"
        case .blurArea: "eye.slash"
        }
    }
    var titleKey: String { "tools.\(rawValue)" }
    /// Layout-independent shortcut while the drawing overlay has focus.
    var keyCode: UInt16 {
        switch self {
        case .pen: 35
        case .marker: 4
        case .arrow: 0
        case .rectangle: 15
        case .laser: 37
        case .blurArea: 11
        }
    }
    var shortcut: String {
        switch self {
        case .pen: "P"
        case .marker: "H"
        case .arrow: "A"
        case .rectangle: "R"
        case .laser: "L"
        case .blurArea: "B"
        }
    }
    /// Stroke width in screen points.
    var lineWidth: CGFloat {
        switch self {
        case .pen, .rectangle: 4
        case .marker: 18
        case .arrow, .laser: 5
        case .blurArea: 0
        }
    }
    var opacity: Double { self == .marker ? 0.4 : 1 }
    var shape: ScreenAnnotation.Shape {
        switch self {
        case .arrow: .arrow
        case .rectangle, .blurArea: .rectangle
        case .pen, .marker, .laser: .freehand
        }
    }
}

struct RecordingToolColor: Equatable, Identifiable, Sendable {
    let hex: String
    let red: Double
    let green: Double
    let blue: Double
    var id: String { hex }

    init(hex: String) {
        self.hex = hex
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        red = Double((value >> 16) & 0xFF) / 255
        green = Double((value >> 8) & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    static let palette = ["#F43F5E", "#FACC15", "#22C55E", "#3B82F6", "#FFFFFF", "#191919"].map(RecordingToolColor.init)
}

/// Marks and fixed blur areas made during a recording, in top-left desktop coordinates.
/// Mutated on the main thread by the overlay, read on the capture queue by the recorder.
final class RecordingToolsStore: ScreenAnnotationProviding, @unchecked Sendable {
    struct Stroke: Equatable {
        var tool: RecordingTool
        var color: RecordingToolColor
        var points: [CGPoint]
        /// Laser strokes only: set when the mouse is released.
        var expiresAt: Double?
    }
    enum Item: Equatable {
        case stroke(Stroke)
        case blur(CGRect)
    }

    static let laserHold = 0.9
    static let laserFade = 0.6
    /// Smaller drags are treated as an accidental click, not a shape.
    static let minimumShapeSize: CGFloat = 6
    static let blurStrength = 28.0

    private let lock = NSLock()
    private var items: [Item] = []
    private var active: Stroke?
    private var revision = 0
    private let now: @Sendable () -> Double

    init(now: @escaping @Sendable () -> Double = { CACurrentMediaTime() }) { self.now = now }

    // MARK: Editing

    func begin(_ tool: RecordingTool, color: RecordingToolColor, at point: CGPoint) {
        mutate { active = Stroke(tool: tool, color: color, points: [point]) }
    }

    func extend(to point: CGPoint) {
        mutate {
            guard var stroke = active, let last = stroke.points.last else { return }
            if stroke.tool.shape == .freehand {
                guard abs(point.x - last.x) + abs(point.y - last.y) >= 1.5 else { return }
                stroke.points.append(point)
            } else {
                stroke.points = [stroke.points[0], point]
            }
            active = stroke
        }
    }

    func finish() {
        mutate {
            guard var stroke = active else { return }
            active = nil
            switch stroke.tool {
            case .blurArea:
                let rect = Self.rect(stroke.points)
                if rect.width >= Self.minimumShapeSize, rect.height >= Self.minimumShapeSize { items.append(.blur(rect)) }
            case .arrow, .rectangle:
                let rect = Self.rect(stroke.points)
                if max(rect.width, rect.height) >= Self.minimumShapeSize { items.append(.stroke(stroke)) }
            case .laser:
                stroke.expiresAt = now() + Self.laserHold + Self.laserFade
                items.append(.stroke(stroke))
            case .pen, .marker:
                items.append(.stroke(stroke))
            }
        }
    }

    /// Removes the newest permanent item; a fading laser stroke is not something to undo.
    func undo() {
        mutate {
            active = nil
            if let index = items.lastIndex(where: { !Self.isLaser($0) }) { items.remove(at: index) }
        }
    }

    func clear() { mutate { items = []; active = nil } }

    /// Drops the stroke in progress without keeping it (a click that was not a drag).
    func cancelActive() { mutate { active = nil } }

    /// Removes the topmost blur area under `point`. Returns whether one was there.
    @discardableResult
    func removeBlurArea(at point: CGPoint) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let index = items.lastIndex(where: { if case .blur(let rect) = $0 { return rect.contains(point) } else { return false } })
        else { return false }
        items.remove(at: index); revision += 1
        return true
    }

    /// Drops expired laser strokes. Returns true while a laser stroke is still on screen, so
    /// the caller keeps its animation timer alive; each such call moves the revision because
    /// the stroke's opacity changed.
    @discardableResult
    func tickLasers() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let time = now()
        let before = items.count
        items.removeAll { item in
            if case .stroke(let stroke) = item, let expiresAt = stroke.expiresAt { return expiresAt <= time }
            return false
        }
        let alive = items.contains(where: Self.isLaser)
        if alive || items.count != before { revision += 1 }
        return alive
    }

    // MARK: Reading

    var permanentCount: Int {
        lock.lock(); defer { lock.unlock() }
        return items.filter { !Self.isLaser($0) }.count
    }
    var blurAreaCount: Int { blurAreas.count }
    var blurAreas: [CGRect] {
        lock.lock(); defer { lock.unlock() }
        return items.compactMap { if case .blur(let rect) = $0 { return rect } else { return nil } }
    }
    /// The blur rectangle being dragged, shown on screen but not yet applied to the recording.
    var pendingBlurArea: CGRect? {
        lock.lock(); defer { lock.unlock() }
        guard let active, active.tool == .blurArea else { return nil }
        return Self.rect(active.points)
    }
    /// Desktop bounds of the stroke in progress, for partial redraws.
    var activeBounds: CGRect? {
        lock.lock(); defer { lock.unlock() }
        return active.map { Self.rect($0.points) }
    }
    var isEmpty: Bool {
        lock.lock(); defer { lock.unlock() }
        return items.isEmpty && active == nil
    }

    /// Marks normalized to `frame` (top-left desktop coordinates): the capture rectangle for
    /// the recorder, a screen's frame for the on-screen overlay.
    func annotations(in frame: CGRect) -> [ScreenAnnotation] {
        lock.lock(); defer { lock.unlock() }
        guard frame.width > 0, frame.height > 0 else { return [] }
        let time = now()
        var strokes: [Stroke] = items.compactMap { if case .stroke(let stroke) = $0 { return stroke } else { return nil } }
        if let active, active.tool != .blurArea { strokes.append(active) }
        return strokes.map { stroke in
            var opacity = stroke.tool.opacity
            if let expiresAt = stroke.expiresAt { opacity *= min(1, max(0, (expiresAt - time) / Self.laserFade)) }
            return ScreenAnnotation(shape: stroke.tool.shape,
                                    points: stroke.points.map { CGPoint(x: ($0.x - frame.minX) / frame.width,
                                                                        y: ($0.y - frame.minY) / frame.height) },
                                    red: stroke.color.red, green: stroke.color.green, blue: stroke.color.blue,
                                    opacity: opacity, lineWidth: stroke.tool.lineWidth / frame.height,
                                    glow: stroke.tool == .laser)
        }
    }

    // MARK: ScreenAnnotationProviding

    var annotationRevision: Int {
        lock.lock(); defer { lock.unlock() }
        return revision
    }

    func annotationSnapshot(in captureFrame: CGRect) -> ScreenAnnotationSnapshot {
        let revision = annotationRevision
        let regions = blurAreas.enumerated().compactMap { index, rect -> PrivacyRegion? in
            let clipped = rect.intersection(captureFrame)
            guard captureFrame.width > 0, captureFrame.height > 0, !clipped.isNull, !clipped.isEmpty else { return nil }
            return PrivacyRegion(id: "tools-blur-\(index)",
                                 x: (clipped.minX - captureFrame.minX) / captureFrame.width,
                                 y: (clipped.minY - captureFrame.minY) / captureFrame.height,
                                 width: clipped.width / captureFrame.width, height: clipped.height / captureFrame.height,
                                 strength: Self.blurStrength)
        }
        return ScreenAnnotationSnapshot(revision: revision, annotations: annotations(in: captureFrame), blurRegions: regions)
    }

    private func mutate(_ body: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(); revision += 1
    }
    private static func isLaser(_ item: Item) -> Bool {
        if case .stroke(let stroke) = item { return stroke.tool == .laser }
        return false
    }
    private static func rect(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { rect, point in
            rect.union(CGRect(origin: point, size: .zero))
        }
    }
}
