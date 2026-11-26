// Modified for Status Trio Slim.
import SwiftUI

struct BatteryStatusView: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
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

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            summaryRow

            if let infoBar = state.powerInfoBar, !infoBar.isEmpty {
                PowerInfoBarView(state: infoBar)
            }

            if chargeToFullNow.showsActionArea {
                ChargeToFullNowActionView(
                    presentation: chargeToFullNow,
                    onAction: onChargeToFullNow
                )
            }
        }
    }

    private var summaryRow: some View {
        HStack(alignment: .center, spacing: PanelSummaryActionMetrics.actionSpacing) {
            Button(action: onOpenBatteryDetails) {
                HStack(spacing: 10) {
                    PanelSymbolView(source: state.symbol)
                        .foregroundStyle(state.tint.color(caution: cautionColor))
                        .frame(
                            width: PanelSummaryActionMetrics.hitTarget,
                            height: PanelSummaryActionMetrics.hitTarget
                        )
                        .accessibilityHidden(true)

                    if let highPowerMode {
                        BatterySummaryLabel(
                            controller: highPowerMode,
                            title: state.title,
                            subtitle: state.subtitle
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
                    if hasDetails {
                        Image(systemName: "chevron.forward")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
                .padding(.vertical, 3)
                .frame(minHeight: 51)
                .modifier(StatusPanelSurface(
                    cornerRadius: 22,
                    isInteractive: hasDetails,
                    glassAnchor: hasDetails ? .battery : nil
                ))
                .contentShape(Rectangle())
            }
            .buttonStyle(StatusPanelPressStyle(
                cornerRadius: 18,
                usesNativeGlassFeedback: true,
                glassAnchor: hasDetails ? .battery : nil
            ))
            .disabled(!hasDetails)
            .accessibilityLabel(state.accessibilityLabel)
            .accessibilityValue(state.accessibilityValue)

            if showsLowPowerToggle, let lowPowerMode {
                LowPowerQuickButton(controller: lowPowerMode, highController: highPowerMode)
            }
        }
    }

    var showsDetailAffordance: Bool { hasDetails }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.headline.weight(panelBoldText ? .semibold : .regular))
                .monospacedDigit()
            Text(
                controller.isHighPowerMode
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
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 44, height: 44)
                .modifier(StatusPanelSurface(cornerRadius: 22, isInteractive: true))
                .background {
                    Circle().fill(Color.green.opacity(isSelected ? 0.38 : 0))
                }
                .contentShape(Circle())
        }
        .buttonStyle(StatusPanelPressStyle(cornerRadius: 22, usesNativeGlassFeedback: true))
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
