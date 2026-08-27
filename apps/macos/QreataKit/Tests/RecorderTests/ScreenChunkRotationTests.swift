import XCTest
import CoreMedia
@testable import Recorder

final class ScreenChunkRotationTests: XCTestCase {
    func testRotatesAtFiveSecondsOnVideoTimeline() {
        let start = CMTime(seconds: 10, preferredTimescale: 600)
        XCTAssertFalse(ScreenChunkRotationPolicy.shouldRotate(
            chunkStartPTS: start, incomingPTS: CMTime(seconds: 14.999, preferredTimescale: 600)))
        XCTAssertTrue(ScreenChunkRotationPolicy.shouldRotate(
            chunkStartPTS: start, incomingPTS: CMTime(seconds: 15, preferredTimescale: 600)))
    }

    /// A static desktop can stop emitting screen frames for minutes, while system audio
    /// continues.  `handleAudio` uses this exact policy and duplicates the last complete
    /// frame at each chosen boundary.  This regression model proves the policy produces a
    /// bounded sequence through one minute of audio-only progress rather than one open MP4.
    func testStaticScreenWithSixtySecondsOfAudioStillSealsEveryFiveSeconds() {
        var currentChunkStart = CMTime.zero
        var sealedAt: [Double] = []
        for second in 1...60 {
            let audioPTS = CMTime(seconds: Double(second), preferredTimescale: 600)
            if ScreenChunkRotationPolicy.shouldRotate(chunkStartPTS: currentChunkStart,
                                                       incomingPTS: audioPTS) {
                sealedAt.append(Double(second))
                currentChunkStart = audioPTS
            }
        }
        XCTAssertEqual(sealedAt, stride(from: 5.0, through: 60.0, by: 5.0).map { $0 })
    }

    func testChunkRebaseRemovesBothPauseAndChunkStart() {
        let pause = CMTime(seconds: 7, preferredTimescale: 600)
        let normalizedChunkStart = CMTime(seconds: 30, preferredTimescale: 600)
        XCTAssertEqual(screenChunkRebaseOffset(pauseOffset: pause, chunkStartPTS: normalizedChunkStart),
                       CMTime(seconds: 37, preferredTimescale: 600))
        // Source PTS 37 belongs at t=0 of a chunk that starts at normalized session t=30.
        let sourcePTS = CMTime(seconds: 37, preferredTimescale: 600)
        XCTAssertEqual(CMTimeSubtract(sourcePTS,
                                      screenChunkRebaseOffset(pauseOffset: pause,
                                                              chunkStartPTS: normalizedChunkStart)), .zero)
    }

    func testStaticFinalChunkUsesAudioTailForRecoveryEndpoint() {
        // Frame at t=0 opens chunk 0. Audio rotates at t=5 and keeps flowing until
        // t=9 while the desktop remains static; stopping must advertise 5..<9, not 5..<5.
        var finalChunkLastPTS: CMTime? = CMTime(seconds: 5, preferredTimescale: 600)
        for second in 6...9 {
            finalChunkLastPTS = screenLatestAppendedMediaPTS(
                current: finalChunkLastPTS,
                appended: CMTime(seconds: Double(second), preferredTimescale: 600)
            )
        }
        XCTAssertEqual(CMTimeGetSeconds(finalChunkLastPTS ?? .invalid), 9, accuracy: 0.0001)
    }

    func testSeparateTrackFinalizationKeepsTakeWhenOnlyOneRoleSurvives() {
        XCTAssertEqual(screenCaptureFinalizationSummary([
            ScreenChunkFinalizationResult(track: .screen, sequence: 0, succeeded: true),
            ScreenChunkFinalizationResult(track: .systemAudio, sequence: 0, succeeded: false)
        ]).screenSucceeded, true)
        XCTAssertEqual(screenCaptureFinalizationSummary([
            ScreenChunkFinalizationResult(track: .screen, sequence: 0, succeeded: false),
            ScreenChunkFinalizationResult(track: .systemAudio, sequence: 0, succeeded: true)
        ]).systemAudioSucceeded, true)
        let neither = screenCaptureFinalizationSummary([
            ScreenChunkFinalizationResult(track: .screen, sequence: 0, succeeded: false),
            ScreenChunkFinalizationResult(track: .systemAudio, sequence: 0, succeeded: false)
        ])
        XCTAssertFalse(neither.screenSucceeded)
        XCTAssertFalse(neither.systemAudioSucceeded)
    }
}
