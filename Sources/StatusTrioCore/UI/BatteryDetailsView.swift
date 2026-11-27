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
                    StatusPanelDetailTitle(title: state.title)
                        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    if chargeToFullNow.isChargingToFull {
                        Text(localization.string(.batteryActionChargeToFullNowCharging))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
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
}
