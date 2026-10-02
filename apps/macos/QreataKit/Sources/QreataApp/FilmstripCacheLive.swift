import AVFoundation
import AppKit

/// Generates and caches the timeline filmstrip's thumbnail images from the screen
/// recording. Not unit-tested — thin `AVAssetImageGenerator` plumbing exercised visually
/// (Task 9's manual smoke test / the offscreen-render verification); excluded from the
/// coverage gate like `PlayerController`. All the *math* deciding which time/size to
/// request lives in `FilmstripPlan`, which is pure and fully tested.
///
/// One instance is owned per `TimelineView` (see `SegmentLane`) and shared across every
/// segment's filmstrip strip, so a thumbnail already generated for one on-screen frame
/// isn't regenerated when a resize or segment edit reflows the strips but leaves that
/// exact `(time, size)` pair on screen.
@MainActor
public final class FilmstripCacheLive: ObservableObject {
    /// Rounds `fileTime` to the nearest 0.1s before using it as a cache key — thumbnail
    /// slots shift by fractions of a second across resizes/segment edits, and frames that
    /// close together are visually indistinguishable, so this turns near-duplicate
    /// requests (and their `AVAssetImageGenerator` calls) into cache hits instead of
    /// silently regenerating a near-identical image every time.
    private static let timeQuantum = 0.1

    private struct CacheKey: Hashable {
        let time: Double
        let width: Int
        let height: Int
    }

    private var cache: [CacheKey: NSImage] = [:]
    /// In-flight generation tasks, keyed the same way as `cache` — de-duplicates concurrent
    /// requests for the same `(time, size)` (common right after a resize, when several
    /// slots' `.task` modifiers fire in the same runloop turn before any completes).
    private var inFlight: [CacheKey: Task<NSImage?, Never>] = [:]
    private var generator: AVAssetImageGenerator?
    private var generatorAssetIdentity: ObjectIdentifier?
    private var generatorCompositionIdentity: ObjectIdentifier?

    public init() {}

    /// Returns a cached thumbnail immediately if present, otherwise kicks off (or joins) an
    /// async generation and returns `nil` — the caller (`FilmstripThumbnailView`) re-reads
    /// via `image(forTime:size:)` once `request` resolves, typically from a `.task` that
    /// awaits it directly instead of polling.
    public func cachedImage(forAsset asset: AVAsset, forTime time: Double, size: CGSize, composition: AVVideoComposition? = nil) -> NSImage? {
        _ = generator(for: asset, composition: composition)
        return cache[key(time: time, size: size)]
    }

    /// Awaits the thumbnail for `time`/`size` on `asset`, generating and caching it (or
    /// joining an identical in-flight request) if it isn't cached yet. Safe to call
    /// redundantly — e.g. from every `FilmstripThumbnailView.task` — since identical keys
    /// share one underlying `AVAssetImageGenerator.image(at:)` call.
    public func image(forAsset asset: AVAsset, time: Double, size: CGSize, composition: AVVideoComposition? = nil) async -> NSImage? {
        let generator = generator(for: asset, composition: composition)
        let identity = ObjectIdentifier(asset)
        let compositionIdentity = composition.map(ObjectIdentifier.init)
        let key = key(time: time, size: size)
        if let cached = cache[key] { return cached }
        if let existing = inFlight[key] { return await existing.value }

        let task = Task<NSImage?, Never> { [weak self] in
            let cmTime = CMTime(seconds: time, preferredTimescale: 600)
            let image: NSImage?
            do {
                let cgImage = try await generator.image(at: cmTime).image
                image = NSImage(cgImage: cgImage, size: size)
            } catch {
                image = nil
            }
            if self?.generatorAssetIdentity == identity, self?.generatorCompositionIdentity == compositionIdentity { self?.store(image, for: key) }
            return image
        }
        inFlight[key] = task
        return await task.value
    }

    private func store(_ image: NSImage?, for key: CacheKey) {
        if let image { cache[key] = image }
        inFlight[key] = nil
    }

    private func key(time: Double, size: CGSize) -> CacheKey {
        let quantizedTime = generatorCompositionIdentity == nil ? (time / Self.timeQuantum).rounded() * Self.timeQuantum : time
        return CacheKey(time: quantizedTime, width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    /// Reuses one `AVAssetImageGenerator` for the lifetime of a given `asset` (identity-
    /// compared, since a new `PlayerController`/project load hands this cache a new asset)
    /// rather than creating one per request — generators are non-trivial to spin up and
    /// this cache already de-duplicates the requests that would otherwise each need one.
    private func generator(for asset: AVAsset, composition: AVVideoComposition?) -> AVAssetImageGenerator {
        let identity = ObjectIdentifier(asset)
        if let generator, generatorAssetIdentity == identity, generatorCompositionIdentity == composition.map(ObjectIdentifier.init) {
            return generator
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.videoComposition = composition
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        self.generator = generator
        self.generatorAssetIdentity = identity
        self.generatorCompositionIdentity = composition.map(ObjectIdentifier.init)
        cache.removeAll()
        inFlight.removeAll()
        return generator
    }
}
