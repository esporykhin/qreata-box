import XCTest
import EditModel
import Recorder
@testable import QreataApp

@MainActor
final class EditorViewModelTests: XCTestCase {
    var dir: URL!
    let store = ProjectStore()

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("qreata-editor-test-\(UUID().uuidString)/Rec.qreataproj")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
    }

    func makeManifest(duration: Double = 10) -> ProjectManifest {
        ProjectManifest.standard(duration: duration, width: 1920, height: 1080, fps: 30,
                                 hasCamera: true, hasMic: true, hasCursor: true,
                                 now: "2026-08-09T10:00:00.000Z")
    }

    func makeVM(duration: Double = 10, ids: [String] = ["s2", "s3", "s4"],
                nowValue: String = "2026-08-10T12:00:00.000Z") throws -> EditorViewModel {
        try store.create(at: dir, manifest: makeManifest(duration: duration))
        var idIter = ids.makeIterator()
        return try EditorViewModel(projectURL: dir, store: store,
                                    idGenerator: { idIter.next() ?? "fallback" },
                                    now: { nowValue })
    }

    func testPrivacyDragIsOneUndoStepAndDraftDoesNotPersist() throws {
        let vm = try makeVM()
        let region = PrivacyRegion(x: 0.2, y: 0.3, width: 0.4, height: 0.2, start: 2, end: 8)
        vm.setPrivacyRegions([region])
        var moved = region
        for index in 1...20 {
            moved.x = 0.2 + Double(index) / 100
            vm.privacyDraft = moved
        }
        XCTAssertEqual(vm.state.privacyRegions, [region])
        XCTAssertEqual(vm.previewPrivacyRegions, [moved])
        vm.finishPrivacyDrag()
        XCTAssertNil(vm.privacyDraft)
        XCTAssertEqual(vm.state.privacyRegions, [moved])
        vm.undo(); XCTAssertEqual(vm.state.privacyRegions, [region])
        vm.redo(); XCTAssertEqual(vm.state.privacyRegions, [moved])
    }

    func testPrivacyRegionsPersistUndoAndSurviveCuts() throws {
        let vm = try makeVM()
        let region = PrivacyRegion(x: 0.2, y: 0.3, width: 0.4, height: 0.2, start: 2, end: 8)
        vm.setPrivacyRegions([region])
        try vm.saveIfNeeded()
        XCTAssertEqual(try store.loadEditState(from: dir).privacyRegions, [region])
        vm.undo(); XCTAssertNil(vm.state.privacyRegions)
        vm.redo(); XCTAssertEqual(vm.state.privacyRegions, [region])
        vm.playheadEdited = 4; vm.splitAtPlayhead()
        XCTAssertEqual(vm.state.privacyRegions, [region])
        XCTAssertEqual(vm.editedDuration, 10)
    }

    func testFreezePreservesAudioTimingPersistsAndSupportsUndo() throws {
        let vm = try makeVM()
        vm.playheadEdited = 4
        vm.splitAtPlayhead()
        let original = vm.state.segments
        vm.toggleScreenFreeze(segmentID: "s2")
        XCTAssertEqual(vm.state.segments, original)
        XCTAssertEqual(vm.editedDuration, 10)
        XCTAssertEqual(vm.state.screenFreezeRanges, [TimeRange(start: 4, end: 10)])
        try vm.saveIfNeeded()
        XCTAssertEqual(try store.loadEditState(from: dir).screenFreezeRanges, vm.state.screenFreezeRanges)
        vm.undo()
        XCTAssertNil(vm.state.screenFreezeRanges)
        vm.redo()
        vm.toggleScreenFreeze(segmentID: "s2")
        XCTAssertEqual(vm.state.screenFreezeRanges, [])
        XCTAssertEqual(vm.state.segments, original)
    }

    func testVoiceEditOnlyAffectsSelectedRangeAndSupportsSaveUndoRedo() throws {
        let vm = try makeVM()
        let original = vm.state.segments
        let edit = TrackMediaEdit(role: .microphone, range: TimeRange(start: 2, end: 4),
            sourceStart: 0, relativeFile: "voiceovers/new.m4a")
        vm.addTrackMediaEdit(edit)
        XCTAssertEqual(vm.state.segments, original)
        XCTAssertEqual(vm.state.trackMediaEdits, [edit])
        try vm.saveIfNeeded()
        XCTAssertEqual(try store.loadEditState(from: dir).trackMediaEdits, [edit])
        vm.undo(); XCTAssertNil(vm.state.trackMediaEdits)
        vm.redo(); XCTAssertEqual(vm.state.trackMediaEdits, [edit])
    }

    func testDeleteTinyVideoSegmentRemovesOnlyThatBlockAndUndoRestoresIt() throws {
        try store.create(at: dir, manifest: makeManifest())
        var initial = try store.loadEditState(from: dir)
        initial.segments = [EditSegment(id: "first", start: 0, end: 2),
            EditSegment(id: "tiny", start: 2, end: 2 + 1.0 / 30),
            EditSegment(id: "otherTiny", start: 3, end: 3.1),
            EditSegment(id: "last", start: 4, end: 10)]
        try store.saveEditState(initial, to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store)
        let duration = vm.editedDuration
        XCTAssertTrue(vm.deleteTimelineSelection(track: .screen, segmentID: "tiny", editedRange: nil))
        XCTAssertEqual(vm.state.segments, initial.segments.filter { $0.id != "tiny" })
        XCTAssertEqual(vm.editedDuration, duration - 1.0 / 30, accuracy: 0.000001)
        XCTAssertNil(vm.state.screenFreezeRanges)
        try vm.saveIfNeeded()
        XCTAssertEqual(try store.loadEditState(from: dir).segments, vm.state.segments)
        vm.undo(); XCTAssertEqual(vm.state.segments, initial.segments)
        vm.redo(); XCTAssertFalse(vm.state.segments.contains { $0.id == "tiny" })
    }

    func testDeleteAudioKeepsVideoAndLastVideoSegmentCannotBeRemoved() throws {
        let vm = try makeVM()
        let original = vm.state.segments
        XCTAssertTrue(vm.deleteTimelineSelection(track: .microphone, segmentID: "s1", editedRange: nil))
        XCTAssertEqual(vm.state.segments, original)
        XCTAssertEqual(vm.state.trackMediaEdits?.first?.range, TimeRange(start: 0, end: 10))
        XCTAssertFalse(vm.deleteTimelineSelection(track: .screen, segmentID: "s1", editedRange: nil))
        XCTAssertEqual(vm.state.segments, original)
    }

    func testDeletingShortRangePreservesUnrelatedTinySegment() throws {
        try store.create(at: dir, manifest: makeManifest())
        var initial = try store.loadEditState(from: dir)
        initial.segments = [EditSegment(id: "tiny", start: 0, end: 0.1),
                            EditSegment(id: "main", start: 1, end: 10)]
        try store.saveEditState(initial, to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store)
        XCTAssertTrue(vm.deleteTimelineSelection(track: .all, segmentID: nil,
            editedRange: TimeRange(start: 2, end: 2.1)))
        XCTAssertEqual(vm.state.segments.first, initial.segments.first)
        XCTAssertEqual(vm.editedDuration, 9, accuracy: 0.000001)
    }

    // MARK: - Load

    func testInitLoadsManifestAndState() throws {
        let vm = try makeVM()
        XCTAssertEqual(vm.manifest.durationSeconds, 10)
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertEqual(vm.editedDuration, 10)
        XCTAssertFalse(vm.isDirty)
        XCTAssertFalse(vm.canUndo)
        XCTAssertFalse(vm.canRedo)
    }

    func testInitThrowsWhenProjectMissing() throws {
        XCTAssertThrowsError(try EditorViewModel(projectURL: dir, store: store))
    }

    // MARK: - Split

    func testSplitAtPlayheadMutatesStateAndDirty() throws {
        let vm = try makeVM()
        vm.playheadEdited = 4
        vm.splitAtPlayhead()
        XCTAssertEqual(vm.state.segments.count, 2)
        XCTAssertEqual(vm.state.segments[0].end, 4)
        XCTAssertEqual(vm.state.segments[1].id, "s2")
        XCTAssertTrue(vm.isDirty)
        XCTAssertTrue(vm.canUndo)
    }

    func testInvalidSplitIsNoOp() throws {
        let vm = try makeVM()
        vm.playheadEdited = 0 // split at the very start: not strictly inside the segment
        vm.splitAtPlayhead()
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertFalse(vm.isDirty)
        XCTAssertFalse(vm.canUndo)
    }

    // MARK: - Delete

    func testDeleteSegmentMutatesStateAndDirty() throws {
        let vm = try makeVM()
        vm.playheadEdited = 4
        vm.splitAtPlayhead()
        let firstId = vm.state.segments[0].id
        vm.deleteSegment(id: firstId)
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertTrue(vm.isDirty)
    }

    func testInvalidDeleteIsNoOp() throws {
        let vm = try makeVM()
        vm.deleteSegment(id: "does-not-exist")
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertFalse(vm.isDirty)
        XCTAssertFalse(vm.canUndo)
    }

    func testRemoveSourceRangesCommitsAllCutsAsOneUndoStep() throws {
        let vm = try makeVM(duration: 10)

        XCTAssertTrue(vm.removeSourceRanges([
            TimeRange(start: 1, end: 2),
            TimeRange(start: 4, end: 5)
        ]))
        XCTAssertEqual(vm.state.segments.map { [$0.start, $0.end] }, [[0, 1], [2, 4], [5, 10]])
        XCTAssertTrue(vm.isDirty)

        vm.undo()
        XCTAssertEqual(vm.state.segments, [EditSegment(id: "s1", start: 0, end: 10)])
        XCTAssertFalse(vm.canUndo)
    }

    func testRemoveSourceRangesRejectsWholeRecording() throws {
        let vm = try makeVM(duration: 10)

        XCTAssertFalse(vm.removeSourceRanges([TimeRange(start: 0, end: 10)]))
        XCTAssertFalse(vm.isDirty)
        XCTAssertFalse(vm.canUndo)
    }

    // MARK: - Trim

    func testTrimSegmentMutatesState() throws {
        let vm = try makeVM()
        let id = vm.state.segments[0].id
        vm.trimSegment(id: id, newStart: 1, newEnd: 9)
        XCTAssertEqual(vm.state.segments[0].start, 1)
        XCTAssertEqual(vm.state.segments[0].end, 9)
        XCTAssertTrue(vm.isDirty)
    }

    func testInvalidTrimIsNoOp() throws {
        let vm = try makeVM()
        let id = vm.state.segments[0].id
        vm.trimSegment(id: id, newStart: -1, newEnd: 9)
        XCTAssertEqual(vm.state.segments[0].start, 0)
        XCTAssertFalse(vm.isDirty)
    }

    // MARK: - Undo/Redo

    func testUndoRedoRoundTrip() throws {
        let vm = try makeVM()
        vm.playheadEdited = 4
        vm.splitAtPlayhead()
        XCTAssertEqual(vm.state.segments.count, 2)

        vm.undo()
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertTrue(vm.isDirty) // undoing a saved state makes it dirty again
        XCTAssertFalse(vm.canUndo)
        XCTAssertTrue(vm.canRedo)

        vm.redo()
        XCTAssertEqual(vm.state.segments.count, 2)
        XCTAssertTrue(vm.isDirty)
        XCTAssertTrue(vm.canUndo)
        XCTAssertFalse(vm.canRedo)
    }

    func testUndoWithNothingToUndoIsNoOp() throws {
        let vm = try makeVM()
        vm.undo()
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertFalse(vm.isDirty)
    }

    func testRedoWithNothingToRedoIsNoOp() throws {
        let vm = try makeVM()
        vm.redo()
        XCTAssertEqual(vm.state.segments.count, 1)
        XCTAssertFalse(vm.isDirty)
    }

    // MARK: - Zoom regions

    func testAddZoomRegionClampsAtManifestEnd() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 9, x: 50, y: 50)
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
        XCTAssertEqual(vm.state.zoomRegions[0].startTime, 9)
        XCTAssertEqual(vm.state.zoomRegions[0].endTime, 10) // clamped, not 11
        XCTAssertTrue(vm.isDirty)
    }

    func testAddZoomRegionTooShortAfterClampIsNoOp() throws {
        let vm = try makeVM(duration: 10)
        // Only 0.2s remains before the manifest end — below minSegmentLength (0.5s).
        vm.addZoomRegion(atSource: 9.8, x: 50, y: 50)
        XCTAssertEqual(vm.state.zoomRegions.count, 0)
        XCTAssertFalse(vm.isDirty)
    }

    func testAddZoomRegionOverlapIsNoOp() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
        vm.addZoomRegion(atSource: 1, x: 10, y: 10) // overlaps the first region
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
    }

    func testUpdateZoomRegionMutatesState() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        let id = vm.state.zoomRegions[0].id
        vm.updateZoomRegion(id: id) { $0.zoom = 3 }
        XCTAssertEqual(vm.state.zoomRegions[0].zoom, 3)
    }

    func testUpdateZoomRegionInvalidIdIsNoOp() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        let dirtyBefore = vm.isDirty
        vm.updateZoomRegion(id: "missing") { $0.zoom = 3 }
        XCTAssertEqual(vm.isDirty, dirtyBefore)
    }

    func testRemoveZoomRegion() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        let id = vm.state.zoomRegions[0].id
        vm.removeZoomRegion(id: id)
        XCTAssertEqual(vm.state.zoomRegions.count, 0)
    }

    func testRemoveZoomRegionUnknownIdIsNoOp() throws {
        let vm = try makeVM(duration: 10)
        vm.removeZoomRegion(id: "missing")
        XCTAssertFalse(vm.isDirty)
    }

    func testAddZoomsForRecordedClicksCommitsOnceAndIsIdempotent() throws {
        try store.create(at: dir, manifest: makeManifest(duration: 10))
        try store.saveCursorTimeline(CursorTimeline(events: [
            CursorEvent(t: 2, x: 0.2, y: 0.3, type: .down),
            CursorEvent(t: 7, x: 0.8, y: 0.6, type: .down)
        ]), to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store)

        XCTAssertEqual(vm.addZoomsForRecordedClicks(), 2)
        XCTAssertEqual(vm.state.zoomRegions.count, 2)
        XCTAssertTrue(vm.canUndo)
        XCTAssertEqual(vm.addZoomsForRecordedClicks(), 0)

        vm.undo()
        XCTAssertTrue(vm.state.zoomRegions.isEmpty)
        XCTAssertFalse(vm.canUndo)
    }

    func testAddZoomsForRecordedClicksWithoutClicksIsNoOp() throws {
        let vm = try makeVM(duration: 10)

        XCTAssertEqual(vm.addZoomsForRecordedClicks(), 0)
        XCTAssertFalse(vm.isDirty)
        XCTAssertFalse(vm.canUndo)
    }

    func testAutoZoomToggleAddsClickZoomsAndPersistsSetting() throws {
        try store.create(at: dir, manifest: makeManifest(duration: 10))
        try store.saveCursorTimeline(CursorTimeline(events: [
            CursorEvent(t: 2, x: 0.2, y: 0.3, type: .down),
            CursorEvent(t: 7, x: 0.8, y: 0.6, type: .down)
        ]), to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store)

        XCTAssertEqual(vm.setAutoZoomOnClicks(true), 2)
        XCTAssertTrue(vm.effectiveCursorLayer.autoZoomOnClicks)
        XCTAssertEqual(vm.state.zoomRegions.count, 2)
        XCTAssertTrue(vm.canUndo)
    }

    func testAutoZoomRejectsMovementOnlyTimelineAndLeavesFeatureDisabled() throws {
        try store.create(at: dir, manifest: makeManifest(duration: 10))
        try store.saveCursorTimeline(CursorTimeline(events: [
            CursorEvent(t: 1, x: 0.2, y: 0.3, type: .move),
            CursorEvent(t: 7, x: 0.8, y: 0.6, type: .move)
        ]), to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store)

        XCTAssertFalse(vm.cursorTimeline.hasRecordedClicks)
        XCTAssertEqual(vm.setAutoZoomOnClicks(true), 0)
        XCTAssertFalse(vm.effectiveCursorLayer.autoZoomOnClicks)
        XCTAssertTrue(vm.state.zoomRegions.isEmpty)
        XCTAssertFalse(vm.isDirty)
    }

    func testRecordedDownDrivesZoomAndHighlightAtSameSourceTime() throws {
        try store.create(at: dir, manifest: makeManifest(duration: 10))
        try store.saveCursorTimeline(CursorTimeline(events: [
            CursorEvent(t: 2, x: 0.2, y: 0.3, type: .down)
        ]), to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store)

        XCTAssertEqual(vm.setAutoZoomOnClicks(true), 1)
        let sourceTime = 2.25
        XCTAssertGreaterThan(vm.zoomTransform(atSource: sourceTime).scale, 1)
        XCTAssertEqual(vm.cursorTimeline.clickHighlights(at: sourceTime,
                                                          size: vm.effectiveCursorLayer.size).count, 1)
    }

    func testDisablingAutoZoomRemovesOnlyGeneratedRegions() throws {
        try store.create(at: dir, manifest: makeManifest(duration: 10))
        try store.saveCursorTimeline(CursorTimeline(events: [
            CursorEvent(t: 2, x: 0.2, y: 0.3, type: .down)
        ]), to: dir)
        let vm = try EditorViewModel(projectURL: dir, store: store,
                                     idGenerator: { "manual" })
        vm.addZoomRegion(atSource: 7, x: 50, y: 50)
        _ = vm.setAutoZoomOnClicks(true)

        XCTAssertEqual(vm.setAutoZoomOnClicks(false), 1)
        XCTAssertFalse(vm.effectiveCursorLayer.autoZoomOnClicks)
        XCTAssertEqual(vm.state.zoomRegions.map(\.id), ["manual"])
    }

    // MARK: - Drag-to-create zoom regions

    func testCreateZoomRegionSucceedsWithCenteredFocus() throws {
        let vm = try makeVM(duration: 10)
        let created = vm.createZoomRegion(sourceStart: 1, sourceEnd: 3)
        XCTAssertTrue(created)
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
        XCTAssertEqual(vm.state.zoomRegions[0].startTime, 1)
        XCTAssertEqual(vm.state.zoomRegions[0].endTime, 3)
        XCTAssertEqual(vm.state.zoomRegions[0].x, 50)
        XCTAssertEqual(vm.state.zoomRegions[0].y, 50)
        XCTAssertTrue(vm.isDirty)
        XCTAssertNil(vm.lastRejection)
    }

    func testCreateZoomRegionTooShortSetsRejectionMessage() throws {
        let vm = try makeVM(duration: 10)
        let created = vm.createZoomRegion(sourceStart: 1, sourceEnd: 1.2)
        XCTAssertFalse(created)
        XCTAssertEqual(vm.state.zoomRegions.count, 0)
        XCTAssertEqual(vm.lastRejection, "Слишком короткий интервал")
        XCTAssertEqual(vm.rejectionSeq, 1)
    }

    func testCreateZoomRegionOverlapSetsRejectionMessage() throws {
        let vm = try makeVM(duration: 10)
        XCTAssertTrue(vm.createZoomRegion(sourceStart: 0, sourceEnd: 2))
        let created = vm.createZoomRegion(sourceStart: 1, sourceEnd: 3)
        XCTAssertFalse(created)
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
        XCTAssertEqual(vm.lastRejection, "Зумы не могут пересекаться")
        XCTAssertEqual(vm.rejectionSeq, 1)
    }

    // MARK: - Zoom rejection feedback

    func testAddZoomRegionRejectionSetsLastRejectionMessage() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        vm.addZoomRegion(atSource: 1, x: 10, y: 10) // overlaps
        XCTAssertEqual(vm.lastRejection, "Зумы не могут пересекаться")
        XCTAssertEqual(vm.rejectionSeq, 1)
    }

    func testUpdateZoomRegionRejectionSetsLastRejectionMessage() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50) // [0, 2]
        vm.addZoomRegion(atSource: 3, x: 50, y: 50) // [3, 5]
        let id = vm.state.zoomRegions[0].id
        vm.updateZoomRegion(id: id) { $0.endTime = 4 } // now overlaps the second region
        XCTAssertEqual(vm.lastRejection, "Зумы не могут пересекаться")
        XCTAssertEqual(vm.rejectionSeq, 1)
        XCTAssertEqual(vm.state.zoomRegions[0].endTime, 2) // unchanged
    }

    func testUpdateZoomRegionTooShortRejectionMessage() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50) // [0, 2]
        let id = vm.state.zoomRegions[0].id
        vm.updateZoomRegion(id: id) { $0.endTime = 0.2 }
        XCTAssertEqual(vm.lastRejection, "Слишком короткий интервал")
        XCTAssertEqual(vm.rejectionSeq, 1)
    }

    func testUpdateZoomRegionUnknownIdDoesNotSetRejection() throws {
        let vm = try makeVM(duration: 10)
        vm.updateZoomRegion(id: "missing") { $0.zoom = 3 }
        XCTAssertNil(vm.lastRejection)
        XCTAssertEqual(vm.rejectionSeq, 0)
    }

    func testRepeatedRejectionsIncrementSeqEachTime() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        vm.addZoomRegion(atSource: 1, x: 10, y: 10) // overlaps
        vm.addZoomRegion(atSource: 1, x: 10, y: 10) // overlaps again, same message
        XCTAssertEqual(vm.lastRejection, "Зумы не могут пересекаться")
        XCTAssertEqual(vm.rejectionSeq, 2)
    }

    // MARK: - Zoom creation mode

    func testHandleZoomCreationTapIgnoredWhenNotArmed() throws {
        let vm = try makeVM(duration: 10)
        vm.handleZoomCreationTap(x: 50, y: 50)
        XCTAssertEqual(vm.state.zoomRegions.count, 0)
        XCTAssertFalse(vm.isDirty)
    }

    func testHandleZoomCreationTapAddsRegionAndDisarms() throws {
        let vm = try makeVM(duration: 10)
        vm.isCreatingZoom = true
        vm.playheadEdited = 0
        vm.handleZoomCreationTap(x: 30, y: 70)
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
        XCTAssertEqual(vm.state.zoomRegions[0].x, 30)
        XCTAssertEqual(vm.state.zoomRegions[0].y, 70)
        XCTAssertFalse(vm.isCreatingZoom)
    }

    func testHandleZoomCreationTapDisarmsEvenWhenAddRejected() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        vm.isCreatingZoom = true
        vm.handleZoomCreationTap(x: 10, y: 10) // overlaps the existing region
        XCTAssertEqual(vm.state.zoomRegions.count, 1)
        XCTAssertFalse(vm.isCreatingZoom)
        XCTAssertEqual(vm.lastRejection, "Зумы не могут пересекаться")
    }

    // MARK: - Background / padding / radius / camera

    func testSetBackground() throws {
        let vm = try makeVM()
        vm.setBackground(BackgroundState(type: .solid, color: "#ffffff"))
        XCTAssertEqual(vm.state.background.color, "#ffffff")
        XCTAssertTrue(vm.isDirty)
    }

    func testSetPaddingAndRadius() throws {
        let vm = try makeVM()
        vm.setPadding(12)
        vm.setRadius(8)
        XCTAssertEqual(vm.state.videoPadding, 12)
        XCTAssertEqual(vm.state.videoBorderRadius, 8)
        XCTAssertTrue(vm.isDirty)
    }

    func testSetCameraLayer() throws {
        let vm = try makeVM()
        let layer = CameraLayer(enabled: true, shape: .circle, x: 50, y: 50, size: 20, hiddenRanges: [])
        vm.setCameraLayer(layer)
        XCTAssertEqual(vm.state.cameraLayer, layer)
        XCTAssertTrue(vm.isDirty)
    }

    func testSetCameraBackgroundUpdatesExistingLayer() throws {
        let vm = try makeVM()
        let layer = CameraLayer(enabled: true, shape: .circle, x: 50, y: 50, size: 20, hiddenRanges: [])
        vm.setCameraLayer(layer)

        vm.setCameraBackground(.blur(intensity: 0.8))
        XCTAssertEqual(vm.state.cameraLayer?.background, .blur(intensity: 0.8))
        // Rest of the layer is untouched.
        XCTAssertEqual(vm.state.cameraLayer?.enabled, true)
        XCTAssertEqual(vm.state.cameraLayer?.x, 50)

        vm.setCameraBackground(.color(hex: "#141418"))
        XCTAssertEqual(vm.state.cameraLayer?.background, .color(hex: "#141418"))

        vm.setCameraBackground(nil)
        XCTAssertNil(vm.state.cameraLayer?.background)
    }

    func testSetCameraBackgroundNoOpWithoutCameraLayer() throws {
        let vm = try makeVM()
        XCTAssertNil(vm.state.cameraLayer)
        vm.setCameraBackground(.blur(intensity: 0.5))
        XCTAssertNil(vm.state.cameraLayer)
    }

    // MARK: - Cursor layer

    /// `state.cursorLayer` is `nil` for a freshly-created project (nobody has opened the
    /// "Курсор" card yet) — `effectiveCursorLayer` must still read as enabled/default,
    /// not "no cursor", per the opt-out (not opt-in) contract `CursorLayerLogic.effective`
    /// documents.
    func testEffectiveCursorLayerDefaultsToEnabledWhenNeverSet() throws {
        let vm = try makeVM()
        XCTAssertNil(vm.state.cursorLayer)
        XCTAssertTrue(vm.effectiveCursorLayer.enabled)
        XCTAssertEqual(vm.effectiveCursorLayer.size, 1.0)
        XCTAssertTrue(vm.effectiveCursorLayer.clickHighlight)
    }

    func testSetCursorLayerUpdatesStateAndIsDirty() throws {
        let vm = try makeVM()
        vm.setCursorLayer(CursorLayer(enabled: false, size: 2.0, clickHighlight: false))
        XCTAssertEqual(vm.state.cursorLayer, CursorLayer(enabled: false, size: 2.0, clickHighlight: false))
        XCTAssertEqual(vm.effectiveCursorLayer, CursorLayer(enabled: false, size: 2.0, clickHighlight: false))
        XCTAssertTrue(vm.isDirty)
    }

    /// `setCursorLayer` clamps through `CursorLayerLogic.clamp` — an out-of-range size
    /// (e.g. from a malformed caller) never lands in `state` unclamped.
    func testSetCursorLayerClampsSize() throws {
        let vm = try makeVM()
        vm.setCursorLayer(CursorLayer(size: 10))
        XCTAssertEqual(vm.state.cursorLayer?.size, 2.5)
    }

    func testSetCursorLayerNilRevertsToDefaultEffectiveLayer() throws {
        let vm = try makeVM()
        vm.setCursorLayer(CursorLayer(enabled: false))
        XCTAssertFalse(vm.effectiveCursorLayer.enabled)

        vm.setCursorLayer(nil)
        XCTAssertNil(vm.state.cursorLayer)
        XCTAssertTrue(vm.effectiveCursorLayer.enabled)
    }

    func testAudioMixDefaultsNeutralAndIsUndoable() throws {
        let vm = try makeVM()
        XCTAssertEqual(vm.effectiveAudioMix, AudioMixState())

        vm.setAudioMix(AudioMixState(systemGain: 0.5, microphoneGain: 1.5,
                                    systemMuted: true, microphoneMuted: false))
        XCTAssertEqual(vm.state.audioMix?.systemGain, 0.5)
        XCTAssertTrue(vm.effectiveAudioMix.systemMuted)
        XCTAssertTrue(vm.isDirty)

        vm.undo()
        XCTAssertNil(vm.state.audioMix)
        XCTAssertEqual(vm.effectiveAudioMix, AudioMixState())
    }

    func testAudioMixClampsBeforePersisting() throws {
        let vm = try makeVM()
        vm.setAudioMix(AudioMixState(systemGain: -1, microphoneGain: 8))
        XCTAssertEqual(vm.state.audioMix?.systemGain, 0)
        XCTAssertEqual(vm.state.audioMix?.microphoneGain, 2)
    }

    func testCursorTimelineLoadsFromCursorJSON() throws {
        try store.create(at: dir, manifest: makeManifest())
        let timeline = CursorTimeline(events: [CursorEvent(t: 0, x: 0.25, y: 0.75, type: .move)])
        try store.saveCursorTimeline(timeline, to: dir)

        let vm = try EditorViewModel(projectURL: dir, store: store)

        XCTAssertEqual(vm.cursorTimeline, timeline)
    }

    /// A project with no `cursor.json` at all (or a corrupt one) must not fail loading
    /// the whole editor — it just has nothing to draw.
    func testCursorTimelineFallsBackToEmptyWhenMissing() throws {
        let vm = try makeVM()
        XCTAssertEqual(vm.cursorTimeline, CursorTimeline(events: []))
    }

    // MARK: - Playhead / preview helpers

    func testPlayheadSourceAndEditedDuration() throws {
        let vm = try makeVM()
        vm.playheadEdited = 3
        vm.splitAtPlayhead() // segments: [0,3] [3,10]
        vm.deleteSegment(id: vm.state.segments[0].id) // remaining: [3,10]
        vm.playheadEdited = 2
        XCTAssertEqual(vm.playheadSource, 5) // source = 3 + 2
        XCTAssertEqual(vm.editedDuration, 7)
    }

    func testZoomTransformAndCameraVisiblePassthrough() throws {
        let vm = try makeVM(duration: 10)
        vm.addZoomRegion(atSource: 0, x: 60, y: 40)
        let idle = vm.zoomTransform(atSource: 5)
        XCTAssertEqual(idle.scale, 1) // outside the region, default 2s window ends at ~2

        let inside = vm.zoomTransform(atSource: 1)
        XCTAssertGreaterThan(inside.scale, 1)

        vm.setCameraLayer(CameraLayer(enabled: true, shape: .circle, x: 50, y: 50, size: 20,
                                       hiddenRanges: [TimeRange(start: 0, end: 5)]))
        XCTAssertFalse(vm.cameraVisible(atSource: 2))
        XCTAssertTrue(vm.cameraVisible(atSource: 6))
    }

    // MARK: - Zoom region selection

    func testSelectedZoomRegionIDDefaultsToNilAndIsSettable() throws {
        let vm = try makeVM(duration: 10)
        XCTAssertNil(vm.selectedZoomRegionID)
        vm.addZoomRegion(atSource: 0, x: 50, y: 50)
        let id = vm.state.zoomRegions[0].id
        vm.selectedZoomRegionID = id
        XCTAssertEqual(vm.selectedZoomRegionID, id)
    }

    // MARK: - Save

    func testSaveIfNeededPersistsAndResetsDirty() throws {
        let vm = try makeVM(nowValue: "2026-08-10T12:00:00.000Z")
        vm.setPadding(15)
        XCTAssertTrue(vm.isDirty)
        try vm.saveIfNeeded()
        XCTAssertFalse(vm.isDirty)

        let reloaded = try store.loadEditState(from: dir)
        XCTAssertEqual(reloaded.videoPadding, 15)
        XCTAssertEqual(reloaded.updatedAt, "2026-08-10T12:00:00.000Z")
    }

    func testSaveWhenNotDirtyWritesNothing() throws {
        let vm = try makeVM()
        let editFile = dir.appendingPathComponent("edit.json")
        let before = try Data(contentsOf: editFile)
        XCTAssertFalse(vm.isDirty)
        try vm.saveIfNeeded()
        let after = try Data(contentsOf: editFile)
        XCTAssertEqual(before, after)
    }
}
