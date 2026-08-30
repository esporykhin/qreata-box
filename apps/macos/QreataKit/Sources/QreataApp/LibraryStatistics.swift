import Foundation

/// Aggregate library data kept independent of SwiftUI so dashboard math and selection
/// behavior stay cheap to test and reusable by future dashboard widgets.
public struct LibraryStatistics: Equatable {
    public let recordingCount: Int
    public let totalSizeBytes: Int64
    public let totalDurationSeconds: Double

    public init(recordingCount: Int, totalSizeBytes: Int64, totalDurationSeconds: Double) {
        self.recordingCount = recordingCount
        self.totalSizeBytes = totalSizeBytes
        self.totalDurationSeconds = totalDurationSeconds
    }
}
