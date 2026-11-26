import SwiftUI

struct EthernetLinkView: View {
    @EnvironmentObject private var localization: Localization
    let state: PanelDetailState
    let onBack: () -> Void
    let onOpenNetworkSettings: () -> Void
    let onOpenSharingSettings: () -> Void
    let onCopyValue: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HardwareDetailCard(onBack: onBack) {
                VStack(alignment: .leading, spacing: 8) {
                    StatusPanelDetailTitle(title: state.title)
                }
            }

            HardwareDetailCard {
                VStack(alignment: .leading, spacing: 10) {
                    PanelDetailRowsView(detailRows: state.rows, onCopyValue: onCopyValue)
                    Divider()
                    Button(localization.string(.ethernetActionOpenSettings), action: onOpenNetworkSettings)
                        .buttonStyle(.plain)
                    Button(localization.string(.networkActionShareInternet), action: onOpenSharingSettings)
                        .buttonStyle(.plain)
                        .help(localization.string(.networkActionShareInternetHelp))
                }
                .font(.caption)
            }
        }
    }
}
