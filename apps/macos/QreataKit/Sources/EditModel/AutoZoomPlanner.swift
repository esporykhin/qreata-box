import Foundation

/// Plans non-overlapping zoom regions for groups of recorded mouse-down events.
public enum AutoZoomPlanner {
    public static let defaultIDPrefix = "auto-zoom"

    public struct Settings: Equatable {
        public var duration: Double
        public var leadIn: Double
        public var nearbyClickThreshold: Double
        public var idPrefix: String

        public init(duration: Double = 2,
                    leadIn: Double = 0.25,
                    nearbyClickThreshold: Double = 0.6,
                    idPrefix: String = AutoZoomPlanner.defaultIDPrefix) {
            self.duration = duration
            self.leadIn = leadIn
            self.nearbyClickThreshold = nearbyClickThreshold
            self.idPrefix = idPrefix
        }
    }

    /// Automatic regions are deliberately recognizable so disabling the feature removes
    /// only its own output and never touches hand-authored zooms.
    public static func isAutomaticallyGenerated(_ region: ZoomRegion,
                                                idPrefix: String = defaultIDPrefix) -> Bool {
        region.id.hasPrefix("\(idPrefix)-")
    }

    /// Returns `existingRegions` plus one region for every placeable click group.
    ///
    /// Regions are never moved or changed. A planned region must fit in `interval`,
    /// cover every click in its group, and touch neither an existing nor a newly
    /// planned region. IDs are stable: `"<prefix>-<zero-based group index>"`.
    public static func plan(timeline: CursorTimeline,
                            in interval: TimeRange,
                            sourceDuration: Double,
                            existingRegions: [ZoomRegion] = [],
                            settings: Settings = Settings()) -> [ZoomRegion] {
        guard let bounds = validBounds(interval: interval, sourceDuration: sourceDuration),
              isValidLayout(existingRegions) else {
            return existingRegions
        }

        let configuration = Configuration(settings: settings)
        let groups = groupedClicks(in: timeline, bounds: bounds, threshold: configuration.nearbyClickThreshold)
        guard !groups.isEmpty else { return existingRegions }

        return add(groups, to: existingRegions, bounds: bounds, configuration: configuration)
    }

    private struct Configuration {
        let duration: Double
        let leadIn: Double
        let nearbyClickThreshold: Double
        let idPrefix: String

        init(settings: Settings) {
            duration = Self.finite(settings.duration, minimum: Timeline.minSegmentLength, fallback: 2)
            leadIn = Self.finite(settings.leadIn, minimum: 0, fallback: 0)
            nearbyClickThreshold = Self.finite(settings.nearbyClickThreshold, minimum: 0, fallback: 0)
            idPrefix = settings.idPrefix.isEmpty ? AutoZoomPlanner.defaultIDPrefix : settings.idPrefix
        }

        private static func finite(_ value: Double, minimum: Double, fallback: Double) -> Double {
            value.isFinite ? max(minimum, value) : fallback
        }
    }

    private struct Click: Equatable {
        let time: Double
        let x: Double
        let y: Double

        init?(_ event: CursorEvent) {
            guard event.t.isFinite, event.x.isFinite, event.y.isFinite else { return nil }
            time = event.t
            x = min(1, max(0, event.x))
            y = min(1, max(0, event.y))
        }

        static func precedes(_ lhs: Click, _ rhs: Click) -> Bool {
            if lhs.time != rhs.time { return lhs.time < rhs.time }
            if lhs.x != rhs.x { return lhs.x < rhs.x }
            return lhs.y < rhs.y
        }
    }

    private struct ClickGroup {
        let first: Click
        var last: Click

        mutating func append(_ click: Click) {
            last = click
        }
    }

    private static func validBounds(interval: TimeRange, sourceDuration: Double) -> TimeRange? {
        guard sourceDuration.isFinite, interval.start.isFinite, interval.end.isFinite else { return nil }
        let duration = max(0, sourceDuration)
        let start = min(duration, max(0, interval.start))
        let end = min(duration, max(0, interval.end))
        guard end - start >= Timeline.minSegmentLength else { return nil }
        return TimeRange(start: start, end: end)
    }

    private static func groupedClicks(in timeline: CursorTimeline,
                                      bounds: TimeRange,
                                      threshold: Double) -> [ClickGroup] {
        let clicks = timeline.clicks(in: bounds)
            .compactMap(Click.init)
            .sorted(by: Click.precedes)
        guard let first = clicks.first else { return [] }

        return clicks.dropFirst().reduce(into: [ClickGroup(first: first, last: first)]) { groups, click in
            if click.time - groups[groups.count - 1].last.time <= threshold {
                groups[groups.count - 1].append(click)
            } else {
                groups.append(ClickGroup(first: click, last: click))
            }
        }
    }

    private static func add(_ groups: [ClickGroup],
                            to existingRegions: [ZoomRegion],
                            bounds: TimeRange,
                            configuration: Configuration) -> [ZoomRegion] {
        var regions = existingRegions
        var usedIDs = Set(existingRegions.map(\.id))

        for (index, group) in groups.enumerated() {
            let id = "\(configuration.idPrefix)-\(index)"
            guard !usedIDs.contains(id),
                  let region = region(for: group, id: id, bounds: bounds,
                                      occupiedRegions: regions, configuration: configuration) else {
                continue
            }
            regions.append(region)
            usedIDs.insert(id)
        }

        return regions.sorted(by: regionPrecedes)
    }

    private static func region(for group: ClickGroup,
                               id: String,
                               bounds: TimeRange,
                               occupiedRegions: [ZoomRegion],
                               configuration: Configuration) -> ZoomRegion? {
        let duration = requiredDuration(for: group, bounds: bounds, configuration: configuration)
        let feasibleStarts = startsCovering(group, duration: duration, bounds: bounds)
        let preferredStart = min(bounds.end - duration, max(bounds.start, group.first.time - configuration.leadIn))
        guard let start = nearestFreeStart(to: preferredStart, duration: duration,
                                           allowedStarts: feasibleStarts, bounds: bounds,
                                           occupiedRegions: occupiedRegions) else {
            return nil
        }

        return ZoomRegion(id: id, startTime: start, endTime: start + duration, zoom: 2,
                          x: group.last.x * 100, y: group.last.y * 100,
                          easeIn: 0.5, easeOut: 0.5)
    }

    private static func requiredDuration(for group: ClickGroup,
                                         bounds: TimeRange,
                                         configuration: Configuration) -> Double {
        let groupDuration = group.last.time - group.first.time + configuration.leadIn * 2
        return min(bounds.end - bounds.start,
                   max(Timeline.minSegmentLength, configuration.duration, groupDuration))
    }

    private static func startsCovering(_ group: ClickGroup,
                                       duration: Double,
                                       bounds: TimeRange) -> TimeRange {
        TimeRange(start: max(bounds.start, group.last.time - duration),
                  end: min(bounds.end - duration, group.first.time))
    }

    private static func nearestFreeStart(to preferredStart: Double,
                                         duration: Double,
                                         allowedStarts: TimeRange,
                                         bounds: TimeRange,
                                         occupiedRegions: [ZoomRegion]) -> Double? {
        guard allowedStarts.end >= allowedStarts.start else { return nil }

        return freeStartRanges(duration: duration, bounds: bounds, occupiedRegions: occupiedRegions)
            .compactMap { intersection(of: $0, and: allowedStarts) }
            .map { min($0.end, max($0.start, preferredStart)) }
            .min { lhs, rhs in
                let leftDistance = abs(lhs - preferredStart)
                let rightDistance = abs(rhs - preferredStart)
                return leftDistance == rightDistance ? lhs < rhs : leftDistance < rightDistance
            }
    }

    private static func freeStartRanges(duration: Double,
                                        bounds: TimeRange,
                                        occupiedRegions: [ZoomRegion]) -> [TimeRange] {
        let occupied = occupiedRegions
            .map { TimeRange(start: max(bounds.start, $0.startTime), end: min(bounds.end, $0.endTime)) }
            .filter { $0.end > $0.start }
            .sorted { $0.start < $1.start }
        var ranges: [TimeRange] = []
        var cursor = bounds.start

        for region in occupied {
            appendFreeStartRange(from: cursor, to: region.start, duration: duration, into: &ranges)
            cursor = max(cursor, region.end)
        }
        appendFreeStartRange(from: cursor, to: bounds.end, duration: duration, into: &ranges)
        return ranges
    }

    private static func appendFreeStartRange(from start: Double,
                                             to end: Double,
                                             duration: Double,
                                             into ranges: inout [TimeRange]) {
        guard end - start >= duration else { return }
        ranges.append(TimeRange(start: start, end: end - duration))
    }

    private static func intersection(of lhs: TimeRange, and rhs: TimeRange) -> TimeRange? {
        let start = max(lhs.start, rhs.start)
        let end = min(lhs.end, rhs.end)
        return end >= start ? TimeRange(start: start, end: end) : nil
    }

    private static func isValidLayout(_ regions: [ZoomRegion]) -> Bool {
        guard regions.allSatisfy({ isValidRegion($0) }),
              Set(regions.map(\.id)).count == regions.count else {
            return false
        }

        let sorted = regions.sorted(by: regionPrecedes)

        return zip(sorted, sorted.dropFirst()).allSatisfy { current, next in
            current.endTime <= next.startTime
        }
    }

    private static func isValidRegion(_ region: ZoomRegion) -> Bool {
        region.startTime.isFinite && region.endTime.isFinite &&
            region.endTime - region.startTime >= Timeline.minSegmentLength
    }

    private static func regionPrecedes(_ lhs: ZoomRegion, _ rhs: ZoomRegion) -> Bool {
        if lhs.startTime != rhs.startTime { return lhs.startTime < rhs.startTime }
        if lhs.endTime != rhs.endTime { return lhs.endTime < rhs.endTime }
        return lhs.id < rhs.id
    }
}
