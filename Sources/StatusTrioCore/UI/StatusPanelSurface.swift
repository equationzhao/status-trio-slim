import SwiftUI

enum StatusPanelGlassAnchor: Hashable, Sendable {
    case battery, wifi, ethernet, inputSource, hardware

    init?(route: StatusPanelRoute) {
        switch route {
        case .summary: return nil
        case .battery: self = .battery
        case .wifi: self = .wifi
        case .ethernet: self = .ethernet
        case .inputSource: self = .inputSource
        case .hardwareDetail: self = .hardware
        }
    }
}

private struct StatusPanelGlassNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

private struct StatusPanelDetailGlassAnchorKey: EnvironmentKey {
    static let defaultValue: StatusPanelGlassAnchor? = nil
}

extension EnvironmentValues {
    var statusPanelGlassNamespace: Namespace.ID? {
        get { self[StatusPanelGlassNamespaceKey.self] }
        set { self[StatusPanelGlassNamespaceKey.self] = newValue }
    }

    var statusPanelDetailGlassAnchor: StatusPanelGlassAnchor? {
        get { self[StatusPanelDetailGlassAnchorKey.self] }
        set { self[StatusPanelDetailGlassAnchorKey.self] = newValue }
    }
}

struct StatusPanelSurface: ViewModifier {
    var cornerRadius: CGFloat
    var isInteractive = false
    var glassAnchor: StatusPanelGlassAnchor?
    @Environment(\.panelCardSurfaceStyle) private var style
    @Environment(\.statusPanelUsesGlass) private var usesGlass
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *), usesGlass {
            content.modifier(StatusPanelGlassSurface(
                shape: shape,
                isInteractive: isInteractive,
                anchor: glassAnchor
            ))
        } else {
            let highlight: Color = scheme == .dark ? .white : .black
            content.background(shape.fill(highlight.opacity(style == .solid ? 0.065 : 0.075)))
        }
    }
}

@available(macOS 26.0, *)
struct StatusPanelGlassSurface: ViewModifier {
    let shape: RoundedRectangle
    var tint: Color?
    var isInteractive = false
    var anchor: StatusPanelGlassAnchor?
    @Environment(\.statusPanelGlassNamespace) private var namespace

    @ViewBuilder func body(content: Content) -> some View {
        let glass = Glass.clear.tint(tint).interactive(isInteractive)
        if let anchor, let namespace {
            // Match the surface in window coordinates and leave its labels in
            // their own layout during the page crossfade.
            content.background {
                Color.clear
                    .glassEffect(glass, in: shape)
                    .glassEffectID(anchor, in: namespace)
                    .glassEffectTransition(.matchedGeometry)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } else {
            content.glassEffect(glass, in: shape)
        }
    }
}

/// A soft contrast wash behind the panel, drawn without blurring the desktop.
struct StatusPanelContrastWash: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geometry in
            let horizontal = makeStops(length: geometry.size.width)
            let vertical = makeStops(length: geometry.size.height)
            (scheme == .dark ? Color.black : Color.white)
                .opacity(0.14)
                .mask {
                    LinearGradient(stops: horizontal, startPoint: .leading, endPoint: .trailing)
                        .mask {
                            LinearGradient(stops: vertical, startPoint: .top, endPoint: .bottom)
                        }
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func makeStops(length: CGFloat) -> [Gradient.Stop] {
        let feather = min(0.5, 36 / max(1, length))
        return [
            .init(color: .clear, location: 0),
            .init(color: .black.opacity(0.5), location: feather / 2),
            .init(color: .black, location: feather),
            .init(color: .black, location: 1 - feather),
            .init(color: .black.opacity(0.5), location: 1 - feather / 2),
            .init(color: .clear, location: 1)
        ]
    }
}

private struct StatusPanelUsesGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var statusPanelUsesGlass: Bool {
        get { self[StatusPanelUsesGlassKey.self] }
        set { self[StatusPanelUsesGlassKey.self] = newValue }
    }
}

struct StatusPanelPressStyle: ButtonStyle {
    var cornerRadius: CGFloat = 9
    var hoverEnabled: Bool = true
    var usesNativeGlassFeedback = false
    var glassAnchor: StatusPanelGlassAnchor?
    @Environment(\.statusPanelUsesGlass) private var usesGlass
    @Environment(\.statusPanelGlassNamespace) private var namespace

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if usesNativeGlassFeedback && usesGlass && (glassAnchor == nil || namespace == nil) {
            configuration.label
        } else {
            PressBody(configuration: configuration, cornerRadius: cornerRadius, hoverEnabled: hoverEnabled)
        }
    }

    private struct PressBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        let hoverEnabled: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background {
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .fill(Color.primary.opacity(
                            isEnabled && configuration.isPressed ? 0.12 : (isEnabled && isHovered ? 0.065 : 0)
                        ))
                }
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.975 : 1)
                .animation(
                    reduceMotion ? nil : .easeOut(duration: configuration.isPressed ? 0.075 : 0.14),
                    value: configuration.isPressed
                )
                .onHover { isHovered = hoverEnabled && $0 }
        }
    }
}
