import Foundation

@MainActor
final class InactiveVolumeMonitor: VolumeMonitoring {
    let updates = AsyncStream<VolumeStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}

@MainActor
final class InactiveBrightnessMonitor: BrightnessMonitoring {
    let updates = AsyncStream<BrightnessStatus> { $0.finish() }
    func start() {}
    func stop() {}
    func refresh() {}
    func recover() {}
}
