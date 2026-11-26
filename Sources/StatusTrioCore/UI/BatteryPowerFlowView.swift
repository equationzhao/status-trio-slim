import SwiftUI

struct BatteryPowerFlowView: View {
    @EnvironmentObject private var localization: Localization
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.statusPanelUsesGlass) private var usesGlass
    let state: BatteryPowerFlowState

    var body: some View {
        let layout = PowerFlowCardGeometry(state: state)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geometry in
                let frames = layout.makeFrames(width: geometry.size.width)
                let shares = state.destinations.map { state.flowFraction(for: $0) }
                let ribbons = layout.makeRibbons(source: frames.source, destinations: frames.destinations,
                                                  shares: shares)
                if !ribbons.isEmpty {
                    Canvas { context, _ in
                        for ribbon in ribbons {
                            drawRibbon(ribbon, kind: state.destinations[ribbon.destinationIndex].kind, in: context)
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                if let source = state.input, let frame = frames.source {
                    buildMetricCard(source, frame: frame, isGlassAnchor: true)
                }
                ForEach(state.destinations.indices, id: \.self) { index in
                    buildMetricCard(state.destinations[index], frame: frames.destinations[index],
                                    isGlassAnchor: state.input == nil && index == 0)
                }
            }
            .frame(height: layout.height)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.string(.batteryPowerFlowTitle))
    }

    private func buildMetricCard(
        _ metric: BatteryPowerFlowState.Metric, frame: CGRect, isGlassAnchor: Bool
    ) -> some View {
        let accent = resolveAccent(for: metric.kind)
        let label = metric.help ?? metric.label
        let description = metric.detail.map { "\(label) · \($0)" } ?? label
        let content = HStack(spacing: 6) {
            Image(systemName: Self.resolveSymbol(for: metric.kind))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(metric.kind == .input ? Color.primary : accent)
                .frame(width: 17)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(metric.value)
                    .font(.system(size: 14, weight: panelBoldText ? .bold : .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                Text(metric.label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(metric.detail == nil ? 2 : 1)
                    .minimumScaleFactor(0.85)
                if let detail = metric.detail {
                    Text(detail)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .frame(width: frame.width, height: frame.height, alignment: .leading)

        return applyMetricSurface(to: content, metric: metric, accent: accent, isGlassAnchor: isGlassAnchor)
            .position(x: frame.midX, y: frame.midY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
            .accessibilityValue(metric.value)
            .help(description)
    }

    @ViewBuilder
    private func applyMetricSurface<Content: View>(
        to content: Content, metric: BatteryPowerFlowState.Metric, accent: Color, isGlassAnchor: Bool
    ) -> some View {
        let radius = PowerFlowCardGeometry.cornerRadius
        if #available(macOS 26.0, *), usesGlass {
            let accentTint = metric.kind == .input ? nil : accent.opacity(0.14)
            content.modifier(StatusPanelGlassSurface(
                shape: RoundedRectangle(cornerRadius: radius, style: .circular),
                tint: accentTint,
                anchor: isGlassAnchor ? .battery : nil
            ))
        } else {
            content.panelCardSurface(resolveSurface(for: metric), tint: accent,
                                     cornerRadius: radius, cornerStyle: .circular)
        }
    }

    private static func resolveSymbol(for kind: BatteryPowerFlowState.Kind) -> String {
        switch kind {
        case .input: "powerplug.fill"
        case .batterySource: "battery.100"
        case .charging: "battery.100.bolt"
        case .display: "display"
        case .usb: "cable.connector"
        case .system: "cpu"
        }
    }

    private func resolveAccent(for kind: BatteryPowerFlowState.Kind) -> Color {
        let dark = colorScheme == .dark
        switch kind {
        case .input: return .primary
        case .batterySource, .usb: return .orange
        case .charging: return .green
        case .display:
            return dark ? Color(red: 0.78, green: 0.66, blue: 1) : Color(red: 0.42, green: 0.29, blue: 0.76)
        case .system:
            return dark ? Color(red: 0.42, green: 0.73, blue: 1) : Color(red: 0.05, green: 0.44, blue: 0.84)
        }
    }

    private func resolveSurface(for metric: BatteryPowerFlowState.Metric) -> PowerCardSurface {
        if metric.kind == .input || metric.kind == .display { return .silver(.connected) }
        if metric.watts == 0 { return .silver(.disconnected) }
        if metric.kind == .system { return .tint(fillOpacity: 0.26, strokeOpacity: 0.53) }
        return .tint(fillOpacity: 0.16, strokeOpacity: 0.35)
    }

    private func drawRibbon(_ ribbon: PowerFlowCardGeometry.Ribbon, kind: BatteryPowerFlowState.Kind,
                            in context: GraphicsContext) {
        let color = resolveAccent(for: kind)
        let start = ribbon.start
        let end = ribbon.end
        let control = (end.x - start.x) * 0.48
        let startTop = CGPoint(x: start.x, y: start.y - ribbon.startWidth / 2)
        let endTop = CGPoint(x: end.x, y: end.y - ribbon.endWidth / 2)
        let startBottom = CGPoint(x: start.x, y: start.y + ribbon.startWidth / 2)
        let endBottom = CGPoint(x: end.x, y: end.y + ribbon.endWidth / 2)
        let upperEdge = Path { path in
            path.move(to: startTop)
            path.addCurve(to: endTop, control1: CGPoint(x: start.x + control, y: startTop.y),
                          control2: CGPoint(x: end.x - control, y: endTop.y))
        }
        let lowerEdge = Path { path in
            path.move(to: endBottom)
            path.addCurve(to: startBottom, control1: CGPoint(x: end.x - control, y: endBottom.y),
                          control2: CGPoint(x: start.x + control, y: startBottom.y))
        }
        var band = upperEdge
        band.addLine(to: endBottom)
        band.addCurve(to: startBottom, control1: CGPoint(x: end.x - control, y: endBottom.y),
                      control2: CGPoint(x: start.x + control, y: startBottom.y))
        band.closeSubpath()
        let fill = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [color.opacity(0.30), color.opacity(0.72)]), startPoint: start, endPoint: end)
        context.fill(band, with: fill)
        context.stroke(upperEdge, with: .color(color.opacity(0.76)), lineWidth: 0.7)
        context.stroke(lowerEdge, with: .color(color.opacity(0.54)), lineWidth: 0.7)

        let arrowTip = CGPoint(x: end.x - 2, y: end.y)
        let arrowLength = min(6, max(3, ribbon.endWidth * 0.45))
        let halfHeight = min(4, max(1.9, ribbon.endWidth * 0.31))
        let arrow = Path { path in
            path.move(to: CGPoint(x: arrowTip.x - arrowLength, y: arrowTip.y - halfHeight))
            path.addLine(to: arrowTip)
            path.addLine(to: CGPoint(x: arrowTip.x - arrowLength, y: arrowTip.y + halfHeight))
            path.closeSubpath()
        }
        let arrowColor = colorScheme == .dark || ribbon.endWidth >= 5 ? Color.white : color
        context.fill(arrow, with: .color(arrowColor.opacity(0.94)))
    }
}
