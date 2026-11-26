import AppKit
import Foundation
import SwiftUI

/// Shared live values for the ring preview and status panel columns.
struct HardwareRingStrip: View {
    @ObservedObject var hardware: HardwareMonitorObservable
    let colors: [HardwareMonitorMetric: IconRGBA]
    /// Colour of the SSD ring arc. SSD usage comes from the disk-capacity query,
    /// not a sampled metric, so it is passed here instead of in `colors`.
    var diskColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor
    var showsMetricColumns = false
    var onSelectSlot: ((HardwareDetailKind) -> Void)? = nil
    var visibleSlots: [HardwareRingSlot] = HardwareRingSlot.allCases
    /// When false the live rings snap to each sample instead of tweening. The
    /// status panel refreshes as often as every second, and a 0.55 s tween per
    /// update kept the display link busy almost continuously on Debug builds.
    var animatesProgress: Bool = true
    /// Ring value semantics for RAM and SSD; CPU/GPU are always consumed.
    var memoryDisplayMode: RingValueDisplayMode = .used
    var ssdDisplayMode: RingValueDisplayMode = .used
    /// What the CPU/GPU ring draws in its center. GPU only supports temperature
    /// today; when monitoring is off both rings drop the temperature reading.
    var cpuCenterContent: HardwareRingCenterContent = .temperature
    var gpuCenterContent: HardwareRingCenterContent = .temperature
    var temperatureMonitoringEnabled: Bool = true
    /// Whether each ring's progress is split across the top gap (left half
    /// 0–50%, right half 50–100%) instead of the gap absorbing it (#375).
    var splitGapProgress: Bool = false
    /// Whether the SSD ring's top percentage pools selected external volumes
    /// with the internal disk. Only the status panel SSD column shows the
    /// external total; the menu-bar strip stays internal-only.
    var ssdIncludeExternalInPercent: Bool = false
    /// Mount paths of external volumes the user ticked to include in the total.
    var ssdSelectedExternalPaths: Set<String> = []

    @State private var disk: DiskCapacitySample = .empty
    @State private var externalVolumes: [DiskVolumeReading] = []
    private var snapshot: HardwareMetricsSnapshot { hardware.snapshot }

    var body: some View {
        Group {
            if showsMetricColumns {
                HardwareMetricColumnLayout() {
                    ForEach(visibleSlots) { slot in
                        buildMetricColumn(slot)
                    }
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(visibleSlots) { slot in
                        ringBase(slot)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
        }
        .task(id: showsSSDCapacity) {
            guard showsSSDCapacity, disk.freeBytes == nil else { return }
            let capacity = await DiskCapacitySample.readInBackground {
                DiskCapacitySample.current()
            }
            guard !Task.isCancelled else { return }
            disk = capacity
        }
        .task(id: showsExternalSSDCapacity) {
            guard showsExternalSSDCapacity, externalVolumes.isEmpty else { return }
            let volumes = await DiskCapacitySample.readInBackground {
                DiskCapacityReader.externalVolumes()
            }
            guard !Task.isCancelled else { return }
            externalVolumes = volumes
        }
    }

    private var showsSSDCapacity: Bool { visibleSlots.contains(.ssd) }

    private var showsExternalSSDCapacity: Bool {
        showsSSDCapacity && (showsMetricColumns || ssdIncludeExternalInPercent) && !ssdSelectedExternalPaths.isEmpty
    }

    /// Capacity of the external volumes the user ticked, summed. Empty selection
    /// gives a zero total, so the SSD card shows no external footer by default.
    private var selectedExternalTotals: (total: Int64, free: Int64) {
        externalVolumes
            .filter { ssdSelectedExternalPaths.contains($0.mountPath) }
            .reduce(into: (total: Int64(0), free: Int64(0))) { sum, volume in
                sum.total += Int64(volume.totalBytes)
                sum.free += Int64(volume.freeBytes)
            }
    }

    private func ringBase(_ slot: HardwareRingSlot) -> some View {
        let spec = spec(for: slot)
        return AnimatedSceneIcon(
            label: slot.label,
            top: spec.top,
            center: spec.center,
            centerScale: spec.centerScale,
            color: spec.color,
            progress: spec.progress,
            animatesProgress: animatesProgress,
            splitGapProgress: splitGapProgress,
            footerPrimary: spec.footerPrimary,
            footerSecondary: spec.footerSecondary,
            footerNote: spec.footerNote
        )
        .animation(animatesProgress ? .easeOut(duration: 0.35) : nil, value: spec.progress)
    }

    @ViewBuilder
    private func buildMetricColumn(_ slot: HardwareRingSlot) -> some View {
        let value = spec(for: slot, includesExternalNote: slot == .ssd)
        if let onSelectSlot {
            Button { onSelectSlot(Self.detailKind(for: slot)) } label: {
                buildColumnLabel(slot, value: value)
            }
            .buttonStyle(StatusPanelPressStyle(isSubtle: true))
            .accessibilityLabel(slot.label)
            .accessibilityValue([value.center, value.top, value.footerNote].compactMap { $0 }.joined(separator: ", "))
        } else {
            buildColumnLabel(slot, value: value)
        }
    }

    private func buildColumnLabel(_ slot: HardwareRingSlot, value: RingSlotSpec) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(slot.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            buildMetricValue(slot, text: value.center)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .frame(height: 23, alignment: .leading)
            HardwareDetailProgressBar(fraction: value.progress,
                                      tint: IconAppearanceColorConversion.color(from: value.color))
            VStack(alignment: .leading, spacing: 2) {
                Text(value.top)
                if let note = value.footerNote { Text(note) }
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.9)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func buildMetricValue(_ slot: HardwareRingSlot, text: String) -> Text {
        let large = Font.system(size: 18, weight: .semibold)
        if slot == .ram || slot == .ssd {
            for unit in ["GB", "TB"] where text.hasSuffix(unit) {
                return Text(verbatim: String(text.dropLast(unit.count))).font(large)
                    + Text(verbatim: " \(unit)").font(.system(size: 11, weight: .semibold))
            }
        }
        return Text(verbatim: text).font(large)
    }

    private static func detailKind(for slot: HardwareRingSlot) -> HardwareDetailKind {
        switch slot {
        case .cpu: return .cpu
        case .gpu: return .gpu
        case .ram: return .memory
        case .ssd: return .disk
        }
    }

    // MARK: - Slots

    private struct RingSlotSpec {
        var top: String
        var center: String
        var progress: Double
        var color: IconRGBA
        var centerScale: Double
        var footerPrimary: String?
        var footerSecondary: String?
        /// A small trailing note on the same line as the label, e.g. `+1500GB`
        /// for the external total. Keeps the label and the total on one compact
        /// baseline instead of stacking a second line.
        var footerNote: String? = nil
    }

    private func spec(for slot: HardwareRingSlot, includesExternalNote: Bool = false) -> RingSlotSpec {
        switch slot {
        case .cpu:
            let useTemperature = temperatureMonitoringEnabled && cpuCenterContent == .temperature
            let center = useTemperature ? temperatureText(.cpuTemperature) : frequencyText()
            return RingSlotSpec(top: percentText(.cpuUsage), center: center, progress: percent(.cpuUsage),
                                color: color(.cpuUsage), centerScale: fittedCenterScale(center, base: 1.05),
                                footerPrimary: nil, footerSecondary: nil)
        case .gpu:
            let useTemperature = temperatureMonitoringEnabled && gpuCenterContent == .temperature
            let center = useTemperature ? temperatureText(.gpuTemperature) : "--"
            return RingSlotSpec(top: percentText(.gpuUsage), center: center, progress: percent(.gpuUsage),
                                color: color(.gpuUsage), centerScale: fittedCenterScale(center, base: 1.05),
                                footerPrimary: nil, footerSecondary: nil)
        case .ram:
            let value = HardwareRingValuePresentation.memory(
                usedPercent: sample(.memoryUsage)?.value,
                totalBytes: ProcessInfo.processInfo.physicalMemory,
                mode: memoryDisplayMode)
            return RingSlotSpec(top: value.topText, center: value.centerText, progress: value.progress,
                                color: color(.memoryUsage), centerScale: fittedCenterScale(value.centerText, base: 0.8),
                                footerPrimary: nil, footerSecondary: nil)
        case .ssd:
            let external = selectedExternalTotals
            let poolsExternals = ssdIncludeExternalInPercent && external.total > 0
            // The percentage (and arc) can pool the internal disk with the ticked
            // external volumes; the footer's first line still reports the
            // internal disk alone.
            let internalValue = HardwareRingValuePresentation.disk(
                usedFraction: disk.usedFraction, totalBytes: disk.totalBytes,
                freeBytes: disk.freeBytes, mode: ssdDisplayMode)
            var topText = internalValue.topText
            var progress = internalValue.progress
            if poolsExternals,
               let usedFraction = HardwareRingValuePresentation.combinedUsedFraction(
                   internalTotal: disk.totalBytes, internalFree: disk.freeBytes,
                   externalTotal: external.total, externalFree: external.free) {
                let combinedTotal = max(0, disk.totalBytes ?? 0) + max(0, external.total)
                let combinedFree = max(0, disk.freeBytes ?? 0) + max(0, external.free)
                let combined = HardwareRingValuePresentation.disk(
                    usedFraction: usedFraction, totalBytes: combinedTotal,
                    freeBytes: combinedFree, mode: ssdDisplayMode)
                topText = combined.topText
                progress = combined.progress
            }
            let externalNote: String? = (includesExternalNote && external.total > 0)
                ? "+" + HardwareDetailFormat.compactDisk(Double(external.total)) : nil
            return RingSlotSpec(top: topText, center: internalValue.centerText, progress: progress,
                                color: diskColor, centerScale: fittedCenterScale(internalValue.centerText, base: 0.8),
                                footerPrimary: nil, footerSecondary: nil, footerNote: externalNote)
        }
    }

    // MARK: - Values

    private func color(_ metric: HardwareMonitorMetric) -> IconRGBA {
        colors[metric] ?? HardwareRingColorConfiguration.recommendedBaseColor(for: metric)
    }

    private func sample(_ id: HardwareMetricID) -> HardwareMetricSample? {
        snapshot.samples[id]
    }

    private func percent(_ id: HardwareMetricID) -> Double {
        guard let sample = sample(id), let value = sample.value, value.isFinite else { return 0 }
        return min(1, max(0, value / 100))
    }

    private func fittedCenterScale(_ text: String, base: Double) -> Double {
        let count = text.count
        guard count > 4 else { return base }
        return max(0.52, base * 4.0 / Double(count))
    }

    private func percentText(_ id: HardwareMetricID?) -> String {
        if let id {
            return "\(Int((percent(id) * 100).rounded()))%"
        }
        return "\(Int(((disk.usedFraction ?? 0) * 100).rounded()))%"
    }

    private func temperatureText(_ id: HardwareMetricID) -> String {
        guard let sample = sample(id), let value = sample.value, value.isFinite else { return "--" }
        return "\(Int(value.rounded()))°"
    }

    /// Compact estimated CPU clock for the ring center, e.g. "3.2G".
    private func frequencyText() -> String {
        guard let frequency = hardware.snapshot.cpuFrequency else { return "--" }
        let value = frequency.performanceGHz ?? frequency.efficiencyGHz ?? frequency.superGHz
        guard let value, value.isFinite, value > 0 else { return "--" }
        return String(format: "%.1fG", value)
    }

}

/// Design preview: the shared four-ring strip under System Monitoring, wrapped
/// with the explanatory title and footnote.
struct MenuBarIconPreviewGrid: View {
    @ObservedObject var hardware: HardwareMonitorObservable
    let colors: [HardwareMonitorMetric: IconRGBA]
    var diskColor: IconRGBA = HardwareRingColorConfiguration.solidStateDriveColor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("菜单栏图标")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text("实时 · 1 行 4 个")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }

            HardwareRingStrip(hardware: hardware, colors: colors, diskColor: diskColor)

            Text("图标约 60×60 pt · 标签在底部，数据实时")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("菜单栏图标预览，一行四个")
    }
}

/// Builds the ring scene the panel and design-preview strip draw. Extracted from
/// `AnimatedRingLayer` so the split-gap option is unit-testable without a
/// SwiftUI host.
enum HardwareRingSceneBuilder {
    static func outerRing(progress: Double, color: IconRGBA, splitGapProgress: Bool) -> OuterRingState {
        OuterRingState(
            segments: [RingSegmentState(progress: progress, color: .custom(color))],
            gap: .value,
            layout: .standard,
            accessory: nil,
            strokeScale: 1.1,
            gapProgressMode: splitGapProgress ? .split : .absorbed
        )
    }
}

/// Renders only the app's real ring (no text) and lets the caller overlay static
/// text. Conforming to `Animatable` means only the ring's progress interpolates;
/// numeric/label text changes are siblings and update instantly.
private struct AnimatedRingLayer: View, Animatable {
    let color: IconRGBA
    var progress: Double
    var splitGapProgress: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: side, height: side)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var image: NSImage? {
        let ring = HardwareRingSceneBuilder.outerRing(
            progress: progress,
            color: color,
            splitGapProgress: splitGapProgress
        )
        return StatusIconPreviewCache.shared.image(
            scene: IconSceneState(outerRing: ring, center: nil),
            size: 72,
            scale: 2,
            appearance: MenuBarPreviewBackdrop.appearance(isDarkBackground: colorScheme == .dark)
        )
    }
}

/// Static text layer over the animated app ring: top percentage, centre value
/// and bottom label. These never animate with the ring progress.
struct AnimatedSceneIcon: View {
    let label: String
    let top: String
    let center: String
    let centerScale: Double
    let color: IconRGBA
    let progress: Double
    var topTextVerticalAdjustment: CGFloat = 0
    /// Snap to new values instead of tweening when updated every second.
    var animatesProgress: Bool = true
    /// Draw the ring with progress split across the top gap (#375).
    var splitGapProgress: Bool = false
    /// When set, draws a two-line footer (primary above, optional secondary
    /// below) instead of the single bottom label. Used by the carded SSD ring to
    /// show the internal value over the selected external total.
    var footerPrimary: String? = nil
    var footerSecondary: String? = nil
    /// Small trailing note on the label line (e.g. `+1500GB` external total).
    var footerNote: String? = nil

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                AnimatedRingLayer(color: color, progress: progress, splitGapProgress: splitGapProgress)
                    .animation(animatesProgress ? .easeOut(duration: 0.35) : nil, value: progress)
                Text(top)
                    .font(.system(size: side * 0.166 * 1.1, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .offset(y: -side * 0.33 + topTextVerticalAdjustment)
                centerValueText(side: side)
                footerText(side: side)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func footerText(side: CGFloat) -> some View {
        if let footerPrimary {
            VStack(spacing: side * 0.012) {
                Text(footerPrimary)
                    .font(.system(size: side * 0.175, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let footerSecondary {
                    HStack(spacing: side * 0.025) {
                        Text("+")
                            .font(.system(size: side * 0.12, weight: .semibold, design: .rounded))
                        Text(footerSecondary)
                            .font(.system(size: side * 0.115, weight: .regular, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .frame(width: side, alignment: .center)
            .multilineTextAlignment(.center)
        } else if let footerNote {
            Text(footerNote)
                .font(.system(size: side * 0.12, weight: .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .offset(y: side * 0.30)
        } else {
            Text(label)
                .font(.system(size: side * 0.14, weight: .regular))
                .foregroundStyle(.secondary)
                .offset(y: side * 0.30)
        }
    }

    @ViewBuilder
    private func centerValueText(side: CGFloat) -> some View {
        let fontSize = side * 0.285 * centerScale
        if center.count > 1, center.hasSuffix("°") {
            let number = String(center.dropLast())
            Text(number)
                .font(.system(size: fontSize, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .overlay(alignment: .topTrailing) {
                    Text("°")
                        .font(.system(size: fontSize * 0.5, weight: .regular))
                        .foregroundStyle(.primary)
                        .offset(x: fontSize * 0.35, y: -fontSize * 0.05)
                }
        } else {
            Text(center)
                .font(.system(size: fontSize, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }
}

/// Disk capacity for the SSD preview. `FileManager` volume keys are cheap enough
/// to read once when the preview appears; no polling is added.
struct DiskCapacitySample: Sendable {
    private static let readQueue = DispatchQueue(label: "StatusTrio.ssdCapacity", qos: .userInitiated)

    let usedFraction: Double?
    let freeBytes: Int64?
    let totalBytes: Int64?

    /// Placeholder used until the one-shot capacity read completes.
    static let empty = DiskCapacitySample(usedFraction: nil, freeBytes: nil, totalBytes: nil)

    static func readInBackground<Value: Sendable>(_ read: @escaping @Sendable () -> Value) async -> Value {
        await withCheckedContinuation { continuation in
            readQueue.async {
                continuation.resume(returning: read())
            }
        }
    }

    static func current() -> DiskCapacitySample {
        let url = URL(fileURLWithPath: "/")
        let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ])
        guard let total = values?.volumeTotalCapacity, total > 0 else {
            return .empty
        }
        let totalBytes = Int64(total)
        let free = values?.volumeAvailableCapacityForImportantUsage
        if let free {
            let used = max(0, min(1, 1 - Double(free) / Double(total)))
            return DiskCapacitySample(usedFraction: used, freeBytes: Int64(free), totalBytes: totalBytes)
        }
        return DiskCapacitySample(usedFraction: nil, freeBytes: nil, totalBytes: totalBytes)
    }
}
