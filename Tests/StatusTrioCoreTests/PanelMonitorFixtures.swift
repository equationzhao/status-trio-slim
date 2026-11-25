// Adapted from Status Trio panel tests for Status Trio Slim.
import Foundation
@testable import StatusTrioCore

@MainActor
final class PanelBatteryMonitor: BatteryMonitoring {
    private let pair = AsyncStream<BatteryStatus>.makeStream()
    var updates: AsyncStream<BatteryStatus> { pair.stream }
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
    func refresh() {}
    func recover() {}
    func send(_ status: BatteryStatus) { pair.continuation.yield(status) }
}

@MainActor
final class PanelWiFiMonitor: WiFiMonitoring {
    private let pair = AsyncStream<WiFiStatus>.makeStream()
    var updates: AsyncStream<WiFiStatus> { pair.stream }
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
    func refresh() {}
    func recover() {}
    func requestNameAccess() -> WiFiNameAccessRequestResult { .notNeeded }
    func send(_ status: WiFiStatus) { pair.continuation.yield(status) }
}

@MainActor
final class PanelVolumeMonitor: VolumeMonitoring {
    private let pair = AsyncStream<VolumeStatus>.makeStream()
    var updates: AsyncStream<VolumeStatus> { pair.stream }
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
    func refresh() {}
    func recover() {}
    func send(_ status: VolumeStatus) { pair.continuation.yield(status) }
}
