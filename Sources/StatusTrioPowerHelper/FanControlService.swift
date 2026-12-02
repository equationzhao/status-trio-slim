import Foundation
import PowerHelperProtocol

/// Records only keys the helper may need to restore after an unexpected exit.
/// `/var/run` is root-owned and cleared at boot, when the hardware also resets.
struct FanControlRecovery {
    var load: () -> [String]
    var store: ([String]) throws -> Void
    var clear: () throws -> Void

    static func live() -> Self {
        let url = URL(fileURLWithPath: "/var/run/\(PowerHelperConstants.machServiceName).fans")
        let validKeys = Set((0...8).flatMap { ["F\($0)md", "F\($0)Md"] })
        return Self(load: {
            guard let data = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return data.split(separator: "\n").map(String.init).filter { validKeys.contains($0) }
        }, store: { keys in
            try Data(keys.joined(separator: "\n").utf8).write(to: url, options: .atomic)
        }, clear: {
            do { try FileManager.default.removeItem(at: url) }
            catch let error as CocoaError where error.code == .fileNoSuchFile {}
        })
    }
}

/// All writes and recovery are serialized, including when the XPC owner dies
/// in the middle of an update. The daemon never writes another app's override.
final class FanControlService: @unchecked Sendable {
    private struct Override {
        let owner: UUID
        let fans: [SMCFan]
        let hardware: any FanControlHardware
        var rpm: Int
    }

    private let lock = NSLock()
    private let openHardware: () -> (any FanControlHardware)?
    private let thermalAllowsManual: () -> Bool
    private let recovery: FanControlRecovery
    private let retainDaemon: () -> Void
    private let releaseDaemon: () -> Void
    private var active: Override?
    private var recoveryKeys: [String] = []
    private var watchdog: DispatchSourceTimer?
    private var sleeping = false
    private var terminating = false
    private var canObserveSleep = false

    init(openHardware: @escaping () -> (any FanControlHardware)? = { SMCFanHardware() },
         thermalAllowsManual: @escaping () -> Bool = {
             switch ProcessInfo.processInfo.thermalState {
             case .nominal, .fair: true
             default: false
             }
         }, recovery: FanControlRecovery = .live(),
         retainDaemon: @escaping () -> Void = {}, releaseDaemon: @escaping () -> Void = {}) {
        self.openHardware = openHardware
        self.thermalAllowsManual = thermalAllowsManual
        self.recovery = recovery
        self.retainDaemon = retainDaemon
        self.releaseDaemon = releaseDaemon
    }

    func recoverOnStartup() {
        lock.withLock {
            recoveryKeys = recovery.load()
            guard !recoveryKeys.isEmpty else { return }
            startWatchdog()
            _ = restore()
        }
    }

    func setSleepObservationAvailable(_ available: Bool) {
        lock.withLock { canObserveSleep = available }
    }

    func setSleeping(_ sleeping: Bool) {
        lock.withLock {
            self.sleeping = sleeping
            if sleeping { _ = restore() }
        }
    }

    func setTarget(_ rpm: Int, owner: UUID) throws -> Int {
        try lock.withLock {
            if let active, active.owner != owner { throw FanControlFailure.busy }
            if rpm == FanControlContract.automatic {
                guard restore() else { throw FanControlFailure.restoreFailed }
                return FanControlContract.automatic
            }
            guard canObserveSleep else { throw FanControlFailure.unavailable }
            guard !terminating, !sleeping, thermalAllowsManual() else { throw releaseAfterFailure(.systemControl) }
            if let active {
                guard active.fans.allSatisfy({ active.hardware.mode($0.modeKey) == 1 }) else {
                    throw releaseAfterFailure(.systemControl)
                }
                try apply(rpm, to: active)
                return rpm
            }
            guard recoveryKeys.isEmpty || restore() else { throw FanControlFailure.restoreFailed }
            guard let hardware = openHardware(), let fans = hardware.fans() else {
                throw FanControlFailure.unavailable
            }
            try validate(rpm, fans: fans)
            guard fans.allSatisfy({ hardware.mode($0.modeKey) == 0 }) else { throw FanControlFailure.systemControl }
            let keys = fans.map(\.modeKey)
            do { try recovery.store(keys) }
            catch { throw FanControlFailure.unavailable }
            recoveryKeys = keys
            let override = Override(owner: owner, fans: fans, hardware: hardware, rpm: rpm)
            active = override
            startWatchdog()
            for fan in fans {
                guard hardware.setMode(1, key: fan.modeKey), hardware.setTarget(rpm, fan: fan) else {
                    throw releaseAfterFailure(.writeFailed)
                }
            }
            guard verify(override, rpm: rpm) else { throw releaseAfterFailure(.writeFailed) }
            return rpm
        }
    }

    func target(owner: UUID) throws -> Int {
        try lock.withLock {
            guard let active, active.owner == owner else {
                if !recoveryKeys.isEmpty && self.active == nil { throw FanControlFailure.restoreFailed }
                return FanControlContract.automatic
            }
            guard thermalAllowsManual(), matches(active, rpm: active.rpm) else {
                throw releaseAfterFailure(.systemControl)
            }
            return active.rpm
        }
    }

    func connectionEnded(owner: UUID) {
        lock.withLock {
            if active?.owner == owner { _ = restore() }
        }
    }

    func shutdown() -> Bool {
        lock.withLock {
            terminating = true
            return restore()
        }
    }

    private func validate(_ rpm: Int, fans: [SMCFan]) throws {
        guard let range = FanControlContract.commonRange(fans.map { ($0.minimum, $0.maximum) }),
              range.contains(rpm), fans.allSatisfy({ $0.targetType != 0x66706532 || rpm <= 16_383 }) else {
            throw FanControlFailure.invalidTarget
        }
    }

    private func apply(_ rpm: Int, to override: Override) throws {
        try validate(rpm, fans: override.fans)
        guard override.fans.allSatisfy({ override.hardware.setTarget(rpm, fan: $0) }),
              verify(override, rpm: rpm) else { throw releaseAfterFailure(.writeFailed) }
        active?.rpm = rpm
    }

    private func matches(_ override: Override, rpm: Int) -> Bool {
        override.fans.allSatisfy { fan in
            guard override.hardware.mode(fan.modeKey) == 1, let target = override.hardware.target(fan) else { return false }
            return abs(target - Double(rpm)) <= 1
        }
    }

    private func verify(_ override: Override, rpm: Int) -> Bool {
        // The firmware can publish the new mode and target a few ticks after an acknowledged write.
        for _ in 0..<20 {
            guard thermalAllowsManual() else { return false }
            if matches(override, rpm: rpm) { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    private func releaseAfterFailure(_ failure: FanControlFailure) -> FanControlFailure {
        restore() ? failure : .restoreFailed
    }

    private func restore() -> Bool {
        guard !recoveryKeys.isEmpty else { return true }
        let hardware = active?.hardware ?? openHardware()
        active = nil
        guard let hardware else { return false }
        // A failed second fan can leave a first-fan write pending. Send the
        // reversal even if an affected key still reads automatic on the first tick.
        for key in recoveryKeys {
            let mode = hardware.mode(key)
            if mode == 0 || mode == 1 { _ = hardware.setMode(0, key: key) }
        }
        var remaining = recoveryKeys
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.05)
            remaining = remaining.filter { key in
                switch hardware.mode(key) {
                case 0, 3: return false
                case 1:
                    _ = hardware.setMode(0, key: key)
                    return true
                default: return true
                }
            }
            if remaining.isEmpty { break }
        }
        guard remaining.isEmpty else { return false }
        do { try recovery.clear() }
        catch { return false }
        recoveryKeys = []
        stopWatchdog()
        return true
    }

    private func startWatchdog() {
        guard watchdog == nil else { return }
        retainDaemon()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in self?.checkOverride() }
        watchdog = timer
        timer.resume()
    }

    private func checkOverride() {
        lock.withLock {
            if let active, !sleeping, thermalAllowsManual(), matches(active, rpm: active.rpm) { return }
            _ = restore()
        }
    }

    private func stopWatchdog() {
        guard let watchdog else { return }
        watchdog.cancel()
        self.watchdog = nil
        releaseDaemon()
    }
}
