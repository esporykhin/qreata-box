public enum CameraLayerLogic {
    public static func isVisible(_ layer: CameraLayer?, atSource t: Double) -> Bool {
        guard let layer, layer.enabled else { return false }
        return !layer.hiddenRanges.contains { t >= $0.start && t <= $0.end }
    }

    public static func clamp(_ layer: CameraLayer) -> CameraLayer {
        var out = layer
        out.x = min(100, max(0, layer.x))
        out.y = min(100, max(0, layer.y))
        out.size = min(50, max(5, layer.size))
        out.aspectRatio = min(2, max(0.5, layer.aspectRatio))
        out.columnWidth = min(45, max(20, layer.columnWidth))
        out.layoutOverrides = layer.layoutOverrides.map { override in
            var value = override
            value.range.start = max(0, value.range.start)
            value.range.end = max(value.range.start, value.range.end)
            value.x = min(100, max(0, value.x))
            value.y = min(100, max(0, value.y))
            value.size = min(50, max(5, value.size))
            value.aspectRatio = min(2, max(0.5, value.aspectRatio))
            value.columnWidth = min(45, max(20, value.columnWidth))
            return value
        }
        return out
    }

    public static func override(atSource t: Double, in layer: CameraLayer) -> CameraLayoutOverride? {
        layer.layoutOverrides.last { t >= $0.range.start && t <= $0.range.end }
    }

    public static func toggleHidden(_ layer: CameraLayer, range: TimeRange) -> CameraLayer {
        var out = layer
        let overlapping = layer.hiddenRanges.filter { $0.start <= range.end && range.start <= $0.end }
        if overlapping.isEmpty {
            out.hiddenRanges = (layer.hiddenRanges + [range]).sorted { $0.start < $1.start }
        } else {
            out.hiddenRanges = layer.hiddenRanges.filter { r in !overlapping.contains(r) }
        }
        return out
    }
}
