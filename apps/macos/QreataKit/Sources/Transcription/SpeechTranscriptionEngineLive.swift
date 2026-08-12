import Foundation
import Speech

/// Errors surfaced by `SpeechTranscriptionEngineLive`.
public enum SpeechTranscriptionError: Error, CustomStringConvertible {
    case authorizationDenied
    case recognizerUnavailable(String)

    public var description: String {
        switch self {
        case .authorizationDenied: "Доступ к распознаванию речи не разрешён"
        case .recognizerUnavailable(let locale): "Распознавание речи недоступно для языка \(locale)"
        }
    }
}

/// On-device transcription via Apple's `Speech` framework (`SFSpeechRecognizer`,
/// `requiresOnDeviceRecognition = true`). Chosen over WhisperKit/whisper.cpp for this
/// codebase: `Speech` ships with the OS (no model download, no new SPM dependency, zero
/// risk to the offline/zero-warning build), while WhisperKit/whisper.cpp would each add
/// a remote SPM package plus a bundled/downloaded ggml or CoreML model — real quality
/// upside, but out of scope for a first cut. See `.superpowers/sdd/transcription-report.md`
/// for the full evaluation (including why the user's suggested Parakeet is a non-starter:
/// its only implementations are Python/NeMo or MLX-Python, both of which would require
/// bundling a Python runtime inside the .app).
///
/// Not unit-tested — thin AVFoundation/Speech plumbing exercised by the `qreata-smoke
/// transcribe` E2E command. Segment merging (the part worth unit-testing) lives in
/// `SegmentPostProcessing`, which this calls into.
public final class SpeechTranscriptionEngineLive: TranscriptionEngine {
    public init() {}

    public func transcribe(audioURL: URL, locale: String,
                           progress: @escaping (Double) -> Void) async throws -> Transcript {
        try await Self.requestAuthorization()

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            throw SpeechTranscriptionError.recognizerUnavailable(locale)
        }

        let request = SFSpeechURLRecognitionRequest(url: audioURL)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true

        let rawSegments = try await Self.runRecognition(recognizer: recognizer, request: request, progress: progress)
        let segments = SegmentPostProcessing.process(rawSegments)
        return Transcript(locale: locale, segments: segments,
                          createdAt: ISO8601DateFormatter().string(from: Date()))
    }

    private static func runRecognition(recognizer: SFSpeechRecognizer, request: SFSpeechURLRecognitionRequest,
                                       progress: @escaping (Double) -> Void) async throws -> [TranscriptSegment] {
        try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            var task: SFSpeechRecognitionTask?
            task = recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(throwing: error)
                    return
                }
                guard let result else { return }
                if result.isFinal {
                    guard !resumed else { return }
                    resumed = true
                    progress(1.0)
                    let segments = result.bestTranscription.segments.map { segment in
                        TranscriptSegment(start: segment.timestamp, end: segment.timestamp + segment.duration,
                                          text: String(segment.substring))
                    }
                    continuation.resume(returning: segments)
                } else {
                    progress(0.5)
                }
            }
            _ = task
        }
    }

    private static func requestAuthorization() async throws {
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
        guard status == .authorized else { throw SpeechTranscriptionError.authorizationDenied }
    }
}
