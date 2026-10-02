import AVFoundation
import EditModel
import SwiftUI

struct VoiceoverSheet: View {
    @ObservedObject var viewModel: EditorViewModel
    let range: TimeRange
    @Environment(\.dismiss) private var dismiss
    @State private var recorder: AVAudioRecorder?
    @State private var file: URL?
    @State private var relativeFile: String?
    @State private var recording = false
    @State private var starting = false
    @State private var active = true
    @State private var ready = false
    @State private var saved = false
    @State private var elapsed = 0.0
    @State private var error: String?
    @State private var ticker: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(QreataL10n.tr("voiceover.title")).font(.title2.bold())
            Text(QreataL10n.tr("voiceover.explanation")).foregroundStyle(.secondary)
            Text(String(format: "%.1f / %.1f s", elapsed, range.end - range.start))
                .font(.title.monospacedDigit())
            ProgressView(value: min(elapsed, range.end - range.start), total: range.end - range.start)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button(QreataL10n.tr("voiceover.cancel")) { dismiss() }
                Spacer()
                if recording {
                    Button(QreataL10n.tr("voiceover.stop")) { finish() }
                } else if ready {
                    Button(QreataL10n.tr("voiceover.save")) {
                        guard let relativeFile else { return }
                        viewModel.addTrackMediaEdit(TrackMediaEdit(role: .microphone, range: range,
                            sourceStart: 0, relativeFile: relativeFile))
                        saved = true
                        dismiss()
                    }.buttonStyle(.borderedProminent).disabled(starting)
                } else {
                    Button(QreataL10n.tr("voiceover.start")) { Task { await start() } }
                        .buttonStyle(.borderedProminent).disabled(starting)
                }
            }
        }
        .padding(24).frame(width: 460)
        .interactiveDismissDisabled(recording)
        .onDisappear {
            active = false
            ticker?.cancel()
            recorder?.stop()
            if !saved, let file { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func start() async {
        guard !starting, active else { return }
        starting = true
        defer { starting = false }
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            error = QreataL10n.tr("voiceover.permission"); return
        }
        guard active else { return }
        do {
            let name = "voiceovers/\(UUID().uuidString).m4a"
            let url = viewModel.projectURL.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            file = url
            let recordingDevice = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000])
            guard recordingDevice.record(forDuration: range.end - range.start) else {
                throw NSError(domain: "Qreata", code: 1, userInfo: [NSLocalizedDescriptionKey: QreataL10n.tr("voiceover.failed")])
            }
            recorder = recordingDevice; file = url; relativeFile = name; recording = true
            ticker = Task { @MainActor in
                while !Task.isCancelled, recordingDevice.isRecording {
                    elapsed = recordingDevice.currentTime
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard !Task.isCancelled else { return }
                elapsed = range.end - range.start
                finish()
            }
        } catch { self.error = error.localizedDescription }
    }

    private func finish() {
        elapsed = max(elapsed, recorder?.currentTime ?? 0)
        ticker?.cancel()
        recorder?.stop()
        recording = false
        ready = elapsed > 0.05
    }
}
