import SwiftUI

/// The live hardware detail pages share navigation and trend presentation.
struct HardwareDetailView: View {
    let kind: HardwareDetailKind
    @ObservedObject var hardware: HardwareMonitorObservable
    let onBack: () -> Void
    /// Static history for an offscreen render; nil in the live app.
    var previewHistory: [HardwareDetailHistoryPoint]? = nil
    /// Ring/card colours from settings; the chart uses the matching metric colour.
    var metricColors: [HardwareMonitorMetric: IconRGBA] = [:]
    /// SSD ring colour; the disk page's usage bar and accent read this (SSD is
    /// not a sampled metric, so it is not in `metricColors`).
    var diskRingColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor
    /// The visible page's ranked list; nil keeps offscreen previews static.
    var topApps: TopAppsObservable? = nil
    var onTopAppsVisibilityChanged: (Bool) -> Void
    /// User-editable broadband caps, used as the network chart's full scale.
    var downloadCapMbps: Double = SettingsStore.defaultHardwareDownloadCapMbps
    var uploadCapMbps: Double = SettingsStore.defaultHardwareUploadCapMbps
    /// When true the network chart scales to the caps instead of the window peak.
    var networkChartFixedScale: Bool = false
    /// Detail-chart history window from the user's 1–5 minute setting.
    var historyWindowSeconds: TimeInterval = HardwareDetailHistoryStore.window

    @EnvironmentObject private var localization: Localization
    @State private var showsAppRanking = false
    @StateObject private var history: HardwareDetailHistoryStore

    init(kind: HardwareDetailKind, hardware: HardwareMonitorObservable,
         onBack: @escaping () -> Void,
         metricColors: [HardwareMonitorMetric: IconRGBA] = [:],
         diskRingColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor,
         topApps: TopAppsObservable? = nil,
         onTopAppsVisibilityChanged: @escaping (Bool) -> Void = { _ in },
         downloadCapMbps: Double = SettingsStore.defaultHardwareDownloadCapMbps,
         uploadCapMbps: Double = SettingsStore.defaultHardwareUploadCapMbps,
         networkChartFixedScale: Bool = false,
         historyWindowSeconds: TimeInterval = HardwareDetailHistoryStore.window,
         previewHistory: [HardwareDetailHistoryPoint]? = nil) {
        self.kind = kind
        _hardware = ObservedObject(wrappedValue: hardware)
        self.onBack = onBack
        self.metricColors = metricColors
        self.diskRingColor = diskRingColor
        self.topApps = topApps
        self.onTopAppsVisibilityChanged = onTopAppsVisibilityChanged
        self.downloadCapMbps = downloadCapMbps
        self.uploadCapMbps = uploadCapMbps
        self.networkChartFixedScale = networkChartFixedScale
        self.historyWindowSeconds = historyWindowSeconds
        self.previewHistory = previewHistory
        _history = StateObject(wrappedValue: HardwareDetailHistoryStore(seriesCount: kind.historySeriesCount,
                                                                        seeded: previewHistory,
                                                                        historyWindow: historyWindowSeconds))
    }

    private var snapshot: HardwareMetricsSnapshot { hardware.snapshot }
    private var now: Date { Date() }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            content
            if let topApps, let metric = kind.topAppMetric {
                let title = localization.string(metric == .memory ? .hardwareDetailTopAppsMemoryTitle : .hardwareDetailTopAppsTitle)
                Button {
                    showsAppRanking.toggle()
                    onTopAppsVisibilityChanged(showsAppRanking)
                } label: {
                    Label(title, systemImage: showsAppRanking ? "chevron.down" : "chevron.forward")
                        .font(.caption.weight(.medium))
                        .padding(.vertical, 3)
                        .padding(.trailing, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(StatusPanelPressStyle())
                .padding(.horizontal, 4)
                if showsAppRanking {
                    TopAppsListView(metric: metric, observable: topApps)
                }
            }
        }
        .onAppear {
            guard previewHistory == nil else { return }
            history.start(observable: hardware,
                          timestamp: kind.sampleDate,
                          values: kind.sampleValues,
                          seedRows: hardware.historyRowsForDetail,
                          seedMetricIDs: kind.historyMetricIDs)
        }
        .onDisappear {
            history.stop()
            if showsAppRanking { onTopAppsVisibilityChanged(false) }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .cpu: cpuContent
        case .gpu: gpuContent
        case .memory: memoryContent
        case .network: networkContent
        case .disk: diskContent
        case .fan: fanContent
        }
    }

    // MARK: - CPU

    private static let logicalCoreCount = ProcessInfo.processInfo.processorCount
    private static let startupTopology = CPUReader.resolveTopology(coreCount: logicalCoreCount)

    private var cpuContent: some View {
        let detail = snapshot.cpuDetail
        let topology = detail?.topology ?? Self.startupTopology
        let usage = detail?.usage ?? snapshot[.cpuUsage].value
        let temperature = snapshot[.cpuTemperature].value
        return VStack(alignment: .leading, spacing: 13) {
            buildHero(.hardwareDetailTotalUsage, value: HardwareDetailFormat.percent(usage),
                     fraction: (usage ?? 0) / 100) {
                HStack(alignment: .top, spacing: 9) {
                    topMetric(localization.string(.hardwareDetailTemperature),
                              HardwareDetailFormat.temperature(temperature))
                    topMetric(localization.string(.hardwareDetailLogicalCores),
                              HardwareDetailFormat.integer(detail?.coreCount ?? Self.logicalCoreCount))
                }
            }
            HardwareCPUCoreGroupRow(groups: coreGroups(detail, topology: topology),
                                    coresLabel: localization.string(.hardwareDetailCores),
                                    frequencyLabel: localization.string(.hardwareDetailEstimatedFrequency))
            #if DEBUG
            if showsCoreLayoutSamples { coreLayoutSamples }
            #endif
            trendCard(title: localization.string(.hardwareDetailUsageTrend),
                      scale: .percent)
            VStack(alignment: .leading, spacing: 6) {
                HardwareDetailRow(label: localization.string(.hardwareDetailUser),
                                  value: HardwareDetailFormat.percent(detail?.breakdown.user))
                HardwareDetailRow(label: localization.string(.hardwareDetailSystem),
                                  value: HardwareDetailFormat.percent(detail?.breakdown.system))
                HardwareDetailRow(label: localization.string(.hardwareDetailIdle),
                                  value: HardwareDetailFormat.percent(detail?.breakdown.idle))
                HardwareDetailRow(label: localization.string(.hardwareDetailComposition),
                                  value: coreComposition(topology))
            }
            .padding(.horizontal, 4)
        }
    }

    /// One group per core class the topology actually reports. A machine with
    /// only efficiency cores shows one card, M1–M4 show two, and a topology
    /// with super cores shows three.
    private func coreGroups(_ detail: CPUDetailReading?, topology: CPUCoreTopology?) -> [HardwareCPUCoreGroup] {
        guard let topology, topology.isRecognized else { return [] }
        var groups: [HardwareCPUCoreGroup] = []
        if topology.superCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "super",
                title: localization.string(.hardwareDetailSuperCores),
                average: detail?.groupUsage?.superAverage,
                count: topology.superCoreCount,
                frequency: nil,
                tint: HardwareCPUCorePalette.superCore))
        }
        if topology.performanceCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "performance",
                title: localization.string(.hardwareDetailPerformanceCores),
                average: detail?.groupUsage?.performanceAverage,
                count: topology.performanceCoreCount,
                frequency: detail?.frequency?.performanceGHz,
                tint: HardwareCPUCorePalette.performance))
        }
        if topology.efficiencyCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "efficiency",
                title: localization.string(.hardwareDetailEfficiencyCores),
                average: detail?.groupUsage?.efficiencyAverage,
                count: topology.efficiencyCoreCount,
                frequency: detail?.frequency?.efficiencyGHz,
                tint: HardwareCPUCorePalette.efficiency))
        }
        if topology.otherCoreCount > 0 {
            groups.append(HardwareCPUCoreGroup(
                id: "other",
                title: localization.string(.hardwareDetailOtherCores),
                average: detail?.groupUsage?.otherAverage,
                count: topology.otherCoreCount,
                frequency: nil,
                tint: HardwareCPUCorePalette.other))
        }
        return groups
    }

    #if DEBUG
    private var showsCoreLayoutSamples: Bool {
        ProcessInfo.processInfo.arguments.contains("--test-show-cpu-core-layouts")
    }

    /// Debug-only layout preview: renders the one/two/three-group rows at once
    /// so their widths can be compared in the real panel.
    private var coreLayoutSamples: some View {
        let cores = localization.string(.hardwareDetailCores)
        let frequency = localization.string(.hardwareDetailEstimatedFrequency)
        func group(_ id: String, _ title: String, _ average: Double?, _ count: Int?,
                   _ ghz: Double?, _ tint: Color) -> HardwareCPUCoreGroup {
            HardwareCPUCoreGroup(id: id, title: title, average: average, count: count,
                                 frequency: ghz, tint: tint)
        }
        let efficiency = localization.string(.hardwareDetailEfficiencyCores)
        let performance = localization.string(.hardwareDetailPerformanceCores)
        let superCore = localization.string(.hardwareDetailSuperCores)
        return VStack(alignment: .leading, spacing: 10) {
            Text("1").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency)],
                coresLabel: cores, frequencyLabel: frequency)
            Text("2").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("p", performance, 24, 12, 4.01, HardwareCPUCorePalette.performance),
                         group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency)],
                coresLabel: cores, frequencyLabel: frequency)
            Text("3").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("s", superCore, 65, 4, nil, HardwareCPUCorePalette.superCore),
                         group("p", performance, 24, 12, 4.01, HardwareCPUCorePalette.performance),
                         group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency)],
                coresLabel: cores, frequencyLabel: frequency)
            Text("4").font(.caption).foregroundStyle(.secondary)
            HardwareCPUCoreGroupRow(
                groups: [group("s", superCore, 65, 4, nil, HardwareCPUCorePalette.superCore),
                         group("p", performance, 24, 12, 4.01, HardwareCPUCorePalette.performance),
                         group("e", efficiency, 42, 4, 1.79, HardwareCPUCorePalette.efficiency),
                         group("o", localization.string(.hardwareDetailOtherCores), 18, 2, nil, HardwareCPUCorePalette.other)],
                coresLabel: cores, frequencyLabel: frequency)
        }
    }
    #endif

    private func coreComposition(_ topology: CPUCoreTopology?) -> String {
        guard let topology, topology.isRecognized else { return HardwareDetailFormat.dash }
        var parts: [String] = []
        if topology.performanceCoreCount > 0 { parts.append("\(topology.performanceCoreCount)P") }
        if topology.efficiencyCoreCount > 0 { parts.append("\(topology.efficiencyCoreCount)E") }
        if topology.superCoreCount > 0 { parts.append("\(topology.superCoreCount)S") }
        if topology.otherCoreCount > 0 { parts.append("\(topology.otherCoreCount)O") }
        return parts.isEmpty ? HardwareDetailFormat.dash : parts.joined(separator: " + ")
    }

    // MARK: - GPU

    private var gpuContent: some View {
        let detail = snapshot.gpuDetail
        let usage = detail?.usage ?? snapshot[.gpuUsage].value
        let temperature = snapshot[.gpuTemperature].value
        return VStack(alignment: .leading, spacing: 13) {
            buildHero(.hardwareDetailUsage, value: HardwareDetailFormat.percent(usage),
                     fraction: (usage ?? 0) / 100) {
                HStack(alignment: .top, spacing: 9) {
                    topMetric(localization.string(.hardwareDetailTemperature),
                              HardwareDetailFormat.temperature(temperature))
                    topMetric(localization.string(.hardwareDetailDevice),
                              detail?.deviceName ?? snapshot[.gpuUsage].sensorLabel ?? HardwareDetailFormat.dash)
                }
            }
            trendCard(title: localization.string(.hardwareDetailUsageTrend),
                      scale: .percent)
            VStack(alignment: .leading, spacing: 6) {
                HardwareDetailRow(label: localization.string(.hardwareDetailRenderer),
                                  value: HardwareDetailFormat.percent(detail?.rendererUtilization))
                HardwareDetailRow(label: localization.string(.hardwareDetailTiler),
                                  value: HardwareDetailFormat.percent(detail?.tilerUtilization))
                HardwareDetailRow(label: localization.string(.hardwareDetailGPUMemory),
                                  value: HardwareDetailFormat.memoryBytes(detail?.inUseSystemMemoryBytes))
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Memory

    private var memoryContent: some View {
        let detail = snapshot.memoryDetail
        let percent = detail?.percent ?? snapshot[.memoryUsage].value
        return VStack(alignment: .leading, spacing: 13) {
            buildHero(.hardwareDetailUsage, value: HardwareDetailFormat.percent(percent),
                     fraction: (percent ?? 0) / 100) {
                HStack(alignment: .top, spacing: 9) {
                    topMetric(localization.string(.hardwareDetailUsed),
                              HardwareDetailFormat.memoryBytes(detail?.usedBytes))
                    topMetric(localization.string(.hardwareDetailTotal),
                              HardwareDetailFormat.memoryBytes(detail?.totalBytes))
                    topMetric(localization.string(.hardwareDetailPressure), pressureText(detail?.pressure))
                }
            }
            trendCard(title: localization.string(.hardwareDetailUsageTrend),
                      scale: .percent)
            VStack(alignment: .leading, spacing: 6) {
                HardwareDetailRow(label: localization.string(.hardwareDetailAppMemory),
                                  value: HardwareDetailFormat.memoryBytes(detail?.appBytes))
                HardwareDetailRow(label: localization.string(.hardwareDetailWired),
                                  value: HardwareDetailFormat.memoryBytes(detail?.wiredBytes))
                HardwareDetailRow(label: localization.string(.hardwareDetailCompressed),
                                  value: HardwareDetailFormat.memoryBytes(detail?.compressedBytes))
                HardwareDetailRow(label: localization.string(.hardwareDetailCached),
                                  value: HardwareDetailFormat.memoryBytes(detail?.cachedBytes))
                HardwareDetailRow(label: localization.string(.hardwareDetailSwapUsed),
                                  value: HardwareDetailFormat.memoryBytes(detail?.swapUsedBytes))
            }
            .padding(.horizontal, 4)
        }
    }

    private func pressureText(_ pressure: MemoryPressureLevel?) -> String {
        switch pressure {
        case .normal: return localization.string(.hardwareDetailPressureNormal)
        case .warning: return localization.string(.hardwareDetailPressureWarning)
        case .critical: return localization.string(.hardwareDetailPressureCritical)
        case .unknown, .none: return HardwareDetailFormat.dash
        }
    }

    // MARK: - Network

    private var networkContent: some View {
        let detail = snapshot.networkDetail
        let download = detail?.downloadBytesPerSecond ?? snapshot[.networkDownload].value
        let upload = detail?.uploadBytesPerSecond ?? snapshot[.networkUpload].value
        return VStack(alignment: .leading, spacing: 13) {
            HardwareDetailCard(onBack: onBack) {
                VStack(alignment: .leading, spacing: 6) {
                    detailTitle
                    HStack(alignment: .top, spacing: 13) {
                        buildRate(.hardwareDetailDownload, value: download, icon: "arrow.down",
                                  color: metricColor(.downloadSpeed))
                        buildRate(.hardwareDetailUpload, value: upload, icon: "arrow.up",
                                  color: metricColor(.uploadSpeed))
                    }
                }
            }
            trendCard(title: localization.string(.hardwareDetailSpeedTrend),
                      scale: .auto)
            VStack(alignment: .leading, spacing: 6) {
                HardwareDetailRow(label: localization.string(.hardwareDetailInterfaces),
                                  value: interfaceText(detail?.interfaces))
                HardwareDetailRow(label: localization.string(.hardwareDetailSessionDownload),
                                  value: HardwareDetailFormat.bytes(detail?.sessionReceivedBytes))
                HardwareDetailRow(label: localization.string(.hardwareDetailSessionUpload),
                                  value: HardwareDetailFormat.bytes(detail?.sessionSentBytes))
            }
            .padding(.horizontal, 4)
        }
    }

    private func interfaceText(_ interfaces: [String]?) -> String {
        guard let interfaces, !interfaces.isEmpty else { return HardwareDetailFormat.dash }
        return interfaces.joined(separator: ", ")
    }

    // MARK: - Fan

    private struct FanItem {
        let index: Int
        let title: String
        let rpm: Double?
        let maxRPM: Double?
        let availability: HardwareMetricAvailability
    }

    private var fanContent: some View {
        let fan = FanDetailPresentation(snapshot: snapshot)
        let maximum = fan.rows.compactMap(\.maxRPM).max()
        return VStack(alignment: .leading, spacing: 13) {
            buildHero(.hardwareMonitorFanAverage, value: HardwareDetailFormat.rpm(fan.averageRPM),
                      fraction: maximum.flatMap { maxRPM in
                          guard maxRPM > 0, let average = fan.averageRPM else { return nil }
                          return average / maxRPM
                      }) {
                HStack(alignment: .top, spacing: 9) {
                    topMetric(localization.string(.hardwareDetailFanCount), HardwareDetailFormat.integer(fan.fanCount))
                    if let maximum {
                        topMetric(localization.string(.hardwareDetailFanMaximum), HardwareDetailFormat.rpm(maximum))
                    }
                }
            }
            if fan.rows.isEmpty {
                Text(localization.string(fan.isFanless ? .hardwareMonitorFanless : .hardwareDetailFanUnavailable))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
            } else {
                fanCards(fan.rows.map { row in
                    FanItem(index: row.index,
                            title: row.sensorLabel
                                ?? String(format: localization.string(.hardwareDetailFanIndex), row.index + 1),
                            rpm: row.rpm,
                            maxRPM: row.maxRPM,
                            availability: row.availability)
                })
            }
            temperatureCard
        }
    }

    @ViewBuilder
    private func fanCards(_ fans: [FanItem]) -> some View {
        if fans.count == 1 {
            fanCard(fans[0], valueSize: 26)
        } else if fans.count == 2 {
            HStack(alignment: .top, spacing: 8) {
                ForEach(fans.indices, id: \.self) { fanCard(fans[$0]) }
            }
        } else {
            let rows: [[FanItem]] = stride(from: 0, to: fans.count, by: 2).map {
                Array(fans[$0..<min($0 + 2, fans.count)])
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row.indices, id: \.self) { fanCard(row[$0]) }
                        if row.count == 1 { Spacer(minLength: 0) }
                    }
                }
            }
        }
    }

    private func fanCard(_ fan: FanItem, valueSize: CGFloat = 22) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(fan.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(HardwareDetailFormat.rpm(fan.rpm))
                .font(.system(size: valueSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .opacity(fan.availability == .stale ? 0.5 : 1)
            if let maxRPM = fan.maxRPM, maxRPM > 0 {
                HardwareDetailProgressBar(fraction: (fan.rpm ?? 0) / maxRPM, tint: metricColor(.fan))
                Text("0 – \(Int(maxRPM.rounded())) RPM")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 3)
    }

    private var temperatureCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(localization.string(.hardwareDetailTemperatures))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HardwareDetailRow(label: localization.string(.hardwareMonitorTemperature),
                              value: HardwareDetailFormat.temperature(snapshot[.cpuTemperature].value))
            HardwareDetailRow(label: localization.string(.hardwareMonitorGPUTemperature),
                              value: HardwareDetailFormat.temperature(snapshot[.gpuTemperature].value))
            HardwareDetailRow(label: localization.string(.hardwareMonitorBatteryTemperature),
                              value: HardwareDetailFormat.temperature(snapshot[.batteryTemperature].value))
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Disk

    private var diskContent: some View {
        let detail = snapshot.diskDetail
        let capacity = detail?.capacity
        let volumes = detail?.volumes ?? []
        let speeds = detail?.volumeSpeeds ?? [:]
        return VStack(alignment: .leading, spacing: 13) {
            if let first = volumes.first {
                HardwareDetailCard(onBack: onBack) {
                    volumeRow(first, speed: speeds[first.mountPath], isPrimary: true)
                }
            } else {
                buildHero(.hardwareDetailFreeSpace, value: HardwareDetailFormat.bytes(capacity?.freeBytes),
                          fraction: capacity?.usedFraction) {
                    HStack(alignment: .top, spacing: 9) {
                        topMetric(localization.string(.hardwareDetailTotal), HardwareDetailFormat.bytes(capacity?.totalBytes))
                        topMetric(localization.string(.hardwareDetailUsage), HardwareDetailFormat.fractionPercent(capacity?.usedFraction))
                    }
                }
            }
            HardwareDetailCard {
                HStack(alignment: .top, spacing: 13) {
                    buildRate(.hardwareDetailReadSpeed, value: detail?.readBytesPerSecond ?? snapshot[.diskRead].value,
                              icon: "arrow.down", color: accentColor)
                    buildRate(.hardwareDetailWriteSpeed, value: detail?.writeBytesPerSecond ?? snapshot[.diskWrite].value,
                              icon: "arrow.up", color: accentColor)
                }
            }
            ForEach(volumes.dropFirst()) { volume in
                volumeRow(volume, speed: speeds[volume.mountPath])
                    .padding(.horizontal, 4)
            }
        }
    }

    private func volumeRow(_ volume: DiskVolumeReading, speed: DiskThroughputReading?,
                           isPrimary: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isPrimary {
                    VStack(alignment: .leading, spacing: 0) {
                        detailTitle
                        Text(volume.name)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text(volume.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if volume.isExternal {
                    Text(localization.string(.hardwareDetailDiskExternal))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isPrimary {
                    Text(HardwareDetailFormat.fractionPercent(volume.usedFraction))
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                } else {
                    buildVolumeCapacity(volume)
                }
            }
            HardwareDetailProgressBar(fraction: volume.usedFraction, tint: volumeTint(volume))
            if isPrimary {
                HStack {
                    buildVolumeCapacity(volume)
                    Spacer(minLength: 5)
                    if let fileSystem = volume.fileSystem {
                        Text(fileSystem.uppercased())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let speed {
                HStack(spacing: 10) {
                    Label(HardwareDetailFormat.rate(speed.readBytesPerSecond), systemImage: "arrow.down")
                        .labelStyle(.titleAndIcon)
                    Label(HardwareDetailFormat.rate(speed.writeBytesPerSecond), systemImage: "arrow.up")
                        .labelStyle(.titleAndIcon)
                }
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .accessibilityLabel(
                    localization.string(.hardwareDetailReadSpeed) + " "
                    + HardwareDetailFormat.rate(speed.readBytesPerSecond) + ", "
                    + localization.string(.hardwareDetailWriteSpeed) + " "
                    + HardwareDetailFormat.rate(speed.writeBytesPerSecond))
            }
        }
    }

    private func buildVolumeCapacity(_ volume: DiskVolumeReading) -> some View {
        Text(localization.format(.hardwareDetailDiskAvailable,
                                 HardwareDetailFormat.bytes(volume.freeBytes),
                                 HardwareDetailFormat.bytes(volume.totalBytes)))
            .font(.caption.monospacedDigit())
            .foregroundStyle(volume.freeFraction <= 0.10 ? Color.red : Color.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    /// Free-space severity tint: red at 10% free or less, orange at 20% or less,
    /// otherwise the user's disk accent colour so it matches the ring.
    private func volumeTint(_ volume: DiskVolumeReading) -> Color {
        if volume.freeFraction <= 0.10 { return .red }
        if volume.freeFraction <= 0.20 { return .orange }
        return accentColor
    }

    // MARK: - Shared pieces

    private var detailTitle: some View {
        StatusPanelDetailTitle(title: localization.string(kind.titleKey))
    }

    private func topMetric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 14, weight: .medium, design: .rounded))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 2)
    }

    private func buildHero<Readings: View>(_ title: LocalizationKey, value: String,
                                          fraction: Double?, @ViewBuilder readings: @escaping () -> Readings) -> some View {
        HardwareDetailCard(onBack: onBack) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        detailTitle
                        Text(localization.string(title))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text(value)
                        .font(.system(size: 25, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                if let fraction {
                    HardwareDetailProgressBar(fraction: fraction, tint: accentColor)
                }
                readings()
            }
        }
    }

    private func buildRate(_ title: LocalizationKey, value: Double?, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(localization.string(title)).foregroundStyle(.secondary)
            } icon: {
                Image(systemName: icon).foregroundStyle(color)
            }
            .font(.caption)
            Text(HardwareDetailFormat.rate(value))
                .font(.system(size: 21, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Colour(s) for the trend chart, taken from the user's hardware-metric
    /// colours so the CPU page uses the CPU colour (green by default).
    private var trendColors: [Color] {
        switch kind {
        case .cpu: return [metricColor(.cpuUsage)]
        case .gpu: return [metricColor(.gpuUsage)]
        case .memory: return [metricColor(.memoryUsage)]
        case .network: return [metricColor(.downloadSpeed), metricColor(.uploadSpeed)]
        case .disk: return [IconAppearanceColorConversion.color(from: diskRingColor)]
        case .fan: return [metricColor(.fan)]
        }
    }

    /// Page accent taken from the same hardware-metric colour as the trend.
    private var accentColor: Color { trendColors.first ?? .accentColor }

    private func metricColor(_ metric: HardwareMonitorMetric) -> Color {
        let rgba = metricColors[metric] ?? HardwareRingColorConfiguration.recommendedBaseColor(for: metric)
        return IconAppearanceColorConversion.color(from: rgba)
    }

    private func trendCard(title: String, scale: HardwareDetailChartScale) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                Spacer(minLength: 4)
                Text(localization.format(.hardwareMonitorHistoryWindowMinutes, Int(history.historyWindow / 60)))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            HardwareDetailHistoryChart(
                points: history.points, colors: trendColors, scale: scale, now: now,
                seriesLabels: kind == .network
                    ? [localization.string(.hardwareDetailDownload),
                       localization.string(.hardwareDetailUpload)]
                    : [],
                valueFormatter: { value in
                    switch scale {
                    case .percent: return HardwareDetailFormat.percent(value)
                    case .auto: return HardwareDetailFormat.rate(value)
                    }
                },
                seriesMaximums: kind == .network && networkChartFixedScale
                    ? [downloadCapMbps * 125_000, uploadCapMbps * 125_000]
                    : [],
                historyWindow: history.historyWindow)
                .frame(height: 62)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

extension HardwareDetailKind {
    var titleKey: LocalizationKey {
        switch self {
        case .cpu: return .hardwareDetailTitleCPU
        case .gpu: return .hardwareDetailTitleGPU
        case .memory: return .hardwareDetailTitleMemory
        case .network: return .hardwareDetailTitleNetwork
        case .disk: return .hardwareDetailTitleDisk
        case .fan: return .hardwareMonitorFan
        }
    }

    var historySeriesCount: Int {
        switch self {
        case .network, .disk: return 2
        case .cpu, .gpu, .memory, .fan: return 1
        }
    }

    /// Primary metrics the summary already samples, used to prefill the chart.
    var historyMetricIDs: [HardwareMetricID] {
        switch self {
        case .cpu: return [.cpuUsage]
        case .gpu: return [.gpuUsage]
        case .memory: return [.memoryUsage]
        case .network: return [.networkDownload, .networkUpload]
        case .disk: return [.diskRead, .diskWrite]
        case .fan: return [.cpuTemperature]
        }
    }

    func sampleDate(_ snapshot: HardwareMetricsSnapshot) -> Date? {
        switch self {
        case .cpu:
            return snapshot.cpuDetail?.sampledAt ?? snapshot[.cpuUsage].sampledAt
        case .gpu:
            return snapshot.gpuDetail?.sampledAt ?? snapshot[.gpuUsage].sampledAt
        case .memory:
            return snapshot.memoryDetail?.sampledAt ?? snapshot[.memoryUsage].sampledAt
        case .network:
            return snapshot.networkDetail?.sampledAt ?? snapshot[.networkDownload].sampledAt
        case .disk:
            return snapshot.diskDetail?.sampledAt ?? snapshot[.diskRead].sampledAt
        case .fan:
            return snapshot[.cpuTemperature].sampledAt
        }
    }

    func sampleValues(_ snapshot: HardwareMetricsSnapshot) -> [Double?] {
        switch self {
        case .cpu:
            return [snapshot.cpuDetail?.usage ?? snapshot[.cpuUsage].value]
        case .gpu:
            return [snapshot.gpuDetail?.usage ?? snapshot[.gpuUsage].value]
        case .memory:
            return [snapshot.memoryDetail?.percent ?? snapshot[.memoryUsage].value]
        case .network:
            return [snapshot.networkDetail?.downloadBytesPerSecond ?? snapshot[.networkDownload].value,
                    snapshot.networkDetail?.uploadBytesPerSecond ?? snapshot[.networkUpload].value]
        case .disk:
            return [snapshot.diskDetail?.readBytesPerSecond ?? snapshot[.diskRead].value,
                    snapshot.diskDetail?.writeBytesPerSecond ?? snapshot[.diskWrite].value]
        case .fan:
            return [snapshot[.cpuTemperature].value]
        }
    }
}
