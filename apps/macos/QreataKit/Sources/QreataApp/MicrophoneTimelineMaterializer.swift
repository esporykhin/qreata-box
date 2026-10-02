import AVFoundation
import CryptoKit
import EditModel
import Foundation
import RenderEngine

/// Produces one cached audio file for editor-only consumers that require a URL
/// (waveform decoding and Whisper), while preserving the manifest's chunk timeline as
/// the source of truth. Export continues to consume the chunks directly.
enum MicrophoneTimelineMaterializer {
    static func url(projectURL: URL, manifest: ProjectManifest, trackEdits: [TrackMediaEdit] = []) async throws -> URL? {
        guard manifest.hasChunkTimeline(for: .microphone) || trackEdits.contains(where: { $0.role == .microphone }) else {
            return manifest.micFile.map { projectURL.appendingPathComponent($0) }
        }
        let directory = projectURL.appendingPathComponent("derived", isDirectory: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encoded = try encoder.encode(trackEdits.filter { $0.role == .microphone })
        let fingerprint = SHA256.hash(data: encoded).prefix(8).map { String(format: "%02x", $0) }.joined()
        let output = directory.appendingPathComponent("microphone-timeline-\(fingerprint).m4a")
        let manifestURL = projectURL.appendingPathComponent("project.json")
        let outputDate = try? output.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let manifestDate = try? manifestURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if FileManager.default.fileExists(atPath: output.path),
           let outputDate, let manifestDate, outputDate >= manifestDate {
            return output
        }

        let original = try await MediaAssetBuilderLive.build(projectURL: projectURL,
                                                                 manifest: manifest,
                                                                 role: .microphone,
                                                                 legacyFile: manifest.micFile)
        guard let asset = try await TrackMediaEditAsset.applying(trackEdits, role: .microphone,
            to: original, projectURL: projectURL, duration: manifest.durationSeconds,
            leadIn: manifest.hasChunkTimeline(for: .microphone) ? 0 : MicLeadInRecovery.leadIn(manifest: manifest)) else { return nil }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent("microphone-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        try await session.exportCompatible(to: temporary, as: .m4a)
        do {
            if FileManager.default.fileExists(atPath: output.path) {
                _ = try FileManager.default.replaceItemAt(output, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: output)
            }
        } catch {
            // A concurrent preview rebuild may have completed this same cache entry.
            guard FileManager.default.fileExists(atPath: output.path) else { throw error }
        }
        return output
    }
}
