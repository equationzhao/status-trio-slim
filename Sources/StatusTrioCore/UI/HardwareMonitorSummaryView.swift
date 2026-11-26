// Modified for Status Trio Slim.
import SwiftUI

/// Hardware readings in a single overview module.
struct HardwareMonitorSummaryView: View {
    @ObservedObject var model: HardwareMonitorObservable
    var metricColors: [HardwareMonitorMetric: IconRGBA] = [:]
    /// Colour of the SSD ring arc (not a sampled metric; see HardwareRingStrip).
    var diskColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor
    var showsRings: Bool = true
    var showsSummaryRow: Bool = true
    /// Routes a ring card or info-bar cell to its detail page. Nil disables taps
    /// (previews, design grid) without changing any drawing.
    var onOpenHardwareDetail: ((HardwareDetailKind) -> Void)? = nil
    /// Ring cards the user kept enabled, in their canonical order.
    var ringSlots: [HardwareRingSlot] = HardwareRingSlot.allCases
    /// Whether the RAM / SSD rings read as consumed or remaining.
    var memoryRingDisplayMode: RingValueDisplayMode = .used
    var ssdRingDisplayMode: RingValueDisplayMode = .used
    /// Whether the SSD ring's percentage pools selected external volumes and
    /// whether the card shows the external total footer.
    var ssdIncludeExternalInPercent: Bool = false
    var ssdSelectedExternalPaths: Set<String> = []
    var cpuRingCenterContent: HardwareRingCenterContent = .temperature
    var gpuRingCenterContent: HardwareRingCenterContent = .temperature
    var hardwareTemperatureMonitoringEnabled: Bool = true
    /// Bottom info-bar metrics the user kept enabled.
    var summaryMetrics: Set<HardwareSummaryMetric> = Set(HardwareSummaryMetric.allCases)

    @EnvironmentObject private var localization: Localization

    var body: some View {
        let items = showsSummaryRow && !summaryMetrics.isEmpty
            ? HardwareMonitorSummaryPresentation.items(snapshot: model.summarySnapshot, localization: localization,
                                                       metrics: summaryMetrics) : []
        if (showsRings && !ringSlots.isEmpty) || !items.isEmpty {
            buildContent(items: items)
        }
    }

    private func buildContent(items: [HardwareSummaryMetricPresentation]) -> some View {
        VStack(spacing: 3) {
            if showsRings, !ringSlots.isEmpty {
                HardwareRingStrip(hardware: model, colors: metricColors, diskColor: diskColor, showsMetricColumns: true,
                                  onSelectSlot: onOpenHardwareDetail,
                                  visibleSlots: ringSlots,
                                  animatesProgress: false,
                                  memoryDisplayMode: memoryRingDisplayMode,
                                  ssdDisplayMode: ssdRingDisplayMode,
                                  cpuCenterContent: cpuRingCenterContent,
                                  gpuCenterContent: gpuRingCenterContent,
                                  temperatureMonitoringEnabled: hardwareTemperatureMonitoringEnabled,
                                  ssdIncludeExternalInPercent: ssdIncludeExternalInPercent,
                                  ssdSelectedExternalPaths: ssdSelectedExternalPaths)
            }
            if !items.isEmpty {
                CompactSummaryInfoBar(items: items, onSelect: onOpenHardwareDetail.map { open in
                    { metric in
                        let kind: HardwareDetailKind = switch metric {
                        case .download, .upload: .network
                        case .disk: .disk
                        case .fan: .fan
                        }
                        open(kind)
                    }
                })
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, items.isEmpty || showsRings && !ringSlots.isEmpty ? 12 : 6)
        .modifier(StatusPanelContentMotion(isPrimary: true))
        .modifier(StatusPanelSurface(cornerRadius: 24, glassAnchor: .hardware))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.string(.hardwareMonitorTitle))
    }
}

/// One low-weight glass bar holding the four auxiliary metrics on one line.
struct CompactSummaryInfoBar: View {
    let items: [HardwareSummaryMetricPresentation]
    var onSelect: ((HardwareSummaryMetric) -> Void)? = nil

    var body: some View {
        HStack(spacing: 1) {
            ForEach(items, id: \.metric) { item in
                cell(item)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: HardwareSummaryMetricCell.barHeight)
    }

    @ViewBuilder
    private func cell(_ item: HardwareSummaryMetricPresentation) -> some View {
        if let onSelect {
            Button { onSelect(item.metric) } label: {
                HardwareSummaryMetricCell(item: item)
                    .padding(.horizontal, 3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StatusPanelPressStyle())
        } else {
            HardwareSummaryMetricCell(item: item)
                .padding(.horizontal, 3)
        }
    }
}

/// One info-bar group with fixed slots: [icon][value right-aligned][unit].
/// Every slot has a constant width so a value or unit change can never shift the
/// icon or the neighbouring metrics, and an empty unit keeps its reserved space.
struct HardwareSummaryMetricCell: View {
    let item: HardwareSummaryMetricPresentation

    static let barHeight: CGFloat = 34
    static let contentHeight: CGFloat = 32

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: item.symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 12)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.valueText)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .opacity(item.isStale ? 0.45 : 1)
                    .frame(width: 46, alignment: .leading)
                Text(item.unitText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(height: 12)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.9)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.contentHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(item.accessibilityValue)
        .help(item.help)
    }
}
