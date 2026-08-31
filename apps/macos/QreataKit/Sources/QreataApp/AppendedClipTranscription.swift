import EditModel
import Foundation
import Recorder
import Transcription

extension Notification.Name {
    public static let qreataTranscriptDidChange = Notification.Name("QreataTranscriptDidChange")
}

/// Adds the speech recognized from an appended take to the project's existing script.
///
/// This deliberately runs after `ProjectClipAppender` has committed the media.  A missing
/// microphone, unavailable model, or failed transcription therefore leaves the appended
/// clip playable and leaves the prior transcript untouched.
public struct AppendedClipTranscription {
    public typealias MaterializeMicrophone = (URL, ProjectManifest) async throws -> URL?

    private let store: ProjectStore
    private let engine: TranscriptionEngine
    private let materializeMicrophone: MaterializeMicrophone
    private let locale: String

    public init(store: ProjectStore = ProjectStore(), engine: TranscriptionEngine = WhisperKitEngineLive(),
                locale: String? = nil) {
        let resolvedLocale = locale
            ?? AppSettings().appLanguage.locale?.identifier
            ?? Locale.current.identifier
        self.init(store: store, engine: engine, locale: resolvedLocale,
                  materializeMicrophone: MicrophoneTimelineMaterializer.url)
    }

    init(store: ProjectStore = ProjectStore(), engine: TranscriptionEngine = WhisperKitEngineLive(),
         locale: String = "ru-RU", materializeMicrophone: @escaping MaterializeMicrophone) {
        self.store = store
        self.engine = engine
        self.locale = locale
        self.materializeMicrophone = materializeMicrophone
    }

    /// Returns `true` when a new transcript was merged. A take without a microphone is
    /// normal and returns `false`; engine and IO errors intentionally propagate to the
    /// caller so it can log them without rolling back the already committed media append.
    public func transcribeAndMerge(_ appended: AppendedProjectClip) async throws -> Bool {
        let projectManifest = try store.loadManifest(from: appended.projectURL)
        let takeManifest = try store.loadManifest(from: appended.takeProjectURL)
        let current = try? store.loadTranscript(from: appended.projectURL)
        guard let microphoneURL = try await materializeMicrophone(appended.takeProjectURL, takeManifest) else {
            return false
        }

        let recognized = try await engine.transcribe(audioURL: microphoneURL,
                                                    locale: current?.locale ?? locale) { _ in }
        let takeTranscript = offsetToProjectTime(recognized, manifest: takeManifest,
                                                  sessionOffset: appended.sessionOffset)
        try store.saveTranscript(merged(current, takeTranscript, projectManifest: projectManifest), to: appended.projectURL)
        return true
    }

    private func offsetToProjectTime(_ transcript: Transcript, manifest: ProjectManifest,
                                     sessionOffset: Double) -> Transcript {
        let inTakeSessionTime = MicTimebase.shiftedToSessionTime(
            transcript, leadIn: MicLeadInRecovery.leadIn(manifest: manifest)
        )
        let segments = inTakeSessionTime.segments.map { segment in
            TranscriptSegment(
                start: segment.start + sessionOffset,
                end: segment.end + sessionOffset,
                text: segment.text,
                words: segment.words?.map {
                    TranscriptWord(start: $0.start + sessionOffset, end: $0.end + sessionOffset, text: $0.text)
                }
            )
        }
        return Transcript(locale: inTakeSessionTime.locale, segments: segments,
                          createdAt: inTakeSessionTime.createdAt, timebase: MicTimebase.sessionMarker)
    }

    private func merged(_ existing: Transcript?, _ appended: Transcript,
                        projectManifest: ProjectManifest) -> Transcript {
        let oldSegments: [TranscriptSegment]
        if let existing {
            oldSegments = MicTimebase.alreadyShifted(existing)
                ? existing.segments
                : MicTimebase.shiftedToSessionTime(
                    existing, leadIn: MicLeadInRecovery.leadIn(manifest: projectManifest)
                ).segments
        } else {
            oldSegments = []
        }
        let segments = (oldSegments + appended.segments).sorted { $0.start < $1.start }
        return Transcript(locale: existing?.locale ?? appended.locale, segments: segments,
                          createdAt: ISO8601DateFormatter().string(from: Date()),
                          timebase: MicTimebase.sessionMarker)
    }
}
