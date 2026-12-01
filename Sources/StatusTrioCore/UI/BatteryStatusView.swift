// Modified for Status Trio Slim.
import SwiftUI

struct BatteryStatusView: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @Environment(\.statusPanelUsesGlass) private var usesGlass
    @EnvironmentObject private var localization: Localization
    let state: PanelSummaryState
    var cautionColor: Color = .yellow
    let onOpenBatteryDetails: () -> Void
    /// The Low Power Mode write path, shown beside the battery status.
    /// Nil in previews and layout tests, where the row stays read-only.
    var lowPowerMode: LowPowerModeController?
    var showsLowPowerToggle: Bool = false
    /// Shows the High Power Mode state on the battery row. Nil in previews and
    /// layout tests, where the row stays on the plain read-only summary.
    var highPowerMode: HighPowerModeController?
    var chargeToFullNow: ChargeToFullNowPresentation = .hidden
    var onChargeToFullNow: () -> Void = {}

    private var hasDetails: Bool { state.intent == .batteryDetails }

    private var symbolColor: Color {
        guard usesGlass else { return state.tint.color(caution: cautionColor) }
        switch state.tint {
        case .primary, .secondary: return Color(white: 0.22)
        case .positive: return Color(red: 0.06, green: 0.39, blue: 0.22)
        case .caution: return Color(red: 0.43, green: 0.27, blue: 0.02)
        case .critical: return Color(red: 0.61, green: 0.11, blue: 0.14)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            summaryRow

            if chargeToFullNow == .failed {
                ChargeToFullNowActionView(
                    presentation: chargeToFullNow,
                    onAction: onChargeToFullNow,
                    style: .feedbackOnly
                )
            } else if chargeToFullNow.showsActionArea && !chargeToFullNow.showsQuickAction {
                ChargeToFullNowActionView(presentation: chargeToFullNow, onAction: onChargeToFullNow)
            }
            if let infoBar = state.powerInfoBar, !infoBar.isEmpty {
                PowerInfoBarView(state: infoBar)
                    .padding(8)
                    .modifier(StatusPanelContentMotion())
                    .modifier(StatusPanelSurface(cornerRadius: 18))
            }

        }
    }

    private var summaryRow: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onOpenBatteryDetails) {
                HStack(spacing: 10) {
                    PanelSymbolView(source: state.symbol)
                        .foregroundStyle(symbolColor)
                        .frame(width: 32, height: 32)
                        .background(usesGlass ? Color.white.opacity(0.85) : Color.primary.opacity(0.07), in: Circle())
                        .accessibilityHidden(true)

                    if let highPowerMode {
                        BatterySummaryLabel(
                            controller: highPowerMode,
                            title: state.title,
                            subtitle: state.subtitle,
                            showsChargeToFullStatus: chargeToFullNow.isChargingToFull
                        )
                    } else {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.title)
                                .font(.headline.weight(panelBoldText ? .semibold : .regular))
                                .monospacedDigit()
                            Text(state.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(minHeight: 56)
                .modifier(StatusPanelContentMotion(isPrimary: true))
                .modifier(StatusPanelSurface(
                    cornerRadius: 28,
                    isCapsule: true,
                    isInteractive: hasDetails,
                    glassAnchor: hasDetails ? .battery : nil
                ))
                .contentShape(Capsule())
            }
            .buttonStyle(StatusPanelPressStyle(cornerRadius: 28, usesNativeGlassFeedback: true))
            .disabled(!hasDetails)
            .accessibilityLabel(state.accessibilityLabel)
            .accessibilityValue(state.accessibilityValue)

            if chargeToFullNow.showsQuickAction {
                ChargeToFullNowActionView(
                    presentation: chargeToFullNow,
                    onAction: onChargeToFullNow,
                    style: .quickButton
                )
            }

            if showsLowPowerToggle, let lowPowerMode {
                LowPowerQuickButton(controller: lowPowerMode, highController: highPowerMode)
            }
        }
    }
}

/// The battery row's title and subtitle, with the High Power Mode state folded
/// into the subtitle. Observed through the controller so a state that arrives
/// after the row was built (the helper answers asynchronously) still redraws it.
private struct BatterySummaryLabel: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    @EnvironmentObject private var localization: Localization
    @ObservedObject var controller: HighPowerModeController
    let title: String
    let subtitle: String
    let showsChargeToFullStatus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline.weight(panelBoldText ? .semibold : .regular))
                .monospacedDigit()
            Text(
                controller.isHighPowerMode && !showsChargeToFullStatus
                    ? localization.string(.highPowerModeToggle)
                    : subtitle
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct LowPowerQuickButton: View {
    @ObservedObject var controller: LowPowerModeController
    let highController: HighPowerModeController?
    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isSelected = controller.isLowPowerMode
        Button(action: toggleLowPower) {
            Image(systemName: isSelected ? "leaf.fill" : "leaf")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 56, height: 56)
                .modifier(StatusPanelContentMotion())
                .modifier(StatusPanelSurface(
                    cornerRadius: 28,
                    isCapsule: true,
                    tint: isSelected ? .green.opacity(0.34) : nil,
                    isInteractive: true
                ))
                .contentShape(Circle())
        }
        .buttonStyle(StatusPanelPressStyle(cornerRadius: 28, usesNativeGlassFeedback: true))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isSelected)
        .disabled(controller.isApplying)
        .accessibilityLabel(localization.string(.lowPowerModeToggle))
        .accessibilityValue(localization.string(isSelected ? .batteryDetailsOn : .batteryDetailsOff))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func toggleLowPower() {
        let enablesLowPower = !controller.isLowPowerMode
        controller.setLowPowerMode(enablesLowPower)
        if enablesLowPower, let highController {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                highController.refresh()
            }
        }
    }
}
