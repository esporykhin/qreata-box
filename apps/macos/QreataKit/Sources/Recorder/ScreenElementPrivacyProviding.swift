import CoreGraphics
import EditModel
import MediaEffects

/// Called on the capture output queue. nil means the element state could not be
/// verified: retain the last protected frame instead of writing uncertain pixels.
public protocol ScreenElementPrivacyProviding: AnyObject, Sendable {
    func regions(in captureFrame: CGRect, target: CaptureTarget?) -> [PrivacyRegion]?
}

/// Source of the recording-time tools' drawings and fixed blur areas. `annotationRevision`
/// is read on the capture output queue for every frame and idle callback, so it must be
/// cheap; the snapshot is requested only after the revision moves.
public protocol ScreenAnnotationProviding: AnyObject, Sendable {
    var annotationRevision: Int { get }
    /// `captureFrame` is the captured rectangle in top-left desktop coordinates.
    func annotationSnapshot(in captureFrame: CGRect) -> ScreenAnnotationSnapshot
}
