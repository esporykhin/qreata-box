import Foundation

/// The only mutable owner of an in-progress recording journal after its initial skeleton
/// is on disk.  ScreenCaptureKit delivers media on a private serial queue while pause,
/// stop and cancellation arrive from app tasks; letting each of those paths rewrite its
/// own cached journal would eventually lose a sealed-chunk update.  This small coordinator
/// serializes every mutation and commits the complete replacement atomically through
/// `ProjectStore`.
///
/// Journal writes are deliberately best-effort after recording has started: inability to
/// write a checkpoint must not stop a live capture.  The latest in-memory state is retained
/// so the next successful write heals the journal rather than discarding the missed update.
final class RecordingJournalCoordinator: @unchecked Sendable {
    private let lock = NSLock()
    private let store: ProjectStore
    private let projectURL: URL
    private let now: () -> String
    private var journal: RecordingJournal

    init(store: ProjectStore, projectURL: URL, journal: RecordingJournal,
         now: @escaping () -> String) {
        self.store = store
        self.projectURL = projectURL
        self.journal = journal
        self.now = now
    }

    func report(_ chunk: TrackChunk) {
        mutate { journal in
            if let index = journal.chunks.firstIndex(where: {
                $0.track == chunk.track && $0.sequence == chunk.sequence
            }) {
                journal.chunks[index] = chunk
            } else {
                journal.chunks.append(chunk)
                journal.chunks.sort {
                    if $0.track != $1.track { return $0.track.rawValue < $1.track.rawValue }
                    return $0.sequence < $1.sequence
                }
            }
        }
    }

    func checkpoint(lifecycle: ProjectLifecycle? = nil, duration: Double? = nil) {
        mutate { journal in
            if let lifecycle { journal.lifecycle = lifecycle }
            if let duration { journal.durationSeconds = max(0, duration) }
        }
    }

    /// Checkpoint anchors immediately after the orchestrator has a common session epoch.
    /// Chunks are track-local at the writer boundary; recovery needs these values to map
    /// them back to the exact session clock without guessing from wall-clock file mtimes.
    func checkpointAnchors(sessionStartHostTime: Double?, screenStartHostTime: Double?,
                           cameraStartHostTime: Double?, micStartHostTime: Double?) {
        mutate { journal in
            journal.sessionStartHostTime = sessionStartHostTime
            journal.screenStartHostTime = screenStartHostTime
            journal.cameraStartHostTime = cameraStartHostTime
            journal.micStartHostTime = micStartHostTime
        }
    }

    func markStartupFailure(failedFiles: Set<String>) {
        mutate { journal in
            journal.lifecycle = .failed
            journal.chunks = journal.chunks.map { chunk in
                var updated = chunk
                if failedFiles.contains(updated.file) { updated.lifecycle = .failed }
                return updated
            }
        }
    }

    func finalize(duration: Double, results: [TrackStopResult]) {
        let resultByFile = Dictionary(uniqueKeysWithValues: results.map { ($0.name, $0.outcome) })
        mutate { journal in
            journal.chunks = journal.chunks.map { chunk in
                // A rolling screen writer has already reported every sealed segment. Do
                // not downgrade that fact merely because `TrackStopResult` names only the
                // legacy entry point (screen.mp4).  The fallback below still closes
                // monolithic screen fakes and the camera/mic writers.
                guard chunk.lifecycle == .open else { return chunk }
                var updated = chunk
                let result: TrackOutcome?
                if chunk.track == .screen || chunk.track == .systemAudio {
                    result = resultByFile["screen.mp4"]
                } else {
                    result = resultByFile[chunk.file]
                }
                switch result {
                case .success?, .partial?: updated.lifecycle = .finalized
                case .failed?: updated.lifecycle = .failed
                case nil: break
                }
                return updated
            }
            journal.lifecycle = .finalized
            journal.durationSeconds = max(0, duration)
        }
    }

    /// A normal manifest may advertise only sealed chunks.  This snapshot is taken after
    /// the screen recorder has awaited every outstanding `finishWriting()`, so it is also
    /// the exact topology the editor/exporter can consume without guessing at an open MP4.
    func sealedChunks(for track: RecordingTrack) -> [TrackChunk] {
        lock.lock(); defer { lock.unlock() }
        return journal.chunks
            .filter { $0.track == track && $0.lifecycle == .finalized }
            .sorted { $0.sequence < $1.sequence }
    }

    private func mutate(_ body: (inout RecordingJournal) -> Void) {
        lock.lock()
        body(&journal)
        journal.updatedAt = now()
        do {
            // Keep the lock through the replacement.  Releasing it before the write lets a
            // slower older snapshot land *after* a newer sealed-chunk snapshot and silently
            // resurrect a chunk as `.open`.
            try store.updateRecordingJournal(journal, at: projectURL)
        } catch {
            FileLog.log("RecordingJournalCoordinator: durable checkpoint failed: \(String(describing: error))")
        }
        lock.unlock()
    }
}
