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
    @Published public var showPrivacyEditor = false
    @Published public var isCreatingPrivacy = false
    @Published public var selectedPrivacyRegionID: String?
    @Published public var privacyDraft: PrivacyRegion?

    public var previewPrivacyRegions: [PrivacyRegion] {
        (state.privacyRegions ?? []).map { $0.id == privacyDraft?.id ? privacyDraft! : $0 }
    }

    public func finishPrivacyDrag() {
        guard let draft = privacyDraft else { return }
        setPrivacyRegions((state.privacyRegions ?? []).map { $0.id == draft.id ? draft : $0 })
        privacyDraft = nil
    }

    public func addPrivacyRegion(rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let segment = Timeline.segment(atEdited: playheadEdited, in: state.segments)
        let region = PrivacyRegion(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height,
                                   start: segment?.start ?? 0, end: segment?.end)
        setPrivacyRegions((state.privacyRegions ?? []) + [region])
        selectedPrivacyRegionID = region.id
        isCreatingPrivacy = false
    }

    public func selectPrivacyRegion(_ id: String) {
        selectedPrivacyRegionID = id
        showPrivacyEditor = true
        isCreatingPrivacy = false
    }
    /// Set while the effects panel's "Добавить zoom" flow is armed: the next tap on
    /// the preview supplies the focus point for a new zoom region instead of doing
    /// nothing. `PreviewPlayerView` reads this to decide whether taps mean anything;
    /// `handleZoomCreationTap` is the single place that consumes it.
    @Published public var isCreatingZoom: Bool = false
    /// Human-readable (Russian) message set whenever a zoom operation is rejected —
    /// overlap or too-short. `TimelineView`'s toast reads this to explain the no-op
    /// instead of failing silently. `rejectionSeq` increments alongside it so a view can
    /// distinguish two consecutive identical rejections (SwiftUI's `onChange` doesn't
    /// fire when a `Published` value is reassigned to an equal value).
    @Published public var lastRejection: String?
    @Published public var rejectionSeq: Int = 0

    public let manifest: ProjectManifest
    /// The project's `.qreataproj` directory — exposed for `ExportViewModel`, which needs
    /// it to build an `ExportRequest` (source media files are resolved relative to it).
    public let projectURL: URL
    /// URL materialized from the complete microphone chunk timeline for URL-only editor
    /// consumers (waveform and transcription). Nil when no mic was recorded.
    @Published public var microphonePlaybackURL: URL?
    /// Loaded once at init from `cursor.json` (via `ProjectStore.loadCursorTimeline`) —
    /// cursor events don't change after a recording finishes, so there's nothing to
    /// re-load later, unlike `state`. Falls back to an empty timeline (no cursor drawn)
    /// when the file is missing or corrupt rather than failing the whole project load —
    /// every project SHOULD have one (recording always writes it), but a missing/corrupt
    /// `cursor.json` on some older or hand-edited project must not block opening the
    /// editor.
    public let cursorTimeline: CursorTimeline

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
        self.microphonePlaybackURL = self.manifest.micFile.map { projectURL.appendingPathComponent($0) }
        let loaded = try store.loadEditState(from: projectURL)
        self.state = loaded
        self.history = EditHistory(initial: loaded)
        self.cursorTimeline = (try? store.loadCursorTimeline(from: projectURL)) ?? CursorTimeline(events: [])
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

    /// The toolbar and Delete key share the same operation. A selected video block
    /// is a timeline cut; holding its picture is the separate Stop Frame action.
    @discardableResult
    public func deleteTimelineSelection(track: EditorTrackSelection, segmentID: String?,
                                        editedRange: TimeRange?) -> Bool {
        let range: TimeRange
        if let editedRange {
            guard editedRange.end > editedRange.start,
                  let selection = ReplaceTakeSelectionResolver.resolve(editedRange: editedRange,
                      segments: state.segments, minimumDuration: 0) else { return false }
            range = selection.sourceRange
        } else {
            guard let segment = state.segments.first(where: { $0.id == segmentID }) else { return false }
            range = TimeRange(start: segment.start, end: segment.end)
            if track != .microphone {
                guard let remaining = SegmentOperations.delete(state.segments, id: segment.id) else { return false }
                commit(segments: remaining)
                return true
            }
        }
        if track == .microphone {
            addTrackMediaEdit(TrackMediaEdit(role: .microphone, range: range))
            return true
        }
        return removeSourceRanges([range])
    }

    public func trimSegment(id: String, newStart: Double, newEnd: Double) {
        guard let segments = SegmentOperations.trim(state.segments, id: id,
                                                      newStart: newStart, newEnd: newEnd)
        else { return }
        commit(segments: segments)
    }

    public func setSegmentSpeed(id: String, speed: Double) {
        guard let index = state.segments.firstIndex(where: { $0.id == id }) else { return }
        var segments = state.segments
        segments[index].speed = EditSegment.clampedSpeed(speed)
        commit(segments: segments)
    }

    public func setSegmentMuted(id: String, muted: Bool) {
        guard let index = state.segments.firstIndex(where: { $0.id == id }) else { return }
        var segments = state.segments
        segments[index].muted = muted
        commit(segments: segments)
    }

    /// Applies a set of source-time cuts as one history entry, so automatic cleanup can
    /// always be reverted with a single Undo. Returns `false` when the ranges are invalid,
    /// do not intersect the current edit, or would remove the whole recording.
    @discardableResult
    public func removeSourceRanges(_ ranges: [TimeRange]) -> Bool {
        guard let segments = SegmentOperations.removing(ranges, from: state.segments,
                                                        newId: idGenerator) else { return false }
        commit(segments: segments)
        return true
    }

    // MARK: - Zoom regions

    public func addZoomRegion(atSource t: Double, x: Double, y: Double) {
        let endTime = min(t + Self.defaultZoomRegionLength, manifest.durationSeconds)
        guard let regions = ZoomOperations.add(state.zoomRegions, startTime: t, endTime: endTime,
                                                x: x, y: y, id: idGenerator())
        else {
            reject(startTime: t, endTime: endTime)
            return
        }
        commit(zoomRegions: regions)
    }

    /// Drag-to-create entry point: adds a region spanning `sourceStart..sourceEnd` with a
    /// centered focus point (50, 50) — the effects panel's per-region focus drag then
    /// repositions it like any other region. Returns whether the region was actually
    /// added, so `TimelineView` can decide whether to keep it selected.
    @discardableResult
    public func createZoomRegion(sourceStart: Double, sourceEnd: Double) -> Bool {
        guard let regions = ZoomOperations.add(state.zoomRegions, startTime: sourceStart, endTime: sourceEnd,
                                                x: 50, y: 50, id: idGenerator())
        else {
            reject(startTime: sourceStart, endTime: sourceEnd)
            return false
        }
        commit(zoomRegions: regions)
        return true
    }

    public func updateZoomRegion(id: String, mutate: (inout ZoomRegion) -> Void) {
        guard let regions = ZoomOperations.update(state.zoomRegions, id: id, mutate: mutate) else {
            if let original = state.zoomRegions.first(where: { $0.id == id }) {
                var attempted = original
                mutate(&attempted)
                reject(startTime: attempted.startTime, endTime: attempted.endTime)
            }
            return
        }
        commit(zoomRegions: regions)
    }

    public func removeZoomRegion(id: String) {
        commit(zoomRegions: ZoomOperations.remove(state.zoomRegions, id: id))
    }

    /// Adds non-overlapping zoom regions for recorded mouse clicks as one undoable edit.
    /// Existing manual and automatic regions are preserved, making repeated runs cheap
    /// and idempotent. Returns the number of regions that were added.
    @discardableResult
    public func addZoomsForRecordedClicks() -> Int {
        let regions = AutoZoomPlanner.plan(
            timeline: cursorTimeline,
            in: TimeRange(start: 0, end: manifest.durationSeconds),
            sourceDuration: manifest.durationSeconds,
            existingRegions: state.zoomRegions
        )
        let addedCount = regions.count - state.zoomRegions.count
        guard addedCount > 0 else { return 0 }
        commit(zoomRegions: regions)
        return addedCount
    }

    /// Enables/disables click-driven automatic zoom as one undoable edit. Enabling plans
    /// all currently placeable click zooms; disabling removes only regions created by the
    /// planner and preserves every manual zoom.
    @discardableResult
    public func setAutoZoomOnClicks(_ enabled: Bool) -> Int {
        // With a movement-only legacy timeline there is nothing to automate. Keep an
        // untouched project untouched; if a stale enabled flag/auto regions exist,
        // falling through below deliberately normalizes them to the disabled state.
        if enabled,
           !cursorTimeline.hasRecordedClicks,
           !effectiveCursorLayer.autoZoomOnClicks,
           !state.zoomRegions.contains(where: { AutoZoomPlanner.isAutomaticallyGenerated($0) }) {
            return 0
        }

        var next = state
        var cursor = effectiveCursorLayer
        // A legacy cursor timeline may contain only sampled `.move` events. Do not
        // persist an enabled-but-impossible setting in that case: it would promise a
        // zoom in the editor/export while there is no source click to plan from.
        let canEnable = cursorTimeline.hasRecordedClicks
        cursor.autoZoomOnClicks = enabled && canEnable
        next.cursorLayer = CursorLayerLogic.clamp(cursor)

        if cursor.autoZoomOnClicks {
            next.zoomRegions = AutoZoomPlanner.plan(
                timeline: cursorTimeline,
                in: TimeRange(start: 0, end: manifest.durationSeconds),
                sourceDuration: manifest.durationSeconds,
                existingRegions: state.zoomRegions
            )
        } else {
            next.zoomRegions.removeAll { AutoZoomPlanner.isAutomaticallyGenerated($0) }
        }

        let changedCount = abs(next.zoomRegions.count - state.zoomRegions.count)
        commit(next)
        return changedCount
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

    public func addTrackMediaEdit(_ edit: TrackMediaEdit) {
        guard edit.range.start.isFinite, edit.range.end.isFinite,
              edit.range.end > edit.range.start else { return }
        var next = state
        next.trackMediaEdits = (next.trackMediaEdits ?? []) + [edit]
        commit(next)
    }

    public func setPrivacyRegions(_ regions: [PrivacyRegion]) {
        var next = state
        next.privacyRegions = regions.isEmpty ? nil : regions
        commit(next)
    }

    public func freezeScreen(range: TimeRange) {
        var next = state
        next.screenFreezeRanges = (next.screenFreezeRanges ?? []) + [range]
        commit(next)
    }

    public func toggleScreenFreeze(segmentID: String) {
        guard let segment = state.segments.first(where: { $0.id == segmentID }) else { return }
        var next = state
        let range = TimeRange(start: segment.start, end: segment.end)
        var ranges = state.screenFreezeRanges ?? []
        if ranges.contains(where: { $0.start <= range.start && $0.end >= range.end }) {
            ranges = ranges.flatMap { existing -> [TimeRange] in
                guard existing.start < range.end && existing.end > range.start else { return [existing] }
                var remaining: [TimeRange] = []
                if existing.start < range.start { remaining.append(TimeRange(start: existing.start, end: range.start)) }
                if existing.end > range.end { remaining.append(TimeRange(start: range.end, end: existing.end)) }
                return remaining
            }
        } else {
            ranges.append(range)
        }
        next.screenFreezeRanges = ranges
        commit(next)
    }

    public func setCameraLayer(_ layer: CameraLayer?) {
        var next = state
        next.cameraLayer = layer
        commit(next)
    }

    /// Sets the camera bubble's virtual-background effect (`nil` = none), leaving the
    /// rest of the camera layer untouched. No-ops when there is no camera layer yet.
    public func setCameraBackground(_ effect: CameraBackgroundEffect?) {
        guard var layer = state.cameraLayer else { return }
        layer.background = effect
        setCameraLayer(layer)
    }

    // MARK: - Cursor overlay

    public func setCursorLayer(_ layer: CursorLayer?) {
        var next = state
        next.cursorLayer = layer.map(CursorLayerLogic.clamp)
        commit(next)
    }

    /// `state.cursorLayer` reads `nil` for both old projects and new ones nobody has
    /// opened the "Курсор" card of yet — this is what makes `nil` show the cursor BY
    /// DEFAULT instead of hiding it (see `CursorLayerLogic.effective`'s doc comment).
    /// `CursorSection` reads this (never `state.cursorLayer` directly) so its toggle/
    /// slider always reflect a concrete value.
    public var effectiveCursorLayer: CursorLayer {
        CursorLayerLogic.effective(state.cursorLayer)
    }

    // MARK: - Audio mix

    public var effectiveAudioMix: AudioMixState {
        AudioMixState.effective(state.audioMix)
    }

    public func setAudioMix(_ mix: AudioMixState) {
        var next = state
        next.audioMix = AudioMixState.effective(mix)
        commit(next)
    }

    public var captionsEnabled: Bool { state.captionsEnabled ?? false }

    public func setCaptionsEnabled(_ enabled: Bool) {
        var next = state
        next.captionsEnabled = enabled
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

    /// Records a zoom-operation rejection for the UI toast. Duration is checked first —
    /// an interval below `Timeline.minSegmentLength` is reported as "too short" even if it
    /// would also have overlapped; anything else that reached `ZoomOperations` and still
    /// failed is necessarily an overlap. `rejectionSeq` always increments (even for a
    /// repeated identical message) so a view driving a toast off it re-fires reliably.
    private func reject(startTime: Double, endTime: Double) {
        lastRejection = (endTime - startTime) < Timeline.minSegmentLength
            ? QreataL10n.tr("effects.zoomTooShort")
            : QreataL10n.tr("effects.zoomOverlap")
        rejectionSeq += 1
    }

    private func commit(_ next: EditState) {
        guard next != state else { return }
        state = next
        history.push(state)
        isDirty = true
    }
}
