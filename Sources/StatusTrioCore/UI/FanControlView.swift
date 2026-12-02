import SwiftUI
import PowerHelperProtocol

struct FanControlView: View {
    @ObservedObject var controller: FanControlController
    @ObservedObject var settings: SettingsStore
    let range: ClosedRange<Int>
    let actualRPM: Double?
    let modeTint: Color
    let sliderTint: Color

    @EnvironmentObject private var localization: Localization
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var helper = PrivilegedHelperManager.shared
    @State private var draft: Int?
    @State private var isEditing = false
    @State private var manualRequest: Int?

    private var canUseHelper: Bool { settings.enablesFanControl && helper.isReady }
    private var isManual: Bool { controller.targetRPM != nil }
    private var canEdit: Bool { canUseHelper && isManual && !controller.isApplying && controller.helperStatus == .ready }
    private var defaultRPM: Int {
        let minimum = Double(range.lowerBound)
        let maximum = Double(range.upperBound)
        let observed = actualRPM.flatMap { $0.isFinite ? $0 : nil } ?? minimum
        return Int(min(maximum, max(minimum, observed)).rounded(.up))
    }
    private var currentRPM: Int { draft ?? controller.targetRPM ?? defaultRPM }
    private var fraction: Double {
        Double(currentRPM - range.lowerBound) / Double(range.upperBound - range.lowerBound)
    }

    var body: some View {
        VStack(spacing: 3) {
            modePicker
            PanelLevelSlider(
                value: Binding(get: { fraction }, set: updateDraft),
                label: isManual ? localization.format(.fanControlTarget, rpmText) : localization.string(.fanControlSlider),
                isEnabled: canEdit,
                tint: sliderTint,
                accessibilityLabel: localization.string(.fanControlSlider),
                accessibilityValue: isManual ? rpmText : localization.string(.fanControlAutomatic),
                onEditingChanged: editingChanged
            )
            .opacity(canEdit ? 1 : 0.48)
            statusRow
        }
        .padding(7)
        .background {
            Color.clear
                .modifier(StatusPanelSurface(cornerRadius: 13))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: manualRequest) {
            guard let rpm = manualRequest else { return }
            await prepareManualControl(rpm)
            if !Task.isCancelled { manualRequest = nil }
        }
        .onDisappear { manualRequest = nil }
        .onChange(of: helper.isReady) { ready in
            if !ready { controller.endSession() }
        }
        .onChange(of: controller.targetRPM) { _ in if !isEditing { draft = nil } }
        .onChange(of: controller.isApplying) { applying in
            if !applying && !isEditing { draft = nil }
        }
    }

    private var rpmText: String { HardwareDetailFormat.rpm(Double(currentRPM)) }

    private var modePicker: some View {
        HStack(spacing: 0) {
            modeButton(.fanControlAutomatic, manual: false)
            modeButton(.fanControlManual, manual: true)
        }
        .background(alignment: .leading) {
            GeometryReader { geometry in
                let width = geometry.size.width / 2
                Color.clear
                    .modifier(StatusPanelSurface(cornerRadius: 14, isCapsule: true, tint: modeTint.opacity(0.38)))
                    .overlay { Capsule().strokeBorder(modeTint.opacity(0.58), lineWidth: 0.65) }
                    .frame(width: width)
                    .opacity(controller.failure == .restoreFailed ? 0 : 1)
                    .offset(x: isManual ? width : 0)
                    .animation(reduceMotion ? nil : StatusPanelContentMotion.geometry, value: isManual)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(2)
        .background(.primary.opacity(0.07), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(localization.string(.fanControlMode))
        .disabled(manualRequest != nil || controller.isApplying)
    }

    private func modeButton(_ title: LocalizationKey, manual: Bool) -> some View {
        let selected = isManual == manual && controller.failure != .restoreFailed
        return Button {
            if manual {
                if !isManual { manualRequest = defaultRPM }
            } else if isManual || controller.failure == .restoreFailed {
                controller.setTarget(nil)
            }
        } label: {
            Text(localization.string(title))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 27)
                .contentShape(Capsule())
        }
        .buttonStyle(StatusPanelPressStyle(cornerRadius: 14, isSubtle: true))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .disabled(manual ? !helper.isAvailable || controller.failure == .restoreFailed :
                  !canUseHelper && (isManual || controller.failure == .restoreFailed))
    }

    private func prepareManualControl(_ rpm: Int) async {
        guard !Task.isCancelled else { return }
        if !settings.enablesFanControl { settings.enablesFanControl = true }
        let ready = helper.isReady ? true : await helper.verifyForUse()
        guard !Task.isCancelled else { return }
        if !ready && helper.requiresApproval {
            helper.openLoginItemsSettings()
            return
        }
        await controller.refreshHelper(ready)
        guard !Task.isCancelled, helper.isReady else { return }
        controller.setTarget(rpm)
    }

    @ViewBuilder private var statusRow: some View {
        if manualRequest != nil || controller.isApplying {
            status(.fanControlApplying)
        } else if let failure = controller.failure {
            switch failure {
            case .systemControl, .busy: status(.fanControlSystemControl)
            case .restoreFailed: status(.fanControlRestoreFailed)
            default: status(.fanControlWriteFailed)
            }
        } else if settings.enablesFanControl && helper.requiresApproval && !helper.isReady {
            status(.fanControlNeedsApproval)
        } else if controller.helperStatus == .needsUpdate {
            status(.quickActionsHelperNeedsUpdate)
        } else if controller.helperStatus == .unavailable {
            status(.quickActionsHelperUnavailable)
        }
    }

    private func status(_ title: LocalizationKey) -> some View {
        Text(localization.string(title))
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 5)
    }

    private func updateDraft(_ fraction: Double) {
        guard canEdit, fraction.isFinite else { return }
        let rpm: Int
        if fraction <= 0 {
            rpm = range.lowerBound
        } else if fraction >= 1 {
            rpm = range.upperBound
        } else {
            let raw = Double(range.lowerBound) + fraction * Double(range.upperBound - range.lowerBound)
            rpm = min(range.upperBound, max(range.lowerBound, Int((raw / 50).rounded()) * 50))
        }
        if isEditing { draft = rpm } else { controller.setTarget(rpm) }
    }

    private func editingChanged(_ editing: Bool) {
        isEditing = editing
        guard !editing, let rpm = draft else { return }
        if !canEdit || rpm == controller.targetRPM {
            draft = nil
        } else {
            controller.setTarget(rpm)
        }
    }
}
