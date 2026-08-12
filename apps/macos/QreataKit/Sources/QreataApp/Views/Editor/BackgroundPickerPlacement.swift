import Foundation
import CoreGraphics

/// Pure placement math for the camera bubble's background-picker panel (Defect: "выбор
/// фона/блюра где-то хуй пойми где появляется при выборе из кружочка" — the picker used
/// to anchor unconditionally above the bubble with no regard for whether that side
/// actually had room, so on a bubble dragged near the top of the screen the picker could
/// land clipped against — or entirely past — the screen edge).
///
/// Deliberately AppKit-free (`CGRect`/`CGSize`/`CGPoint` only, no `NSPanel`/`NSScreen`) so
/// it's unit-testable head-on, including every edge-of-screen case, without booting a
/// real window server. All rects/points are in AppKit SCREEN coordinates — origin at the
/// bottom-left, y increasing upward — the same space `NSWindow.frame` and
/// `NSScreen.visibleFrame` already report, so a caller passes those straight through
/// with no conversion.
enum BackgroundPickerPlacement {
    /// Gap between the picker and whichever edge of the bubble it's anchored to.
    static let gap: CGFloat = 8
    /// Minimum distance kept between the picker and the screen's own edge.
    static let edgeInset: CGFloat = 8

    /// Where to place the picker: directly adjacent to `bubbleFrame` — above, below,
    /// left, or right, in that preference order, whichever is the first side with
    /// enough room in `screenVisibleFrame` — then clamped fully on-screen regardless of
    /// which side was chosen (a side can have SOME room without having enough for the
    /// picker to sit flush against the bubble's opposite edge too).
    static func origin(bubbleFrame: CGRect, pickerSize: CGSize, screenVisibleFrame: CGRect) -> CGPoint {
        // Above: the bubble's usual resting spot is bottom-right of the screen, so
        // "above" is almost always the side with the most room — tried first.
        if bubbleFrame.maxY + gap + pickerSize.height <= screenVisibleFrame.maxY {
            return clamp(CGPoint(x: bubbleFrame.minX, y: bubbleFrame.maxY + gap), pickerSize, screenVisibleFrame)
        }
        // Below.
        if bubbleFrame.minY - gap - pickerSize.height >= screenVisibleFrame.minY {
            return clamp(CGPoint(x: bubbleFrame.minX, y: bubbleFrame.minY - gap - pickerSize.height), pickerSize, screenVisibleFrame)
        }
        // Left.
        if bubbleFrame.minX - gap - pickerSize.width >= screenVisibleFrame.minX {
            return clamp(CGPoint(x: bubbleFrame.minX - gap - pickerSize.width, y: bubbleFrame.minY), pickerSize, screenVisibleFrame)
        }
        // Right.
        if bubbleFrame.maxX + gap + pickerSize.width <= screenVisibleFrame.maxX {
            return clamp(CGPoint(x: bubbleFrame.maxX + gap, y: bubbleFrame.minY), pickerSize, screenVisibleFrame)
        }
        // Nothing fits cleanly (picker larger than the screen along some axis, or the
        // bubble frame is degenerate) — fall back to "above" and let clamping do the
        // best it can; still guaranteed on-screen.
        return clamp(CGPoint(x: bubbleFrame.minX, y: bubbleFrame.maxY + gap), pickerSize, screenVisibleFrame)
    }

    /// Pins `origin` so a `pickerSize`-sized rect placed there stays fully within
    /// `screen`, inset by `edgeInset`. When the picker is wider/taller than the screen
    /// itself (so `max < min`), pins to the low edge rather than producing a negative
    /// span — the picker will still overflow off one edge in that degenerate case, but
    /// never gets pushed further off-screen than `edgeInset`.
    private static func clamp(_ origin: CGPoint, _ pickerSize: CGSize, _ screen: CGRect) -> CGPoint {
        var result = origin
        let minX = screen.minX + edgeInset
        let maxX = screen.maxX - pickerSize.width - edgeInset
        result.x = maxX >= minX ? min(max(result.x, minX), maxX) : minX
        let minY = screen.minY + edgeInset
        let maxY = screen.maxY - pickerSize.height - edgeInset
        result.y = maxY >= minY ? min(max(result.y, minY), maxY) : minY
        return result
    }
}
