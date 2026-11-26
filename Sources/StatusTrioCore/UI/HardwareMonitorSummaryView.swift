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
        .padding(.vertical, items.isEmpty || showsRings && !ringSlots.isEmpty ? 10 : 6)
        .modifier(StatusPanelContentMotion(isPrimary: true))
        .modifier(StatusPanelSurface(cornerRadius: 24, glassAnchor: .hardware))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.string(.hardwareMonitorTitle))
    }
}

/// The auxiliary metrics share a layout so they stay aligned across the row.
struct CompactSummaryInfoBar: View {
    let items: [HardwareSummaryMetricPresentation]
    var onSelect: ((HardwareSummaryMetric) -> Void)? = nil

    var body: some View {
        ViewThatFits(in: .horizontal) {
            buildRow(layout: .inline)
            buildRow(layout: .abbreviated)
            buildRow(layout: .stacked)
        }
    }

    private func buildRow(layout: HardwareSummaryMetricCell.Layout) -> some View {
        HStack(spacing: 1) {
            ForEach(items, id: \.metric) { item in
                buildCell(item, layout: layout)
                    .frame(minWidth: layout.minimumWidth, maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func buildCell(_ item: HardwareSummaryMetricPresentation,
                           layout: HardwareSummaryMetricCell.Layout) -> some View {
        if let onSelect {
            Button { onSelect(item.metric) } label: {
                HardwareSummaryMetricCell(item: item, layout: layout)
                    .contentShape(Rectangle())
            }
            .buttonStyle(StatusPanelPressStyle(isSubtle: true))
        } else {
            HardwareSummaryMetricCell(item: item, layout: layout)
        }
    }
}

struct HardwareSummaryMetricCell: View {
    enum Layout {
        case inline, abbreviated, stacked

        var minimumWidth: CGFloat {
            switch self {
            case .inline: 71
            case .abbreviated: 64
            case .stacked: 0
            }
        }

        var unitWidth: CGFloat { self == .abbreviated ? 16 : 23 }
        var height: CGFloat { self == .stacked ? 32 : 26 }
    }

    let item: HardwareSummaryMetricPresentation
    var layout: Layout = .inline

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: item.symbol)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 12)
                .accessibilityHidden(true)
            if layout == .stacked {
                VStack(alignment: .leading, spacing: 0) {
                    reading
                    unit(item.unitText)
                        .frame(height: 12)
                }
                .frame(maxWidth: 40, alignment: .leading)
            } else if item.unitText.isEmpty {
                reading.frame(width: 32 + layout.unitWidth, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    reading.frame(width: 30, alignment: .trailing)
                    unit(inlineUnitText).frame(width: layout.unitWidth, alignment: .leading)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .frame(maxWidth: .infinity)
        .frame(height: layout.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.accessibilityLabel)
        .accessibilityValue(item.accessibilityValue)
        .help(item.help)
    }

    private var inlineUnitText: String {
        guard layout == .abbreviated else { return item.unitText }
        return ByteRateDisplay(valueText: item.valueText, unitText: item.unitText).compactUnitText
    }

    private var reading: some View {
        Text(item.valueText)
            .font(.system(size: 11.5, weight: .medium).monospacedDigit())
            .opacity(item.isStale ? 0.45 : 1)
    }

    private func unit(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
    }
}
