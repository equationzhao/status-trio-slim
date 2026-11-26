// Modified for Status Trio Slim.
import SwiftUI

struct BatteryDetailsView: View {
    @EnvironmentObject private var localization: Localization
    let state: PanelDetailState
    let onBack: () -> Void
    let onCopyValue: (String) -> Void
    let onAppear: () -> Void
    var reservesPowerFlowSpace = true
    var chargeToFullNow: ChargeToFullNowPresentation = .hidden
    var onChargeToFullNow: () -> Void = {}
    /// The sensor caveats and the energy-ranking caveat live behind the header's
    /// info button instead of taking three lines under the rows.
    @State private var showsInfo = false

    private var detailRows: [PanelDetailRow] {
        var rows = state.rows
        if state.powerFlow != nil {
            let diagramKeys: Set<String> = [LocalizationKey.batteryDetailsSystemPower.rawValue,
                LocalizationKey.batteryDetailsCharging.rawValue]
            rows = rows.filter { !diagramKeys.contains($0.id) }
        }
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HardwareDetailCard(onBack: onBack) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        StatusPanelDetailTitle(title: state.title)
                        Spacer(minLength: 8)
                        if showsInfoButton { infoButton }
                    }
                    if let powerFlow = state.powerFlow {
                        BatteryPowerFlowView(state: powerFlow)
                            .allowsHitTesting(false)
                    } else if state.isLoading, reservesPowerFlowSpace {
                        // Give the glass a full-sized destination during the first sensor read.
                        Color.clear
                            .frame(height: PowerFlowCardGeometry.loadingHeight)
                            .accessibilityHidden(true)
                    }
                }
            }

            if state.isLoading || !detailRows.isEmpty || chargeToFullNow.showsActionArea {
                HardwareDetailCard {
                    VStack(alignment: .leading, spacing: 8) {
                        if state.isLoading {
                            Text(localization.string(.batteryDetailsLoading))
                                .foregroundStyle(.secondary)
                        }
                        PanelDetailRowsView(detailRows: detailRows, onCopyValue: onCopyValue)
                            .monospacedDigit()
                        if chargeToFullNow.showsActionArea {
                            ChargeToFullNowActionView(
                                presentation: chargeToFullNow,
                                onAction: onChargeToFullNow
                            )
                        }
                    }
                    .font(.caption)
                }
            }
            if let ranking = state.energyApps {
                HardwareDetailCard {
                    HighEnergyAppsView(ranking: ranking)
                }
            }
        }
        .task(id: state.lifecycleIdentity) { onAppear() }
    }

    /// Anything the page used to spell out under the rows.
    private var showsInfoButton: Bool {
        state.explanation != nil || state.energyApps != nil
    }

    private var infoButton: some View {
        Button {
            showsInfo.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 13, weight: .regular))
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(StatusPanelPressStyle(cornerRadius: 16))
        .foregroundStyle(.secondary)
        .accessibilityLabel(localization.string(.batteryDetailsInfo))
        .help(localization.string(.batteryDetailsInfo))
        .popover(isPresented: $showsInfo, arrowEdge: .bottom) {
            infoContent
                .frame(width: 280, alignment: .leading)
                .padding(12)
        }
    }

    @ViewBuilder private var infoContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let explanation = state.explanation {
                Text(explanation)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.powerFlow?.system != nil {
                Text(localization.string(.batteryPowerSystemExplanation))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let ranking = state.energyApps {
                Text(localization.string(ranking.basis == .cpuEnergy
                    ? .batteryEnergyCPUExplanation : .batteryEnergyActivityExplanation))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
