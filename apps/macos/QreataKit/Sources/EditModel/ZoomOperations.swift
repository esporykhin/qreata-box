import Foundation

public enum ZoomOperations {
    public static func add(_ regions: [ZoomRegion], startTime: Double, endTime: Double,
                           x: Double, y: Double, id: String) -> [ZoomRegion]? {
        let region = clamp(ZoomRegion(id: id, startTime: startTime, endTime: endTime,
                                      zoom: 2.0, x: x, y: y, easeIn: 0.5, easeOut: 0.5))
        let out = (regions + [region]).sorted { $0.startTime < $1.startTime }
        return isValid(out) ? out : nil
    }

    public static func update(_ regions: [ZoomRegion], id: String,
                              mutate: (inout ZoomRegion) -> Void) -> [ZoomRegion]? {
        guard let idx = regions.firstIndex(where: { $0.id == id }) else { return nil }
        var out = regions
        mutate(&out[idx])
        out[idx] = clamp(out[idx])
        out.sort { $0.startTime < $1.startTime }
        return isValid(out) ? out : nil
    }

    public static func remove(_ regions: [ZoomRegion], id: String) -> [ZoomRegion] {
        regions.filter { $0.id != id }
    }

    public static func clamp(_ r: ZoomRegion) -> ZoomRegion {
        var out = r
        out.zoom = min(4.0, max(1.2, r.zoom))
        out.x = min(100, max(0, r.x))
        out.y = min(100, max(0, r.y))
        out.easeIn = min(1, max(0, r.easeIn))
        out.easeOut = min(1, max(0, r.easeOut))
        return out
    }

    static func isValid(_ sorted: [ZoomRegion]) -> Bool {
        for (i, r) in sorted.enumerated() {
            if r.endTime - r.startTime < Timeline.minSegmentLength { return false }
            if i > 0 && r.startTime < sorted[i - 1].endTime { return false }
        }
        return true
    }
}
