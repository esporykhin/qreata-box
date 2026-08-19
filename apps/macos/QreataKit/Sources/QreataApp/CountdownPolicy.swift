/// Pure computation of the countdown digits shown before recording starts. Kept separate
/// from `TellaLauncherView` so the tick sequence itself is unit-testable without driving
/// SwiftUI state or `Task.sleep`.
public struct CountdownPolicy {
    /// Descending tick sequence for a countdown of `forSeconds` seconds — e.g. `3` produces
    /// `[3, 2, 1]`. Zero or negative input means "no countdown", so it produces `[]`.
    public static func ticks(forSeconds seconds: Int) -> [Int] {
        guard seconds > 0 else { return [] }
        return Array(stride(from: seconds, through: 1, by: -1))
    }
}
