// Modified for Status Trio Slim.
import AppKit
import IOKit

struct GPUReading: Equatable, Sendable {
    /// Percent, 0...100, for the busiest online device with a valid reading.
    let usage: Double
    let deviceName: String?
    let sampledAt: Date
}

struct GPUDeviceReading: Sendable {
    let deviceName: String?
    let statistics: [String: Double]
    var inUseMemoryBytes: UInt64? = nil
    /// Explicit override for tests and for accelerators that report power state.
    var isOnline: Bool = true
}

/// HardwareSampler serializes sampling and reset. A screen reconfiguration can
/// arrive on a different queue and only marks the device list for rediscovery.
final class GPUReader: @unchecked Sendable {
    private struct Accelerator {
        let service: io_service_t
        let name: String?
    }

    private var devices: [Accelerator] = []
    private var lastDiscovery: Date?
    private var displayObserver: NSObjectProtocol?
    private let changeLock = NSLock()
    private var displayChanged = false

    deinit { reset() }

    func reset() {
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
        releaseDevices()
        lastDiscovery = nil
    }

    private func releaseDevices() {
        for device in devices { IOObjectRelease(device.service) }
        devices.removeAll()
    }

    private func discoverDevices(at date: Date) {
        if displayObserver == nil {
            displayObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: nil
            ) { [weak self] _ in self?.invalidateDevices() }
        }
        let changed = changeLock.withLock {
            defer { displayChanged = false }
            return displayChanged
        }
        // Periodically detect headless GPU additions as well as display changes.
        if !changed, let lastDiscovery, (0..<30).contains(date.timeIntervalSince(lastDiscovery)) { return }
        releaseDevices()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            lastDiscovery = nil
            return
        }
        defer { IOObjectRelease(iterator) }
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            let model = Self.property(service, "model")
            let name: String?
            if let text = model as? String, !text.isEmpty { name = text }
            else if let data = model as? Data, let text = String(data: data, encoding: .utf8) {
                name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            } else { name = Self.property(service, "IOClass") as? String }
            devices.append(Accelerator(service: service, name: name))
        }
        lastDiscovery = date
    }

    private func invalidateDevices() {
        changeLock.withLock { displayChanged = true }
    }

    func read(at date: Date = Date()) -> GPUReading? {
        Self.select(readSources(at: date, includeDetail: false), at: date)
    }

    /// Explicit multi-GPU policy: show the highest valid utilization of an
    /// online device. "Device Utilization %" wins over the legacy
    /// "GPU Activity(%)" field so Apple Silicon is never compared across units.
    /// Never averages unrelated devices, and missing/invalid data is nil, not 0.
    static func select(_ devices: [GPUDeviceReading], at date: Date) -> GPUReading? {
        var selected: GPUReading?
        for device in devices where device.isOnline {
            let usage = ["Device Utilization %", "GPU Activity(%)"].lazy.compactMap { key -> Double? in
                guard let value = device.statistics[key], value.isFinite, (0...100).contains(value) else { return nil }
                return value
            }.first
            guard let usage else { continue }
            if let current = selected, current.usage >= usage { continue }
            selected = GPUReading(usage: usage, deviceName: device.deviceName, sampledAt: date)
        }
        return selected
    }

    /// One accelerator's raw fields for the detail page.
    typealias GPUDetailSource = GPUDeviceReading

    /// Reads renderer/tiler utilisation and (shared) GPU memory for the busiest
    /// online accelerator. Any field a device does not expose stays `nil`.
    func readDetail(at date: Date = Date()) -> GPUDetailReading? {
        Self.selectDetail(readSources(at: date, includeDetail: true), at: date)
    }

    private func readSources(at date: Date, includeDetail: Bool) -> [GPUDetailSource] {
        discoverDevices(at: date)
        let keys = includeDetail ? ["Device Utilization %", "GPU Activity(%)", "Renderer Utilization %", "Tiler Utilization %"]
                                 : ["Device Utilization %", "GPU Activity(%)"]
        var sources: [GPUDetailSource] = []
        for device in devices {
            let service = device.service
            guard let raw = Self.property(service, "PerformanceStatistics") as? NSDictionary else {
                lastDiscovery = nil
                continue
            }
            var statistics: [String: Double] = [:]
            for key in keys {
                guard let number = raw[key] as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID() else { continue }
                statistics[key] = number.doubleValue
            }
            var memory: UInt64?
            if includeDetail, let number = raw["In use system memory"] as? NSNumber,
               CFGetTypeID(number) != CFBooleanGetTypeID() {
                memory = number.uint64Value
            }
            let online = (Self.property(service, "IOAcceleratorOnline") as? NSNumber)?.boolValue ?? true
            sources.append(GPUDetailSource(deviceName: device.name, statistics: statistics,
                                           inUseMemoryBytes: memory, isOnline: online))
        }
        return sources
    }

    /// Pure selection: the online device with the highest valid utilisation wins;
    /// a device without utilisation still qualifies if it exposes another field.
    static func selectDetail(_ sources: [GPUDetailSource], at date: Date) -> GPUDetailReading? {
        func usage(_ stats: [String: Double]) -> Double? {
            ["Device Utilization %", "GPU Activity(%)"].lazy.compactMap { key -> Double? in
                guard let value = stats[key], value.isFinite, (0...100).contains(value) else { return nil }
                return value
            }.first
        }
        let online = sources.filter { $0.isOnline }
        guard !online.isEmpty else { return nil }
        let selected = online.max { lhs, rhs in
            (usage(lhs.statistics) ?? -1) < (usage(rhs.statistics) ?? -1)
        }
        guard let selected else { return nil }
        return GPUDetailReading(
            deviceName: selected.deviceName,
            usage: usage(selected.statistics),
            rendererUtilization: selected.statistics["Renderer Utilization %"].flatMap { (0...100).contains($0) ? $0 : nil },
            tilerUtilization: selected.statistics["Tiler Utilization %"].flatMap { (0...100).contains($0) ? $0 : nil },
            inUseSystemMemoryBytes: selected.inUseMemoryBytes,
            sampledAt: date)
    }

    private static func property(_ service: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
