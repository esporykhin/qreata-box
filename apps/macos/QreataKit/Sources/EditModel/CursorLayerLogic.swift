public enum CursorLayerLogic {
    /// Size range the "Курсор" panel's slider (and any programmatic caller) is clamped
    /// to — matches `RecordingSession`-era conventions (`CameraLayerLogic.clamp`) of
    /// keeping the clamp bounds as named constants rather than magic numbers scattered
    /// across call sites.
    public static let sizeRange: ClosedRange<Double> = 0.5...2.5

    public static func clamp(_ layer: CursorLayer) -> CursorLayer {
        var out = layer
        out.size = min(sizeRange.upperBound, max(sizeRange.lowerBound, layer.size))
        return out
    }

    /// `EditState.cursorLayer == nil` means "never customized" — by an old project
    /// (recorded before this feature existed, though `cursor.json` itself has always been
    /// written) or a new one nobody has opened the "Курсор" card of yet. Both cases show
    /// the cursor BY DEFAULT (opt-out, not opt-in) — `CursorLayer()`'s own default
    /// (`enabled: true`) already encodes that; this just makes the "nil falls back to the
    /// default instance" mapping an explicit, shared, tested one spot instead of every
    /// caller re-deriving it with `?? CursorLayer()`.
    public static func effective(_ layer: CursorLayer?) -> CursorLayer {
        layer ?? CursorLayer()
    }
}
