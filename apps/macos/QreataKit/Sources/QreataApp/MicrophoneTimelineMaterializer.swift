import AVFoundation
import EditModel
import Foundation
import RenderEngine

/// Produces one cached audio file for editor-only consumers that require a URL
/// (waveform decoding and Whisper), while preserving the manifest's chunk timeline as
/// the source of truth. Export continues to consume the chunks directly.
enum MicrophoneTimelineMaterializer {
    static func url(projectURL: URL, manifest: ProjectManifest) async throws -> URL? {
        guard manifest.hasChunkTimeline(for: .microphone) else {
            return manifest.micFile.map { projectURL.appendingPathComponent($0) }
        }
        guard let asset = try await MediaAssetBuilderLive.build(projectURL: projectURL,
                                                                 manifest: manifest,
                                                                 role: .microphone,
                                                                 legacyFile: manifest.micFile) else { return nil }

        let directory = projectURL.appendingPathComponent("derived", isDirectory: true)
        let output = directory.appendingPathComponent("microphone-timeline.m4a")
        let manifestURL = projectURL.appendingPathComponent("project.json")
        let outputDate = try? output.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let manifestDate = try? manifestURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if FileManager.default.fileExists(atPath: output.path),
           let outputDate, let manifestDate, outputDate >= manifestDate {
            return output
        }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: output)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        try await session.exportCompatible(to: output, as: .m4a)
        return output
    }
}
