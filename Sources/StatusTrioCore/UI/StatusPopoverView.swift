// Modified for Status Trio Slim.
import AppKit
import SwiftUI

struct StatusPopoverView: View {
    /// Which window hosts this view. The primary window keeps the summary while
    /// a detail is shown beside it; the detail window renders only the page.
    enum Host {
        case primary
        case detail
    }

    @ObservedObject var panel: StatusPanelViewModel
    /// Observed so the Low Power Mode control appears the moment the helper is
    /// approved — reading `.isReady` off the shared manager without observing
    /// it left the control invisible until the popover was recreated.
    @ObservedObject private var helper: PrivilegedHelperManager = .shared
    let scrollTargets: PopoverScrollTargets
    /// The panel window's current height budget (#237). The content caps and
    /// scrolls itself at the same number the window uses, so the two never
    /// disagree about how tall the panel may get.
    @ObservedObject var layoutMetrics: StatusPanelLayoutMetrics
    let requestWiFiNameAccess: () -> Void
    let requestBluetoothAuthorization: () -> Void
    let openWiFiSettings: () -> Void
    let openNetworkSettings: () -> Void
    let openSharingSettings: () -> Void
    let openLocationSettings: () -> Void
    let openBluetoothSettings: () -> Void
    let openBluetoothPermissionSettings: () -> Void
    let openSoundSettings: () -> Void
    let openSoundInputSettings: () -> Void
    var openDisplaySettings: () -> Void = {}
    let openKeyboardSettings: () -> Void
    /// Reject measurements from a retained tree after its hosting controller is replaced.
    var contentMeasurementID: UUID? = nil
    var host: Host = .primary
    var fanControl: FanControlController?

    /// Fill colour of the panel's level sliders, from General settings (#359).
    /// `.automatic` follows the label colour (white on a dark panel, black on a
    /// light one) instead of pinning a fixed value.
    private var levelSliderFillColor: Color {
        switch panel.panelLevelSliderColor {
        case .automatic:
            return .primary
        case let .custom(color):
            return IconAppearanceColorConversion.color(from: color)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var glassNamespace

    private var usesGlass: Bool { panel.effectivePanelBackgroundStyle == .liquidGlass }

    var body: some View {
        StatusPanelScrollArea(
            maximumHeight: layoutMetrics.maximumPanelHeight,
            fillsWindow: layoutMetrics.fillsWindow,
            onNaturalHeight: {
                layoutMetrics.measure(contentHeight: $0, from: contentMeasurementID)
            }
        ) {
            routeContent
                .environment(\.statusPanelManagesScrolling, true)
                .environment(\.airPodsConversationCache, panel.store.airPodsConversationCache)
                .environment(\.statusPanelVisibility, layoutMetrics.visibilityPublisher)
        } footer: {
            EmptyView()
        }
        .environment(\.panelCardSurfaceStyle, PanelCardSurfaceStyle.resolve(panel.effectivePanelBackgroundStyle))
        .environment(\.statusPanelDetailHost, host == .detail)
        .frame(width: StatusPanelDetailPlacement.width)
        .environment(\.statusPanelUsesGlass, usesGlass)
        .environment(\.statusPanelBoldTextEnabled, panel.statusPanelBoldTextEnabled)
        .environment(\.statusPanelMediumTextEnabled, panel.statusPanelMediumTextEnabled)
    }

    private var visibleRoute: StatusPanelRoute {
        if host == .primary && panel.detailPresentation == .alongside { return .summary }
        return panel.route
    }

    private var animatesRouteChanges: Bool {
        !reduceMotion && layoutMetrics.isPresented && host == .primary
    }

    private var routeContent: some View {
        buildPageStack()
            .animation(animatesRouteChanges ? StatusPanelContentMotion.geometry : nil, value: visibleRoute)
            .padding(.horizontal, StatusPanelDetailPlacement.contentInset)
            .padding(.top, 20)
            .padding(.bottom, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func buildPageStack() -> some View {
        if #available(macOS 26.0, *), usesGlass {
            GlassEffectContainer(spacing: 0) {
                pageStack
            }
        } else {
            pageStack
        }
    }

    private var pageStack: some View {
        let route = visibleRoute
        let transition = animatesRouteChanges ? StatusPanelContentMotion.pageTransition : .identity
        return ZStack(alignment: .topLeading) {
            if route == .summary {
                if host == .primary {
                    summary.transition(transition)
                }
            } else {
                pageContent(for: route)
                    .environment(\.statusPanelDetailGlassAnchor, StatusPanelGlassAnchor(route: route))
                    .transition(transition)
            }
        }
        .environment(\.statusPanelGlassNamespace, !reduceMotion && host == .primary ? glassNamespace : nil)
    }

    @ViewBuilder
    private func pageContent(for route: StatusPanelRoute) -> some View {
        switch route {
            case .summary:
                EmptyView()
            case .battery:
                BatteryDetailsView(
                    state: panel.batteryDetails,
                    onBack: { panel.showSummaryPage() },
                    onCopyValue: { copyValue($0) },
                    onAppear: { panel.actions.batteryDetailsAppeared() },
                    reservesPowerFlowSpace: panel.settings.showsBatteryPowerFlow
                        && panel.settings.batteryPowerDisplayOptions.showsAnyPower,
                    chargeToFullNow: panel.chargeToFullNowPresentation,
                    onChargeToFullNow: { panel.actions.requestChargeToFullNow() }
                )
            case .wifi:
                WiFiNetworkListView(
                    state: panel.wifiDetails,
                    onBack: { panel.showSummaryPage() },
                    onRequestNameAccess: requestWiFiNameAccess,
                    onOpenWiFiSettings: openWiFiSettings,
                    onOpenLocationSettings: openLocationSettings,
                    onSetPower: { panel.actions.setWiFiPower($0) },
                    wifiPowerRequiresConfirmation: WiFiPowerTogglePolicy.requiresConfirmation(
                        for: panel.store.popupSnapshot.wifi.state,
                        confirmsPowerOff: panel.settings.confirmsWiFiPowerOff
                    ),
                    onRefresh: { panel.actions.refreshWiFi() },
                    onOpenSharingSettings: openSharingSettings,
                    onCopyValue: { copyValue($0) }
                )
            case .ethernet:
                EthernetLinkView(
                    state: panel.wiredDetails,
                    onBack: { panel.showSummaryPage() },
                    onOpenNetworkSettings: openNetworkSettings,
                    onOpenSharingSettings: openSharingSettings,
                    onCopyValue: { copyValue($0) }
                )
            case .inputSource:
                InputSourceListView(
                    state: panel.inputSource,
                    onBack: { panel.showSummaryPage() },
                    onSelect: { panel.actions.selectInputSource($0) },
                    onOpenKeyboardSettings: openKeyboardSettings
                )
            case let .hardwareDetail(kind):
                HardwareDetailView(kind: kind,
                                   hardware: panel.hardwareMonitor,
                                   onBack: { panel.showSummaryPage() },
                                   metricColors: panel.hardwareMonitorMetricColors,
                                   diskRingColor: panel.hardwareDiskRingColor,
                                   topApps: panel.showsHardwareTopApps ? panel.topApps : nil,
                                   downloadCapMbps: panel.settings.hardwareDownloadCapMbps,
                                   uploadCapMbps: panel.settings.hardwareUploadCapMbps,
                                   networkChartFixedScale: panel.settings.hardwareNetworkChartFixedScale,
                                   historyWindowSeconds: panel.settings.hardwareHistoryWindowSeconds,
                                   fanControl: kind == .fan ? fanControl : nil,
                                   fanControlSettings: panel.settings,
                                   fanSliderTint: levelSliderFillColor)
                    .id(kind)
        }
    }

    private var summary: some View {
        let sections = displayedSections
        return VStack(alignment: .leading, spacing: 13) {
            ForEach(sections) { section in
                if usesGlass, section != .hardwareMonitor, section != .battery {
                    popupSection(section)
                        .padding(9)
                        .modifier(StatusPanelContentMotion(isPrimary: glassAnchor(for: section) != nil))
                        .modifier(StatusPanelSurface(cornerRadius: 18, glassAnchor: glassAnchor(for: section)))
                } else {
                    popupSection(section)
                }
            }
        }
        // The volume device list is summary-only: keep its lifecycle tied to
        // this page so leaving for a detail route stops it, while scrolling a
        // long summary does not.
        .task(id: [
            panel.listeningModeTaskID,
            String(panel.visiblePopupSections.contains(.bluetooth)),
            String(panel.visiblePopupSections.contains(.volume))
        ]) {
            if panel.store.isPopoverVisible,
               panel.visiblePopupSections.contains(.bluetooth) || panel.visiblePopupSections.contains(.volume) {
                panel.actions.volumeListChanged()
            } else {
                panel.actions.volumeListDisappeared()
            }
        }
        .onDisappear { panel.actions.volumeListDisappeared() }
    }

    private func glassAnchor(for section: PopupSection) -> StatusPanelGlassAnchor? {
        switch section {
        case .inputSource:
            return .inputSource
        case .network:
            switch panel.network.intent {
            case .wifiDetails: return .wifi
            case .wiredDetails: return .ethernet
            default: return nil
            }
        default:
            return nil
        }
    }

    /// The summary sections actually rendered: the brightness section is
    /// dropped when every display is hidden, so no empty section or dangling
    /// separator is left behind (#241).
    private var displayedSections: [PopupSection] {
        panel.displayedSummarySections.filter { section in
            guard section == .quickActions else { return true }
            // Drop the whole keep-awake section when both pills are turned off.
            return panel.settings.showsKeepScreenButton || panel.settings.showsLidSleepButton
        }
    }

    @ViewBuilder
    private func popupSection(_ section: PopupSection) -> some View {
        switch section {
        case .battery:
            BatteryStatusView(
                state: panel.battery,
                cautionColor: .yellow,
                onOpenBatteryDetails: { panel.showBatteryPage() },
                lowPowerMode: panel.store.lowPowerMode,
                showsLowPowerToggle: panel.settings.controlsLowPowerMode
                    && helper.isReady,
                highPowerMode: panel.store.highPowerMode,
                chargeToFullNow: panel.summaryChargeToFullNowPresentation,
                onChargeToFullNow: {
                    panel.actions.requestChargeToFullNow()
                }
            )
        case .quickActions:
            QuickActionsCardView(
                control: panel.store.sleepControl,
                showsDisplay: panel.settings.showsKeepScreenButton,
                showsLid: panel.settings.showsLidSleepButton
            )
        case .network:
            WiFiPowerSummaryView(panel: panel,
                state: panel.network,
                onOpenWiFiDetails: { panel.showWiFiPage() },
                onOpenWiredDetails: { panel.showWiredPage() },
                onRequestNameAccess: requestWiFiNameAccess,
                onOpenWiFiSettings: openWiFiSettings,
                onOpenNetworkSettings: openNetworkSettings,
                onOpenLocationSettings: openLocationSettings
            )
        case .vpn:
            VPNStatusView(state: panel.vpn) { enabled in
                panel.actions.setVPNPower(enabled)
            }
        case .bluetooth:
            BluetoothStatusView(
                controller: panel.store.bluetoothDevices,
                radioPower: panel.store.bluetoothPower,
                mobileBatteryController: panel.store.mobileBattery,
                showsBatteryLevels: panel.settings.showsBluetoothBatteryLevels,
                showsAppleDevicesAndBattery: panel.settings.showsAppleDevicesAndBattery,
                nearbyBLESelections: panel.settings.nearbyBLESelections,
                trustedAppleDeviceMetadata: panel.settings.trustedAppleDeviceMetadata,
                currentTrustedAppleCandidates: panel.store.trustedAppleDeviceCandidates,
                appleDeviceLastSuccessfulIDs: panel.store.appleDeviceLastSuccessfulIDs,
                trustedDiscoveryGeneration: panel.store.trustedAppleDeviceDiscoveryGeneration,
                listOptions: panel.settings.bluetoothDeviceListOptions,
                showsRadioPowerControl: panel.settings.showsBluetoothPowerControl,
                showsBluetoothInStatusPanel: panel.settings.enabledPopupSections.contains(.bluetooth),
                listeningModePresentations: panel.settings.showsBluetoothListeningMode
                    ? panel.store.bluetoothListeningModes.huaweiBluetoothRowPresentations
                    : [:],
                onSelectListeningMode: { panel.actions.setListeningMode(address: $0, mode: $1) },
                onRequestAuthorization: requestBluetoothAuthorization,
                onOpenBluetoothSettings: openBluetoothSettings,
                onOpenBluetoothPermissionSettings: openBluetoothPermissionSettings,
                onSetRadioPower: { enabled in
                    panel.actions.setBluetoothPower(enabled)
                },
                layoutSnapshots: panel.layoutSnapshots
            )
        case .volume:
            VolumeControlsSection(
                model: panel.volumeControl,
                actions: panel.actions,
                scrollTargets: scrollTargets,
                onOpenSoundSettings: openSoundSettings,
                fillColor: levelSliderFillColor,
                matchesBrightnessThickness: panel.panelLevelSliderMatchesBrightnessThickness
            )
        case .brightness:
            BrightnessControlsView(
                state: panel.brightness,
                actions: panel.actions,
                scrollTargets: scrollTargets,
                onOpenDisplaySettings: openDisplaySettings,
                fillColor: levelSliderFillColor
            )
        case .audioInput:
            AudioInputControlsView(
                state: panel.audioInput,
                actions: panel.actions,
                scrollTargets: scrollTargets,
                onOpenSoundSettings: openSoundInputSettings,
                fillColor: levelSliderFillColor,
                matchesBrightnessThickness: panel.panelLevelSliderMatchesBrightnessThickness
            )
        case .inputSource:
            InputSourceStatusView(
                state: panel.inputSource,
                onOpen: { panel.showInputSourcePage() },
                onOpenKeyboardSettings: openKeyboardSettings
            )
        case .hardwareMonitor:
            HardwareMonitorSummaryView(model: panel.hardwareMonitor,
                                       metricColors: panel.hardwareMonitorMetricColors,
                                       diskColor: panel.hardwareDiskRingColor,
                                       showsRings: panel.showsHardwareRings,
                                       showsSummaryRow: panel.showsHardwareSummaryRow,
                                       onOpenHardwareDetail: { panel.showHardwareDetail($0) },
                                       ringSlots: HardwareRingSlot.allCases.filter {
                                           panel.enabledHardwareRingSlots.contains($0)
                                       },
                                       memoryRingDisplayMode: panel.memoryRingDisplayMode,
                                       ssdRingDisplayMode: panel.ssdRingDisplayMode,
                                       ssdIncludeExternalInPercent: panel.hardwareSSDIncludeExternalInPercent,
                                       ssdSelectedExternalPaths: panel.hardwareSSDExternalVolumePaths,
                                       cpuRingCenterContent: panel.cpuRingCenterContent,
                                       gpuRingCenterContent: panel.gpuRingCenterContent,
                                       hardwareTemperatureMonitoringEnabled: panel.hardwareTemperatureMonitoringEnabled,
                                       summaryMetrics: panel.enabledHardwareSummaryMetrics)
        }
    }

    private func copyValue(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

private struct WiFiPowerSummaryView: View {
    @ObservedObject var panel: StatusPanelViewModel
    @ObservedObject private var store: SystemStatusStore
    let state: PanelSummaryState
    let onOpenWiFiDetails: () -> Void
    let onOpenWiredDetails: () -> Void
    let onRequestNameAccess: () -> Void
    let onOpenWiFiSettings: () -> Void
    let onOpenNetworkSettings: () -> Void
    let onOpenLocationSettings: () -> Void

    init(panel: StatusPanelViewModel, state: PanelSummaryState, onOpenWiFiDetails: @escaping () -> Void, onOpenWiredDetails: @escaping () -> Void, onRequestNameAccess: @escaping () -> Void, onOpenWiFiSettings: @escaping () -> Void, onOpenNetworkSettings: @escaping () -> Void, onOpenLocationSettings: @escaping () -> Void) {
        self.panel = panel
        self.store = panel.store
        self.state = state
        self.onOpenWiFiDetails = onOpenWiFiDetails
        self.onOpenWiredDetails = onOpenWiredDetails
        self.onRequestNameAccess = onRequestNameAccess
        self.onOpenWiFiSettings = onOpenWiFiSettings
        self.onOpenNetworkSettings = onOpenNetworkSettings
        self.onOpenLocationSettings = onOpenLocationSettings
    }

    var body: some View {
        NetworkStatusView(
            showsWiFiPowerControl: WiFiPowerControlVisibility.showsSummaryToggle(
                state: store.popupSnapshot.wifi.state,
                isEnabled: panel.settings.showsWiFiPowerControl
            ),
            wifiPowerIsOn: WiFiPowerControlVisibility.isRadioOn(state: store.popupSnapshot.wifi.state),
            wifiPowerCanSet: !store.wifiPowerIsChanging,
            wifiPowerRequiresConfirmation: WiFiPowerTogglePolicy.requiresConfirmation(
                for: store.popupSnapshot.wifi.state,
                confirmsPowerOff: panel.settings.confirmsWiFiPowerOff
            ),
            wifiPowerFailed: store.wifiPowerFailed,
            onSetWiFiPower: { store.setWiFiPower($0) },
            state: state, onOpenWiFiDetails: onOpenWiFiDetails, onOpenWiredDetails: onOpenWiredDetails,
            onRequestNameAccess: onRequestNameAccess, onOpenWiFiSettings: onOpenWiFiSettings,
            onOpenNetworkSettings: onOpenNetworkSettings, onOpenLocationSettings: onOpenLocationSettings
        )
    }
}
