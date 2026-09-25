import RenderEngine
import SwiftUI

/// Change the gradient's color axis, keeping the canvas fixed. Core Image uses
/// bottom-left coordinates; SwiftUI uses top-left coordinates.
struct GradientBackgroundView: View {
    let from: String
    let to: String
    let angle: Double

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let height = max(1, proxy.size.height)
            let points = BackgroundSpec.gradientEndpoints(angleDegrees: angle, width: width, height: height)
            LinearGradient(colors: [Color(hex: from), Color(hex: to)],
                startPoint: UnitPoint(x: points.start.x / width, y: 1 - points.start.y / height),
                endPoint: UnitPoint(x: points.end.x / width, y: 1 - points.end.y / height))
        }
    }
}
