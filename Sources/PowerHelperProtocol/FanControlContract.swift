import Foundation

public enum FanControlContract {
    public static let automatic = -1

    /// Use only RPMs that are within every fan's reported range.
    public static func commonRange(_ limits: [(minimum: Double, maximum: Double)]) -> ClosedRange<Int>? {
        guard let minimum = limits.map(\.minimum).max(), let maximum = limits.map(\.maximum).min(),
              limits.allSatisfy({
            $0.minimum.isFinite && $0.maximum.isFinite && $0.minimum >= 0
                && $0.maximum <= 30_000 && $0.minimum < $0.maximum
        }) else { return nil }
        let lower = max(1, Int(minimum.rounded(.up)))
        let upper = Int(maximum.rounded(.down))
        return lower < upper ? lower...upper : nil
    }
}

public enum FanControlFailure: String, Error, Sendable {
    case unavailable, invalidTarget, busy, systemControl, writeFailed, restoreFailed
}
