import AVFoundation
import XCTest
import EditModel
import MediaEffects
@testable import RenderEngine

final class ScreenGapPlaybackTests: XCTestCase {
    func testMissingChunkHoldsFrameWithoutMovingFollowingVideo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await makeClip(at: directory.appendingPathComponent("first.mp4"), red: true)
        try await makeClip(at: directory.appendingPathComponent("second.mp4"), red: false)
        var manifest = ProjectManifest.standard(duration: 4, width: 64, height: 64, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        manifest.mediaTracks = [MediaTrackDescriptor(role: .screen, chunks: [
            MediaChunkDescriptor(relativePath: "first.mp4", sequence: 0, sessionStart: 0, sessionEnd: 1, mediaDuration: 1, state: .sealed),
            MediaChunkDescriptor(relativePath: "second.mp4", sequence: 2, sessionStart: 3, sessionEnd: 4, mediaDuration: 1, state: .sealed)
        ])]
        let built = try await MediaAssetBuilderLive.build(projectURL: directory,
            manifest: manifest, role: .screen, legacyFile: nil)
        let asset = try XCTUnwrap(built)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let range = try await track.load(.timeRange)
        XCTAssertEqual(range.duration.seconds, 4, accuracy: 0.01)
        let frozen = try await ScreenFreezeAsset.applying([TimeRange(start: 1.5, end: 2.5)], to: asset)
        let generator = AVAssetImageGenerator(asset: frozen)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for (time, red) in [(0.5, true), (1.5, true), (2.9, true), (3.5, false)] {
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertGreaterThan(rgba[red ? 0 : 2], 180, "Wrong frame at \(time): \(rgba)")
        }
    }

    func testManualFreezeKeepsAudioAndReturnsToVideoAtRangeEnd() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await makeClip(at: directory.appendingPathComponent("red.mp4"), red: true)
        try await makeClip(at: directory.appendingPathComponent("blue.mp4"), red: false)
        let original = AVMutableComposition()
        let video = original.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        for (name, start) in [("red.mp4", 0.0), ("blue.mp4", 1.0)] {
            let asset = AVURLAsset(url: directory.appendingPathComponent(name))
            let track = try await asset.loadTracks(withMediaType: .video)[0]
            try video.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)),
                                      of: track, at: CMTime(seconds: start, preferredTimescale: 600))
        }
        let audioURL = directory.appendingPathComponent("audio.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        do {
            let file = try AVAudioFile(forWriting: audioURL, settings: format.settings)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 96000)!
            buffer.frameLength = 96000
            for i in 0..<96000 { buffer.floatChannelData![0][i] = 0.1 }
            try file.write(from: buffer)
        }
        let audioAsset = AVURLAsset(url: audioURL)
        let audio = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        let audioOutput = original.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try audioOutput.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)), of: audio, at: .zero)
        let frozen = try await ScreenFreezeAsset.applying([TimeRange(start: 0.5, end: 1.5)], to: original)
        let duration = try await frozen.load(.duration)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.001)
        let audioTracks = try await frozen.loadTracks(withMediaType: .audio)
        let audioRange = try await audioTracks[0].load(.timeRange)
        XCTAssertEqual(audioRange.duration.seconds, 2, accuracy: 0.001)
        let generator = AVAssetImageGenerator(asset: frozen)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        for (time, red) in [(0.25, true), (1.25, true), (1.75, false)] {
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertGreaterThan(rgba[red ? 0 : 2], 180, "Wrong frame at \(time)")
        }
        let reader = try AVAssetReader(asset: frozen)
        let output = AVAssetReaderTrackOutput(track: audioTracks[0], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples = 0
        while let buffer = output.copyNextSampleBuffer() { samples += CMSampleBufferGetNumSamples(buffer) }
        XCTAssertEqual(samples, 96000)
    }

    func testVideoReplacementChangesOnlySelectedPictureAndKeepsAudio() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await makeClip(at: directory.appendingPathComponent("red.mp4"), red: true)
        try await makeClip(at: directory.appendingPathComponent("blue.mp4"), red: false)
        let original = AVMutableComposition()
        let video = original.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        for (name, start) in [("red.mp4", 0.0), ("red.mp4", 1.0), ("blue.mp4", 2.0)] {
            let source = AVURLAsset(url: directory.appendingPathComponent(name))
            let track = try await source.loadTracks(withMediaType: .video)[0]
            try video.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 1, preferredTimescale: 600)), of: track,
                at: CMTime(seconds: start, preferredTimescale: 600))
        }
        try makeAudio(at: directory.appendingPathComponent("audio.wav"), seconds: 3, value: 0.1)
        let audioAsset = AVURLAsset(url: directory.appendingPathComponent("audio.wav"))
        let audio = try await audioAsset.loadTracks(withMediaType: .audio)[0]
        try original.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
            .insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 3, preferredTimescale: 600)), of: audio, at: .zero)
        let patched = try await TrackMediaEditAsset.applying([
            TrackMediaEdit(role: .screen, range: TimeRange(start: 0.5, end: 1.5), sourceStart: 2)
        ], role: .screen, to: original, projectURL: directory, duration: 3)
        let asset = try XCTUnwrap(patched)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        for (time, red) in [(0.25, true), (0.75, false), (1.25, false), (1.75, true)] {
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertGreaterThan(rgba[red ? 0 : 2], 180, "Wrong picture at \(time)")
        }
        let samples = try await audioSamples(asset)
        XCTAssertEqual(samples.count, 144000)
        for index in [12000, 36000, 60000, 84000, 120000] {
            XCTAssertEqual(samples[index], 0.1, accuracy: 0.001)
        }
    }

    func testVoiceReplacementAndSilencePreserveNeighbouringSoundAndDuration() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try makeAudio(at: directory.appendingPathComponent("old.wav"), seconds: 3, value: 0.1)
        try makeAudio(at: directory.appendingPathComponent("new.wav"), seconds: 1, value: 0.6)
        let original = AVURLAsset(url: directory.appendingPathComponent("old.wav"))
        let edited = try await TrackMediaEditAsset.applying([
            TrackMediaEdit(role: .microphone, range: TimeRange(start: 0.5, end: 1)),
            TrackMediaEdit(role: .microphone, range: TimeRange(start: 1, end: 2), sourceStart: 0, relativeFile: "new.wav")
        ], role: .microphone, to: original, projectURL: directory, duration: 3)
        let asset = try XCTUnwrap(edited)
        // Encode/decode the same asset handed to preview materialization and export.
        let encoded = directory.appendingPathComponent("mixed.m4a")
        let session = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A))
        try await session.exportCompatible(to: encoded, as: .m4a)
        let samples = try await audioSamples(AVURLAsset(url: encoded))
        XCTAssertEqual(Double(samples.count) / 48000, 3, accuracy: 0.02)
        for (time, expected) in [(0.25, Float(0.1)), (0.75, 0), (1.5, 0.6), (2.5, 0.1)] {
            let index = Int(time * 48000)
            let average = samples[index..<(index + 400)].reduce(0, +) / 400
            XCTAssertEqual(average, expected, accuracy: 0.04, "Wrong audio at \(time)")
        }
    }

    func testSilencingWholeTrackStillExportsAndVoiceCanBeAddedWithoutOriginalMic() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try makeAudio(at: directory.appendingPathComponent("old.wav"), seconds: 2, value: 0.1)
        for (name, original, edit) in [
            ("silent", AVURLAsset(url: directory.appendingPathComponent("old.wav")) as AVAsset?,
                TrackMediaEdit(role: .microphone, range: TimeRange(start: 0, end: 2))),
            ("added", nil, TrackMediaEdit(role: .microphone, range: TimeRange(start: 0.5, end: 1.5),
                sourceStart: 0, relativeFile: "old.wav"))
        ] {
            let patched = try await TrackMediaEditAsset.applying([edit], role: .microphone, to: original,
                projectURL: directory, duration: 2)
            let asset = try XCTUnwrap(patched)
            let encoded = directory.appendingPathComponent(name + ".m4a")
            let session = try XCTUnwrap(AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A))
            try await session.exportCompatible(to: encoded, as: .m4a)
            let result = AVURLAsset(url: encoded)
            let duration = try await result.load(.duration).seconds
            XCTAssertEqual(duration, 2, accuracy: 0.03)
        }
    }

    func testFinalExportUsesVideoAndVoiceEditsAtTheSameBoundaries() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await makeClip(at: directory.appendingPathComponent("screen.mp4"), red: true)
        try await makeClip(at: directory.appendingPathComponent("replacement.mp4"), red: false)
        try makeAudio(at: directory.appendingPathComponent("mic.wav"), seconds: 1, value: 0.1)
        try makeAudio(at: directory.appendingPathComponent("voice.wav"), seconds: 1, value: 0.6)
        var manifest = ProjectManifest.standard(duration: 1, width: 64, height: 64, fps: 30,
            hasCamera: false, hasMic: true, hasCursor: false, now: "now")
        manifest.micFile = "mic.wav"
        var state = EditState.initial(duration: 1, now: "now")
        state.trackMediaEdits = [
            TrackMediaEdit(role: .screen, range: TimeRange(start: 0.25, end: 0.75), sourceStart: 0, relativeFile: "replacement.mp4"),
            TrackMediaEdit(role: .microphone, range: TimeRange(start: 0.25, end: 0.75), sourceStart: 0, relativeFile: "voice.wav")]
        let output = directory.appendingPathComponent("final.mp4")
        try await Exporter().export(ExportRequest(projectURL: directory, state: state, manifest: manifest, outputURL: output), progress: { _ in })
        let result = AVURLAsset(url: output)
        let generator = AVAssetImageGenerator(asset: result)
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        for (time, red) in [(0.1, true), (0.5, false), (0.9, true)] {
            let (image, _) = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600))
            var rgba = [UInt8](repeating: 0, count: 4)
            rgba.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertGreaterThan(rgba[red ? 0 : 2], 170, "Wrong exported picture at \(time)")
        }
        let samples = try await audioSamples(result)
        XCTAssertEqual(Double(samples.count) / 48000, 1, accuracy: 0.03)
        for (time, expected) in [(0.1, Float(0.1)), (0.5, 0.6), (0.9, 0.1)] {
            let index = Int(time * 48000)
            XCTAssertEqual(samples[index..<(index + 300)].reduce(0, +) / 300, expected, accuracy: 0.04)
        }
    }

    func testPrivacyMatchesPreviewAndExportAcrossCutAndSpeed() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceURL = directory.appendingPathComponent("screen.mp4")
        try await makeClip(at: sourceURL, red: true)
        let manifest = ProjectManifest.standard(duration: 1, width: 64, height: 64, fps: 30,
            hasCamera: false, hasMic: false, hasCursor: false, now: "now")
        var state = EditState.initial(duration: 1, now: "now")
        state.segments = [EditSegment(id: "cut", start: 0.2, end: 1, speed: 2)]
        state.privacyRegions = [PrivacyRegion(x: 0, y: 0, width: 0.5, height: 0.5,
                                               mode: .solid, start: 0.3, end: 0.7)]
        let asset = AVURLAsset(url: sourceURL)
        let preview = AVAssetImageGenerator(asset: asset)
        preview.videoComposition = PrivacyRenderer.composition(asset: asset, regions: state.privacyRegions!, leadIn: 0)
        preview.requestedTimeToleranceBefore = .zero; preview.requestedTimeToleranceAfter = .zero
        let output = directory.appendingPathComponent("privacy.mp4")
        try await Exporter().export(ExportRequest(projectURL: directory, state: state, manifest: manifest, outputURL: output), progress: { _ in })
        let exported = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        exported.requestedTimeToleranceBefore = .zero; exported.requestedTimeToleranceAfter = .zero
        let context = CIContext()
        for edited in [0.0, 0.1, 0.2, 0.3] {
            let sourceTime = 0.2 + edited * 2
            let expectedMasked = sourceTime >= 0.3 && sourceTime < 0.7
            for (generator, time) in [(preview, sourceTime), (exported, edited)] {
                let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
                let ci = CIImage(cgImage: image)
                for (x, masked) in [(0.2, expectedMasked), (0.8, false)] {
                    var bytes = [UInt8](repeating: 0, count: 4)
                    context.render(ci, toBitmap: &bytes, rowBytes: 4,
                        bounds: CGRect(x: Int(Double(image.width) * x), y: Int(Double(image.height) * 0.8), width: 1, height: 1),
                        format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                    if masked { XCTAssertLessThan(bytes[0], 30, "Unprotected frame at \(time)") }
                    else { XCTAssertGreaterThan(bytes[0], 180, "Unexpected mask at \(time)") }
                }
            }
        }
    }

    private func makeAudio(at url: URL, seconds: Double, value: Float) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let count = AVAudioFrameCount(seconds * 48000)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        for i in 0..<Int(count) { buffer.floatChannelData![0][i] = value }
        try file.write(from: buffer)
    }

    private func audioSamples(_ asset: AVAsset) async throws -> [Float] {
        let track = try await asset.loadTracks(withMediaType: .audio)[0]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
        reader.add(output); XCTAssertTrue(reader.startReading())
        var result = [Float]()
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            let length = CMBlockBufferGetDataLength(block)
            var values = [Float](repeating: 0, count: length / 4)
            values.withUnsafeMutableBytes { bytes in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
            }
            result.append(contentsOf: values)
        }
        XCTAssertEqual(reader.status, .completed)
        return result
    }

    private func makeClip(at url: URL, red: Bool) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for index in 0..<30 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var optional: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &optional)
            let buffer = try XCTUnwrap(optional)
            CVPixelBufferLockBaseAddress(buffer, [])
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<64 { for x in 0..<64 {
                let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
                base[offset] = red ? 0 : 255; base[offset + 1] = 0
                base[offset + 2] = red ? 255 : 0; base[offset + 3] = 255
            } }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
