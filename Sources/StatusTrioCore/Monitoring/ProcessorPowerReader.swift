import CoreFoundation
import Foundation
import IOKit

@_silgen_name("IOReportChannelGetUnitLabel")
private func IOReportChannelGetUnitLabel(_ channel: CFDictionary) -> Unmanaged<CFString>?
@_silgen_name("IOReportSimpleGetIntegerValue")
private func IOReportSimpleGetIntegerValue(_ channel: CFDictionary, _ index: Int32) -> Int64

struct ProcessorPowerReading: Equatable, Sendable {
    /// Visible panels can sample every eight seconds. Leave room for timer
    /// jitter while discarding long gaps in the energy baseline.
    static let maximumAge: TimeInterval = 12

    let cpuWatts: Double?
    let gpuWatts: Double?
    let sampledAt: Date
}

/// Reads cumulative energy on the hardware sampler's serial queue.
/// Two adjacent samples give an average in watts over monotonic elapsed time.
final class ProcessorPowerReader {
    private static let energyModel = "Energy Model"
    private static let clpc = "CLPC"
    private static let cpu = "CPU Energy"
    private static let gpu = "GPU Energy"

    private struct Counter {
        let energy: Int64
        let unitsPerJoule: Double

        func watts(since previous: Counter?, over elapsed: TimeInterval) -> Double? {
            // Unsupported channels can be returned as permanently zero. An
            // unchanged positive total can legitimately give a 0 W interval.
            guard let previous, unitsPerJoule == previous.unitsPerJoule,
                  energy > 0, previous.energy >= 0, energy >= previous.energy else { return nil }
            return Double(energy - previous.energy) / unitsPerJoule / elapsed
        }
    }

    private struct Sample {
        let uptime: TimeInterval
        let counters: [String: Counter]
    }

    private var subscription: CFTypeRef?
    private var channels: CFMutableDictionary?
    private var setupFailed = false
    private var previous: Sample?
    private var lastReading: ProcessorPowerReading?

    func reset() {
        subscription = nil
        channels = nil
        setupFailed = false
        previous = nil
        lastReading = nil
    }

    func read(at date: Date) -> ProcessorPowerReading? {
        guard ensureReady(), let subscription, let channels else { return nil }
        let uptime = ProcessInfo.processInfo.systemUptime
        if let previous, uptime - previous.uptime < 0.25 { return lastReading }
        guard let data = IOReportCreateSamples(subscription, channels, nil)?.takeRetainedValue() else {
            previous = nil
            lastReading = nil
            return nil
        }
        let current = Sample(uptime: uptime, counters: Self.readCounters(in: data))
        defer { previous = current }
        guard let previous,
              uptime - previous.uptime <= ProcessorPowerReading.maximumAge else {
            lastReading = nil
            return nil
        }
        let cpu = Self.watts(for: Self.cpu, current: current, previous: previous)
        let gpu = Self.watts(for: Self.gpu, current: current, previous: previous)
        lastReading = cpu != nil || gpu != nil
            ? ProcessorPowerReading(cpuWatts: cpu, gpuWatts: gpu, sampledAt: date)
            : nil
        return lastReading
    }

    private func ensureReady() -> Bool {
        if subscription != nil { return true }
        guard !setupFailed else { return false }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let selected = Self.selectChannels(),
              let created = IOReportCreateSubscription(nil, selected, &subscribed, 0, nil) else {
            subscribed?.release()
            setupFailed = true
            return false
        }
        subscription = created.takeRetainedValue()
        channels = subscribed?.takeRetainedValue() ?? selected
        return true
    }

    private static func selectChannels() -> CFMutableDictionary? {
        #if arch(arm64)
        let version = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        let model = IOReportCopyChannelsInGroup(energyModel as CFString, nil, 0, 0, 0)?
            .takeRetainedValue()
        var selected = model.map { reportChannels(in: $0) }?.filter { channel in
            let name = IOReportChannelGetChannelName(channel as CFDictionary)?.takeUnretainedValue() as String? ?? ""
            // macOS 27 can expose the legacy CPU channel without updating it.
            return matches(name, domain: gpu) || (version < 27 && matches(name, domain: cpu))
        } ?? []
        if version == 27 { selected.append(contentsOf: clpcChannels()) }
        guard !selected.isEmpty else { return nil }
        let dictionary = (model as NSDictionary?)?.mutableCopy() as? NSMutableDictionary ?? NSMutableDictionary()
        dictionary["IOReportChannels"] = NSMutableArray(array: selected)
        return dictionary as CFMutableDictionary
        #else
        return nil
        #endif
    }

    private static func reportChannels(in dictionary: CFDictionary) -> [NSDictionary] {
        (dictionary as NSDictionary)["IOReportChannels"] as? [NSDictionary] ?? []
    }

    private static func readCounters(in sample: CFDictionary) -> [String: Counter] {
        var counters: [String: Counter] = [:]
        for item in reportChannels(in: sample) {
            let channel = item as CFDictionary
            guard let group = IOReportChannelGetGroup(channel)?.takeUnretainedValue() as String?,
                  let name = IOReportChannelGetChannelName(channel)?.takeUnretainedValue() as String?,
                  let unit = IOReportChannelGetUnitLabel(channel)?.takeUnretainedValue() as String? else { continue }
            let unitsPerJoule: Double
            switch unit {
            case "J": unitsPerJoule = 1
            case "mJ": unitsPerJoule = 1_000
            case "uJ": unitsPerJoule = 1_000_000
            case "nJ": unitsPerJoule = 1_000_000_000
            default: continue
            }
            counters["\(group)/\(name)"] = Counter(
                energy: IOReportSimpleGetIntegerValue(channel, 0), unitsPerJoule: unitsPerJoule)
        }
        return counters
    }

    private static func watts(for domain: String, current: Sample, previous: Sample) -> Double? {
        let elapsed = current.uptime - previous.uptime
        for group in [clpc, energyModel] {
            let key = "\(group)/\(domain)"
            if let value = current.counters[key]?.watts(since: previous.counters[key], over: elapsed) {
                return value
            }
        }
        // Some Ultra chips report legacy energy separately for each die.
        let prefix = "\(energyModel)/DIE_"
        let suffix = "_\(domain)"
        let keys = current.counters.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(suffix) }
        guard keys.count >= 2 else { return nil }
        let readings = keys.compactMap { current.counters[$0]?.watts(since: previous.counters[$0], over: elapsed) }
        return readings.count == keys.count ? readings.reduce(0, +) : nil
    }

    private static func matches(_ name: String, domain: String) -> Bool {
        name == domain || (name.hasPrefix("DIE_") && name.hasSuffix("_\(domain)"))
    }

    // Aggregate CPU and GPU energy report IDs for macOS 27.
    // Driver keys documented by macmon: https://github.com/vladkens/macmon/blob/main/src/clpc.rs
    private static let driverKeys: [String: (cpu: UInt64, gpu: UInt64)] = [
        "AppleT6000CLPCv3": (0x4747_9059, 0x4519_bf1e),
        "AppleT6002CLPC": (0xb501_816b, 0x9e2c_3e8b),
        "AppleT6020CLPC": (0xe301_cd75, 0x8f34_cc7a),
        "AppleT6022CLPC": (0x76f5_fd21, 0x9062_4499),
        "AppleT6030CLPC": (0xbe03_a01a, 0x472d_6c9c),
        "AppleT6031CLPC": (0xd81e_0084, 0x1085_f98b),
        "AppleT6032CLPC": (0xf4a2_1308, 0x85e8_0513),
        "AppleT6041CLPC": (0x263c_f1f0, 0x22e4_cf59),
        "AppleT6050CLPC": (0xd3ab_60bb, 0x27cd_4ce5),
        "AppleT6050dCLPC": (0x18b3_010e, 0xedec_a11a),
        "AppleT8103CLPCv3": (0x2cdd_31f2, 0x21be_cf42),
        "AppleT8112CLPC": (0xb543_5137, 0x638d_9d52),
        "AppleT8122CLPC": (0x54b5_1c99, 0xce2d_d9dc),
        "AppleT8132CLPC": (0x4a85_4d94, 0x3b3e_3b79),
        "AppleT8140CLPC": (0x9bf5_4436, 0xef70_589c),
        "AppleT8142CLPC": (0x4370_8744, 0x6a01_0933),
        "AppleT8152CLPC": (0x485d_4bfc, 0x1178_4654)
    ]

    private static func clpcChannels() -> [NSDictionary] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleCLPC"))
        guard service != 0 else { return [] }
        defer { IOObjectRelease(service) }
        let bundlePrefix = "com.apple.driver."
        var registryID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(service, &registryID) == KERN_SUCCESS,
              let bundle = IORegistryEntryCreateCFProperty(service, "CFBundleIdentifier" as CFString,
                                                           kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
              bundle.hasPrefix(bundlePrefix),
              let keys = driverKeys[String(bundle.dropFirst(bundlePrefix.count))] else { return [] }

        let nanojoules = UInt64(3) << 56 | UInt64(118) << 32
        let simpleEnergyCounter = UInt64(1) << 32 | UInt64(2) << 16 | 1
        let reports: [(id: UInt64, name: String)] = [(16 << 32 | keys.cpu, cpu), (25 << 32 | keys.gpu, gpu)]
        return reports.map { report in
            // IOReport caches derived metadata in the mutable channel dictionary.
            NSMutableDictionary(dictionary: [
                "DriverID": registryID,
                "DriverName": "AppleCLPC",
                "IOReportGroupName": clpc,
                "IOReportSubGroupName": "Energy Counters",
                "IOReportChannelInfo": ["IOReportChannelUnit": nanojoules],
                "LegendChannel": [report.id, simpleEnergyCounter, report.name] as [Any]
            ])
        }
    }
}
