import AVFoundation
import EditModel
import Foundation

/// Drives the two `AVPlayer`s behind the editor preview: the screen recording (always
/// present, carries the audio) and an optional camera recording (muted — audio comes
/// from the screen track today, mic mixing lands later). Not unit-tested — this is thin
/// AVFoundation plumbing exercised by the manual smoke test (Task 9); excluded from the
/// coverage gate.
@MainActor
public final class PlayerController: ObservableObject {
    @Published public private(set) var isPlaying: Bool = false

    public let screenPlayer: AVPlayer
    public let cameraPlayer: AVPlayer?

    private let viewModel: EditorViewModel
    private let screenStartHostTime: Double?
    private let cameraStartHostTime: Double?
    private var timeObserverToken: Any?

    /// How far (in seconds) the observed source time may drift from the edited timeline's
    /// expected source time before we treat it as "inside a cut" and seek past it.
    private static let segmentSkipTolerance: Double = 0.25

    /// How close to the end of the edited timeline counts as "reached the end" (pause).
    private static let endOfTimelineTolerance: Double = 0.05

    public init(viewModel: EditorViewModel, screenURL: URL, cameraURL: URL?,
                screenStartHostTime: Double?, cameraStartHostTime: Double?) {
        self.viewModel = viewModel
        self.screenStartHostTime = screenStartHostTime
        self.cameraStartHostTime = cameraStartHostTime
        self.screenPlayer = AVPlayer(url: screenURL)

        if let cameraURL {
            let camera = AVPlayer(url: cameraURL)
            camera.isMuted = true
            self.cameraPlayer = camera
        } else {
            self.cameraPlayer = nil
        }

        let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
        timeObserverToken = screenPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                self?.handleTick(sourceTime: time.seconds)
            }
        }
    }

    deinit {
        if let timeObserverToken {
            screenPlayer.removeTimeObserver(timeObserverToken)
        }
    }

    // MARK: - Transport

    public func play() {
        syncCamera(toScreenSource: screenPlayer.currentTime().seconds)
        screenPlayer.play()
        cameraPlayer?.play()
        isPlaying = true
    }

    public func pause() {
        screenPlayer.pause()
        cameraPlayer?.pause()
        isPlaying = false
    }

    public func seek(toEdited edited: Double) {
        let sourceTime = Timeline.sourceTime(forEdited: edited, in: viewModel.state.segments)
        seekScreen(toSource: sourceTime)
        syncCamera(toScreenSource: sourceTime)
        viewModel.playheadEdited = edited
    }

    // MARK: - Tick handling

    private func handleTick(sourceTime: Double) {
        guard sourceTime.isFinite else { return }
        let segments = viewModel.state.segments
        let editedTime = Timeline.editedTime(forSource: sourceTime, in: segments)
        viewModel.playheadEdited = editedTime

        // Segment skip: if the current source time has drifted from what the edited
        // timeline expects (e.g. playback is inside a cut segment), jump forward to the
        // source time the edited position actually maps to.
        let expectedSource = Timeline.sourceTime(forEdited: editedTime, in: segments)
        if abs(sourceTime - expectedSource) > Self.segmentSkipTolerance {
            seekScreen(toSource: expectedSource)
            syncCamera(toScreenSource: expectedSource)
        }

        if isPlaying, editedTime >= viewModel.editedDuration - Self.endOfTimelineTolerance {
            pause()
        }
    }

    // MARK: - Seeking helpers

    private func seekScreen(toSource sourceTime: Double) {
        let target = CMTime(seconds: sourceTime, preferredTimescale: 600)
        screenPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Positions the camera player so it stays in sync with the screen player, using the
    /// recording-time host-clock anchors from the manifest when both are present.
    ///
    /// A wall-clock instant seen at screen source time `ts` happened at host time
    /// `screenAnchor + ts`. The camera frame for that same instant is at camera source
    /// time `(screenAnchor + ts) - cameraAnchor`, i.e. `ts - (cameraAnchor - screenAnchor)`.
    private func syncCamera(toScreenSource screenSource: Double) {
        guard let cameraPlayer else { return }
        let cameraTime: Double
        if let screenAnchor = screenStartHostTime, let cameraAnchor = cameraStartHostTime {
            cameraTime = max(0, screenSource - (cameraAnchor - screenAnchor))
        } else {
            cameraTime = screenSource
        }
        let target = CMTime(seconds: cameraTime, preferredTimescale: 600)
        cameraPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
