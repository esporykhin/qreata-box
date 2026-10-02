import CoreGraphics
import EditModel

/// Called on the capture output queue. nil means the element state could not be
/// verified: retain the last protected frame instead of writing uncertain pixels.
public protocol ScreenElementPrivacyProviding: AnyObject, Sendable {
    func regions(in captureFrame: CGRect, target: CaptureTarget?) -> [PrivacyRegion]?
}
