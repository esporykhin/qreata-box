import AVFoundation
import Foundation

public extension AVAssetExportSession {
    /// Retains macOS 14 support while using the modern exporter on newer systems.
    func exportCompatible(to url: URL, as fileType: AVFileType) async throws {
        if #available(macOS 15, *) {
            try await export(to: url, as: fileType)
            return
        }
        try Task.checkCancellation()
        outputURL = url
        outputFileType = fileType
        await export()
        if status == .cancelled { throw CancellationError() }
        if status != .completed {
            throw error ?? NSError(domain: "Qreata.Export", code: 1,
                                   userInfo: [NSLocalizedDescriptionKey: "Media export failed."])
        }
        try Task.checkCancellation()
    }
}
