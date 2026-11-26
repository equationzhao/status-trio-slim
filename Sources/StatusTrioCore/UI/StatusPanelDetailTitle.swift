import SwiftUI

/// Whether the detail page is hosted in the attached side window.
private struct StatusPanelDetailHostKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var statusPanelDetailHost: Bool {
        get { self[StatusPanelDetailHostKey.self] }
        set { self[StatusPanelDetailHostKey.self] = newValue }
    }
}

struct StatusPanelDetailTitle: View {
    @Environment(\.statusPanelBoldTextEnabled) private var panelBoldText
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 15, weight: panelBoldText ? .bold : .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.vertical, 3)
            .allowsHitTesting(false)
            .accessibilityAddTraits(.isHeader)
    }
}
