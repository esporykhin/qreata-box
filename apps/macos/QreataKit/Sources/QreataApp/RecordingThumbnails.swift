import AVFoundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Frame-grab thumbnails for the library grid, cached on disk inside each recording's own
/// `.qreataproj` package. The cache is a plain sibling file next to `screen.mp4`/
/// `project.json`, not a separate app-support directory: it travels with the package if the
/// user copies or moves it, and needs no cleanup bookkeeping when a recording is deleted.
public enum RecordingThumbnails {
    /// `<projectURL>/thumbnail.jpg` — where a project's cached thumbnail lives, whether or
    /// not it has been generated yet.
    public static func cacheURL(for projectURL: URL) -> URL {
        projectURL.appendingPathComponent("thumbnail.jpg")
    }

    /// Reads the on-disk cache for `projectURL`, if present and decodable. Returns `nil`
    /// (not a throw) for "no cache yet" and for a corrupt cache file alike — either way the
    /// caller's answer is the same: fall back to `generate(for:)` or a placeholder.
    public static func cachedImage(for projectURL: URL) -> CGImage? {
        let url = cacheURL(for: projectURL)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Returns the cached thumbnail for `projectURL` if one exists; otherwise extracts the
    /// first readable frame of `screen.mp4`, caches it as JPEG, and returns it. Returns
    /// `nil` when the package has no readable video (missing file, empty/corrupt media) —
    /// the caller shows a placeholder in that case rather than treating it as an error.
    ///
    /// Not main-actor-bound: callers extracting thumbnails for a whole library grid can run
    /// many of these concurrently off the main thread.
    public static func generate(for projectURL: URL) async -> CGImage? {
        if let cached = cachedImage(for: projectURL) {
            return cached
        }

        let videoURL = projectURL.appendingPathComponent("screen.mp4")
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = .positiveInfinity
        generator.requestedTimeToleranceAfter = .positiveInfinity

        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        guard let image = try? await generator.image(at: time).image else { return nil }

        try? writeCache(image, for: projectURL)
        return image
    }

    /// Encodes `image` as JPEG (quality 0.8) and writes it to `cacheURL(for:)`. Internal
    /// (not private) so tests can seed the cache directly without going through a real
    /// video asset.
    static func writeCache(_ image: CGImage, for projectURL: URL) throws {
        let url = cacheURL(for: projectURL)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.8]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
