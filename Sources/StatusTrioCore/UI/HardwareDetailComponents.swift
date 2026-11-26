import SwiftUI

/// Shared formatting for the five detail pages. Every unavailable value is an
/// em dash, never an invented zero.
enum HardwareDetailFormat {
    static let dash = "—"

    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        return "\(Int(min(100, max(0, value)).rounded()))%"
    }

    static func fractionPercent(_ fraction: Double?) -> String {
        guard let fraction, fraction.isFinite else { return dash }
        return "\(Int((min(1, max(0, fraction)) * 100).rounded()))%"
    }

    /// Application CPU/GPU percentages may exceed 100% on multi-core machines,
    /// so they must not use the whole-machine 0–100 clamping above.
    static func appPercent(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return dash }
        return String(format: "%.1f%%", value)
    }

    static func rpm(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return dash }
        return "\(Int(value.rounded())) RPM"
    }

    static func temperature(_ value: Double?) -> String {
        guard let value, value.isFinite else { return dash }
        return "\(Int(value.rounded()))°C"
    }

    static func frequency(_ gigahertz: Double?) -> String {
        guard let gigahertz, gigahertz.isFinite, gigahertz > 0 else { return dash }
        return String(format: "%.2f GHz", gigahertz)
    }

    static func integer(_ value: Int?) -> String {
        guard let value else { return dash }
        return "\(value)"
    }

    static func bytes(_ value: UInt64?) -> String {
        guard let value else { return dash }
        return bytes(Double(value))
    }

    static func bytes(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return dash }
        let gb = value / 1_000_000_000
        if gb >= 1000 { return String(format: "%.2f TB", gb / 1000) }
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = value / 1_000_000
        return String(format: "%.0f MB", max(0, mb))
    }

    /// Memory sizes are binary (GiB), matching how installed RAM is sold: a
    /// 128 GiB machine reads 128 GB, not 137 GB. Disk capacity keeps the decimal
    /// `bytes` formatter above because drive vendors and System Settings use it.
    static func memoryBytes(_ value: UInt64?) -> String {
        guard let value else { return dash }
        return memoryBytes(Double(value))
    }

    static func memoryBytes(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return dash }
        let gib = value / 1_073_741_824
        if gib >= 1024 { return String(format: "%.2f TB", gib / 1024) }
        if gib >= 1 { return String(format: "%.1f GB", gib) }
        let mib = value / 1_048_576
        return String(format: "%.0f MB", max(0, mib))
    }

    /// Compact single-number form for the ring centre, binary for memory.
    static func compactMemory(_ bytes: Double) -> String {
        let gb = bytes / 1_073_741_824
        if gb >= 10 { return String(format: "%dGB", Int(gb.rounded())) }
        return String(format: "%.1fGB", gb)
    }

    /// Compact single-number form for the ring centre, decimal for disk.
    static func compactDisk(_ bytes: Double) -> String {
        let gb = bytes / 1_000_000_000
        if gb >= 10 { return String(format: "%dGB", Int(gb.rounded())) }
        return String(format: "%.1fGB", gb)
    }

    /// Bytes-per-second rate, picking a readable unit.
    static func rate(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return dash }
        if value >= 1_000_000_000 { return String(format: "%.2f GB/s", value / 1_000_000_000) }
        if value >= 1_000_000 { return String(format: "%.1f MB/s", value / 1_000_000) }
        if value >= 1_000 { return String(format: "%.0f KB/s", value / 1_000) }
        return String(format: "%.0f B/s", value)
    }

    /// Short max-label for the auto-scaled bandwidth chart.
    static func rateAxis(_ value: Double) -> String {
        rate(value).replacingOccurrences(of: "/s", with: "")
    }
}

struct HardwareDetailCard<Content: View>: View {
    var showsGlassSurface = true
    var onBack: (() -> Void)?
    var hasControls = false
    @ViewBuilder var content: () -> Content
    @Environment(\.statusPanelUsesGlass) private var usesGlass
    @Environment(\.statusPanelDetailHost) private var isDetailHost
    @Environment(\.statusPanelDetailGlassAnchor) private var detailGlassAnchor
    @EnvironmentObject private var localization: Localization

    private let cornerRadius: CGFloat = 22

    private var backLabel: String {
        localization.string(isDetailHost ? .commonCloseDetail : .commonBack)
    }

    @ViewBuilder var body: some View {
        let cardContent = content()
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
        if let onBack {
            if hasControls {
                cardContent.background {
                    buildBackButton(action: onBack) { Color.clear }
                        .accessibilityLabel(backLabel)
                }
            } else {
                buildBackButton(action: onBack) { cardContent }
                    .accessibilityHint(backLabel)
            }
        } else {
            applySurface(to: cardContent, isInteractive: false)
        }
    }

    private func buildBackButton<Label: View>(
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            applySurface(to: label(), isInteractive: true)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
        }
        .buttonStyle(StatusPanelPressStyle(
            cornerRadius: cornerRadius,
            usesNativeGlassFeedback: showsGlassSurface,
            glassAnchor: detailGlassAnchor
        ))
    }

    @ViewBuilder
    private func applySurface<Label: View>(to label: Label, isInteractive: Bool) -> some View {
        if usesGlass && !showsGlassSurface {
            label
        } else {
            label.modifier(StatusPanelSurface(
                cornerRadius: cornerRadius,
                isInteractive: isInteractive,
                glassAnchor: isInteractive ? detailGlassAnchor : nil
            ))
        }
    }
}

struct HardwareDetailProgressBar: View {
    let fraction: Double
    var tint: Color = .accentColor

    @Environment(\.panelCardSurfaceStyle) private var cardStyle

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(cardStyle == .solid ? 0.16 : 0.12))
                Capsule()
                    .fill(tint.opacity(0.85))
                    .frame(width: max(0, min(1, fraction)) * geometry.size.width)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// Fixed per-class colours for the CPU detail page.
enum HardwareCPUCorePalette {
    static let superCore = Color(red: 0xA8 / 255, green: 0x55 / 255, blue: 0xF7 / 255)
    static let performance = Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255)
    static let efficiency = Color(red: 0x10 / 255, green: 0xB9 / 255, blue: 0x81 / 255)
    /// A future class we do not name yet.
    static let other = Color(red: 0xF5 / 255, green: 0x9E / 255, blue: 0x0B / 255)
}

/// One CPU core class group shown on the CPU detail page.
struct HardwareCPUCoreGroup: Identifiable {
    let id: String
    let title: String
    let average: Double?
    let count: Int?
    let frequency: Double?
    let tint: Color
}

struct HardwareCPUCoreCard: View {
    let group: HardwareCPUCoreGroup
    let coresLabel: String
    let frequencyLabel: String
    var valueSize: CGFloat = 18
    /// Three cards share one row; drop the redundant labels so the localized
    /// title and the frequency value are not truncated.
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.title).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                if !compact {
                    Spacer(minLength: 4)
                    Text("\(coresLabel) \(HardwareDetailFormat.integer(group.count))")
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Text(HardwareDetailFormat.percent(group.average))
                .font(.system(size: valueSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 3) {
                if !compact {
                    Text(frequencyLabel)
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Text(HardwareDetailFormat.frequency(group.frequency))
                    .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            HardwareDetailProgressBar(fraction: (group.average ?? 0) / 100, tint: group.tint)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lays out one, two or three core groups without leaving an empty card.
struct HardwareCPUCoreGroupRow: View {
    let groups: [HardwareCPUCoreGroup]
    let coresLabel: String
    let frequencyLabel: String

    var body: some View {
        if groups.isEmpty {
            EmptyView()
        } else if groups.count == 1 {
            HardwareCPUCoreCard(group: groups[0], coresLabel: coresLabel,
                                frequencyLabel: frequencyLabel, valueSize: 20)
        } else if groups.count == 2 {
            HStack(alignment: .top, spacing: 8) {
                ForEach(groups) { group in
                    HardwareCPUCoreCard(group: group, coresLabel: coresLabel,
                                        frequencyLabel: frequencyLabel, valueSize: 18)
                }
            }
        } else if groups.count == 3 {
            // Three classes do not fit on one row at this width; give the first
            // (super) core a full row and put the other two side by side.
            VStack(alignment: .leading, spacing: 5) {
                HardwareCPUCoreCard(group: groups[0], coresLabel: coresLabel,
                                    frequencyLabel: frequencyLabel, valueSize: 18)
                HStack(alignment: .top, spacing: 8) {
                    ForEach(groups.dropFirst()) { group in
                        HardwareCPUCoreCard(group: group, coresLabel: coresLabel,
                                            frequencyLabel: frequencyLabel, valueSize: 18)
                    }
                }
            }
        } else {
            // Four or more classes wrap two per row, keeping every card readable.
            let rows: [[HardwareCPUCoreGroup]] = stride(from: 0, to: groups.count, by: 2).map {
                Array(groups[$0..<min($0 + 2, groups.count)])
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row) { group in
                            HardwareCPUCoreCard(group: group, coresLabel: coresLabel,
                                                frequencyLabel: frequencyLabel, valueSize: 18)
                        }
                        if row.count == 1 { Spacer(minLength: 0) }
                    }
                }
            }
        }
    }
}

/// A label/value row used by the detail sections.
struct HardwareDetailRow: View {
    let label: String
    let value: String
    var valueColor: Color? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(valueColor ?? Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }
}
