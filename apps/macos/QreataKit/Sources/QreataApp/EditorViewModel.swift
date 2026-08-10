import Foundation
import EditModel
import Recorder

/// Drives the editor screen: owns the current `EditState` for one project, applies
/// pure `EditModel` operations to it, and tracks undo/redo history plus an
/// autosave-dirty flag. Every mutating operation follows the same shape — apply a
/// pure `EditModel` op, and only if it actually changed the state, push it onto
/// history and mark the project dirty. Operations that reject the edit (return
/// `nil`, or produce an identical state) are no-ops: no history entry, no dirty flag.
@MainActor
public final class EditorViewModel: ObservableObject {
    @Published public private(set) var state: EditState
    @Published public private(set) var isDirty: Bool = false
    @Published public var playheadEdited: Double = 0
    @Published public var selectedZoomRegionID: String?
    /// Set while the effects panel's "Добавить zoom" flow is armed: the next tap on
    /// the preview supplies the focus point for a new zoom region instead of doing
    /// nothing. `PreviewPlayerView` reads this to decide whether taps mean anything;
    /// `handleZoomCreationTap` is the single place that consumes it.
    @Published public var isCreatingZoom: Bool = false

    public let manifest: ProjectManifest
    /// The project's `.qreataproj` directory — exposed for `ExportViewModel`, which needs
    /// it to build an `ExportRequest` (source media files are resolved relative to it).
    public let projectURL: URL

    private var history: EditHistory
    private let store: ProjectStore
    private let idGenerator: () -> String
    private let now: () -> String

    /// Duration (in seconds) added to a new zoom region's start when it is dropped
    /// on the timeline via `addZoomRegion`.
    private static let defaultZoomRegionLength: Double = 2

    public init(projectURL: URL, store: ProjectStore = ProjectStore(),
                idGenerator: @escaping () -> String = { UUID().uuidString },
                now: @escaping () -> String = { ISO8601DateFormatter().string(from: Date()) }) throws {
        self.projectURL = projectURL
        self.store = store
        self.idGenerator = idGenerator
        self.now = now
        self.manifest = try store.loadManifest(from: projectURL)
        let loaded = try store.loadEditState(from: projectURL)
        self.state = loaded
        self.history = EditHistory(initial: loaded)
    }

    // MARK: - Playhead

    public var playheadSource: Double {
        Timeline.sourceTime(forEdited: playheadEdited, in: state.segments)
    }

    public var editedDuration: Double {
        Timeline.editedDuration(state.segments)
    }

    // MARK: - Segment operations

    public func splitAtPlayhead() {
        guard let segments = SegmentOperations.split(state.segments, atEdited: playheadEdited,
                                                       newId: idGenerator) else { return }
        commit(segments: segments)
    }

    public func deleteSegment(id: String) {
        guard let segments = SegmentOperations.delete(state.segments, id: id) else { return }
        commit(segments: segments)
    }

    public func trimSegment(id: String, newStart: Double, newEnd: Double) {
        guard let segments = SegmentOperations.trim(state.segments, id: id,
                                                      newStart: newStart, newEnd: newEnd)
        else { return }
        commit(segments: segments)
    }

    // MARK: - Zoom regions

    public func addZoomRegion(atSource t: Double, x: Double, y: Double) {
        let endTime = min(t + Self.defaultZoomRegionLength, manifest.durationSeconds)
        guard let regions = ZoomOperations.add(state.zoomRegions, startTime: t, endTime: endTime,
                                                x: x, y: y, id: idGenerator())
        else { return }
        commit(zoomRegions: regions)
    }

    public func updateZoomRegion(id: String, mutate: (inout ZoomRegion) -> Void) {
        guard let regions = ZoomOperations.update(state.zoomRegions, id: id, mutate: mutate)
        else { return }
        commit(zoomRegions: regions)
    }

    public func removeZoomRegion(id: String) {
        commit(zoomRegions: ZoomOperations.remove(state.zoomRegions, id: id))
    }

    /// Consumes an in-flight zoom-creation tap: no-op unless `isCreatingZoom` is set.
    /// Otherwise adds a region at the current playhead with the tapped focus point and
    /// disarms creation mode, whether or not the add actually took (e.g. it overlapped).
    public func handleZoomCreationTap(x: Double, y: Double) {
        guard isCreatingZoom else { return }
        addZoomRegion(atSource: playheadSource, x: x, y: y)
        isCreatingZoom = false
    }

    // MARK: - Background / layout / camera

    public func setBackground(_ background: BackgroundState) {
        var next = state
        next.background = background
        commit(next)
    }

    public func setPadding(_ padding: Double) {
        var next = state
        next.videoPadding = padding
        commit(next)
    }

    public func setRadius(_ radius: Double) {
        var next = state
        next.videoBorderRadius = radius
        commit(next)
    }

    public func setCameraLayer(_ layer: CameraLayer?) {
        var next = state
        next.cameraLayer = layer
        commit(next)
    }

    // MARK: - Undo / redo

    public var canUndo: Bool { history.canUndo }
    public var canRedo: Bool { history.canRedo }

    public func undo() {
        guard let previous = history.undo() else { return }
        state = previous
        isDirty = true
    }

    public func redo() {
        guard let next = history.redo() else { return }
        state = next
        isDirty = true
    }

    // MARK: - Preview helpers

    public func zoomTransform(atSource t: Double) -> ZoomTransform {
        ZoomInterpolation.transform(at: t, regions: state.zoomRegions)
    }

    public func cameraVisible(atSource t: Double) -> Bool {
        CameraLayerLogic.isVisible(state.cameraLayer, atSource: t)
    }

    // MARK: - Autosave

    public func saveIfNeeded() throws {
        guard isDirty else { return }
        var toSave = state
        toSave.updatedAt = now()
        try store.saveEditState(toSave, to: projectURL)
        state = toSave
        isDirty = false
    }

    // MARK: - Commit helpers

    private func commit(segments: [EditSegment]) {
        var next = state
        next.segments = segments
        commit(next)
    }

    private func commit(zoomRegions: [ZoomRegion]) {
        var next = state
        next.zoomRegions = zoomRegions
        commit(next)
    }

    private func commit(_ next: EditState) {
        guard next != state else { return }
        state = next
        history.push(state)
        isDirty = true
    }
}
