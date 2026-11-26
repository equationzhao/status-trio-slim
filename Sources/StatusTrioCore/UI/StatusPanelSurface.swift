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
    var isCapsule = false
    var tint: Color?
    var isInteractive = false
    var glassAnchor: StatusPanelGlassAnchor?
    @Environment(\.panelCardSurfaceStyle) private var style
    @Environment(\.statusPanelUsesGlass) private var usesGlass
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if isCapsule {
            applySurface(to: content, in: Capsule(style: .continuous))
        } else {
            applySurface(to: content, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }

    @ViewBuilder
    private func applySurface<S: Shape>(to content: Content, in shape: S) -> some View {
        if #available(macOS 26.0, *), usesGlass {
            content.modifier(StatusPanelGlassSurface(
                shape: shape,
                tint: tint,
                isInteractive: isInteractive,
                anchor: glassAnchor
            ))
        } else {
            let highlight: Color = scheme == .dark ? .white : .black
            content.background(shape.fill(tint ?? highlight.opacity(style == .solid ? 0.065 : 0.075)))
        }
    }
}

@available(macOS 26.0, *)
private struct StatusPanelGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color?
    var isInteractive = false
    var anchor: StatusPanelGlassAnchor?
    @Environment(\.statusPanelGlassNamespace) private var namespace

    @ViewBuilder func body(content: Content) -> some View {
        let glass = Glass.regular.tint(tint).interactive(isInteractive)
        if let anchor, let namespace {
            content
                .glassEffect(glass, in: shape)
                .glassEffectID(anchor, in: namespace)
                .glassEffectTransition(.matchedGeometry)
        } else {
            content
                .glassEffect(glass, in: shape)
                .glassEffectTransition(.materialize)
        }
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
    @Environment(\.statusPanelUsesGlass) private var usesGlass

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *), usesNativeGlassFeedback && usesGlass {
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

private enum StatusPanelContentPhase {
    case entering, visible, leaving
}

private struct StatusPanelContentPhaseKey: EnvironmentKey {
    static let defaultValue = StatusPanelContentPhase.visible
}

private struct StatusPanelPagePhase: ViewModifier {
    let phase: StatusPanelContentPhase

    func body(content: Content) -> some View {
        content.environment(\.statusPanelContentPhase, phase)
    }
}

private extension EnvironmentValues {
    var statusPanelContentPhase: StatusPanelContentPhase {
        get { self[StatusPanelContentPhaseKey.self] }
        set { self[StatusPanelContentPhaseKey.self] = newValue }
    }
}

struct StatusPanelContentMotion: ViewModifier {
    static let geometry = Animation.interpolatingSpring(mass: 1, stiffness: 634, damping: 50.36)
    static let settlingTime: Duration = .milliseconds(360)

    static var pageTransition: AnyTransition {
        .asymmetric(
            insertion: .modifier(active: StatusPanelPagePhase(phase: .entering),
                                 identity: StatusPanelPagePhase(phase: .visible)),
            removal: .modifier(active: StatusPanelPagePhase(phase: .leaving),
                               identity: StatusPanelPagePhase(phase: .visible))
        )
    }

    var isPrimary = false
    @Environment(\.statusPanelContentPhase) private var phase

    func body(content: Content) -> some View {
        content.opacity(phase == .visible ? 1 : 0)
            .animation(phase == .visible ? .easeOut(duration: 0.15).delay(isPrimary ? 0.055 : 0.085)
                                         : .easeOut(duration: 0.09), value: phase)
    }
}
