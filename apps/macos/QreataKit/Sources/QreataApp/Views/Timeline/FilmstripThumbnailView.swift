import AVFoundation
import SwiftUI

/// One filmstrip thumbnail: a placeholder fill until its image resolves, then the
/// generated frame. Debounces its own generation request — `.task(id:)` cancels and
/// restarts whenever `plan` changes (a new `fileTime`/`size`, e.g. from a resize
/// reflowing the strip), and the `Task.sleep` before actually asking the cache means a
/// burst of reflows during a live window-resize drag only ever fires the *last* one:
/// every earlier attempt gets cancelled by SwiftUI mid-sleep before it reaches
/// `FilmstripCacheLive.image(forAsset:time:size:)`.
struct FilmstripThumbnailView: View {
    let asset: AVAsset
    let plan: FilmstripPlan.Thumbnail
    let size: CGSize
    @ObservedObject var cache: FilmstripCacheLive

    /// How long a reflow must go quiet before its thumbnail request actually fires.
    private static let debounce: Duration = .milliseconds(120)

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Theme.hairline.opacity(0.4)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: plan.width, height: size.height)
        .clipped()
        .task(id: TaskID(time: plan.fileTime, width: size.width, height: size.height)) {
            image = cache.cachedImage(forTime: plan.fileTime, size: size)
            guard image == nil else { return }
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            image = await cache.image(forAsset: asset, time: plan.fileTime, size: size)
        }
    }

    private struct TaskID: Equatable {
        let time: Double
        let width: CGFloat
        let height: CGFloat
    }
}
