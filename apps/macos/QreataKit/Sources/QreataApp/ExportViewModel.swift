import EditModel
import Foundation
import Recorder
import RenderEngine

/// Seam over `RenderEngine.Exporter` so `ExportViewModel` can be exercised with a fake in
/// tests, without touching AVFoundation.
public protocol Exporting {
    func export(_ request: ExportRequest, progress: @escaping (Double) -> Void) async throws
}

extension Exporter: Exporting {}

/// Drives the export flow behind the effects panel's "Экспорт" button: saves any pending
/// edits, asks for a destination via a save panel, then runs the injected `Exporting`
/// implementation while surfacing progress/result as `phase`.
@MainActor
public final class ExportViewModel: ObservableObject {
    public enum Phase: Equatable {
        case idle
        case exporting(progress: Double)
        case done(URL)
        case failed(String)
    }

    @Published public private(set) var phase: Phase = .idle

    private let editor: EditorViewModel
    private let exporter: Exporting
    private let onCompleted: @MainActor () -> Void
    private let savePanelProvider: @MainActor () -> URL?
    /// The `Task` currently running `exporter.export`, so `cancel()` has something to
    /// cancel. `nil` whenever `phase` isn't `.exporting`.
    private var runningTask: Task<Void, Never>?

    public init(editor: EditorViewModel, exporter: Exporting,
                savePanelProvider: @escaping @MainActor () -> URL? = ExportViewModel.presentSavePanel,
                onCompleted: @escaping @MainActor () -> Void = {}) {
        self.editor = editor
        self.exporter = exporter
        self.onCompleted = onCompleted
        self.savePanelProvider = savePanelProvider
    }

    /// Saves pending edits (best-effort — a save failure is logged, not fatal to the
    /// export), asks `savePanelProvider` for a destination (staying `.idle` if the user
    /// cancels the panel), then runs the export, updating `phase` with progress as it
    /// goes. Awaits the whole thing, so a caller doing `Task { await viewModel.start() }`
    /// can tell when the flow has finished one way or another.
    public func start() async {
        do {
            try editor.saveIfNeeded()
        } catch {
            FileLog.log("ExportViewModel.start: saveIfNeeded failed: \(error)")
        }

        guard let outputURL = savePanelProvider() else { return }

        phase = .exporting(progress: 0)
        let request = ExportRequest(projectURL: editor.projectURL, state: editor.state,
                                     manifest: editor.manifest, outputURL: outputURL)
        let exporter = self.exporter
        let owner = self

        let task = Task.detached(priority: .utility) {
            do {
                try await exporter.export(request) { fraction in
                    Task { @MainActor in
                        owner.updateProgress(fraction)
                    }
                }
                try Task.checkCancellation()
                await MainActor.run {
                    owner.phase = .done(outputURL)
                    owner.onCompleted()
                }
            } catch is CancellationError {
                await MainActor.run { owner.phase = .idle }
            } catch {
                await MainActor.run {
                    owner.phase = .failed("Ошибка экспорта: \(error.localizedDescription)")
                }
            }
        }
        runningTask = task
        await task.value
        runningTask = nil
    }

    /// Cancels the in-flight export, if any; a no-op otherwise. The task's own catch
    /// clause moves `phase` back to `.idle` once the cancellation is observed.
    public func cancel() {
        runningTask?.cancel()
    }

    /// Dismisses a finished (`.done`/`.failed`) sheet, or one the system dismissed for
    /// some other reason, back to `.idle`. Callers reach for `cancel()` instead while an
    /// export is actually running.
    public func dismiss() {
        phase = .idle
    }

    private func updateProgress(_ fraction: Double) {
        guard case .exporting = phase else { return }
        phase = .exporting(progress: fraction)
    }
}
