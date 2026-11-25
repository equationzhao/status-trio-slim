// Modified for Status Trio Slim.
import SwiftUI

/// The state-dependent parts of the popover footer, kept as plain data so the
/// settings label can be asserted without rendering a view.
enum PopoverFooterPresentation {
    /// Keep development identity in Settings About, not in the compact menu.
    static func settingsLabel(title: String, developmentSuffix _: String?) -> String {
        title
    }
}

struct PopoverFooterView: View {
    @EnvironmentObject private var localization: Localization
    let openSettings: () -> Void

    private var settingsTitle: String {
        PopoverFooterPresentation.settingsLabel(
            title: localization.string(.menuSettings),
            developmentSuffix: AppMetadata.developmentCodename
        )
    }

    var body: some View {
        Button(action: openSettings) {
            HStack(spacing: 6) {
                Label(settingsTitle, systemImage: "gearshape")
                    .lineLimit(1)
                    .truncationMode(.tail)

                if let developmentCodename = AppMetadata.developmentCodename {
                    Text(developmentCodename)
                        .font(.caption2)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(1)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(",", modifiers: .command)
        .accessibilityLabel(settingsTitle)
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}
