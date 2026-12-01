import Foundation

/// Which system-monitor detail page is open. Used by the router, the sampler's
/// per-route demand and the shared history chart.
enum HardwareDetailKind: String, CaseIterable, Hashable, Sendable, Identifiable {
    case cpu
    case gpu
    case memory
    case network
    case disk
    case fan

    var id: String { rawValue }

    var processorUsageMetric: HardwareMetricID? {
        switch self {
        case .cpu: return .cpuUsage
        case .gpu: return .gpuUsage
        default: return nil
        }
    }
}
