// Modified for Status Trio Slim.
import AppKit
import SwiftUI
import XCTest
@testable import StatusTrioCore

@MainActor
final class BatteryDetailsLayoutTests: XCTestCase {
    func testBatteryPageFitsPopoverInEnglishAndChinese() async throws {
        for language in [AppLanguage.english, .simplifiedChinese] {
            let power = try await render(language: language, available: true)
            let unavailable = try await render(language: language, available: false)
            let collecting = try await render(language: language, available: false, collecting: true)
            XCTAssertLessThan(power.height, 380)
            XCTAssertLessThan(unavailable.height, power.height)
            XCTAssertLessThan(collecting.height, power.height)
            _ = try await renderSummary(language: language, isPresent: true)
            _ = try await renderSummary(language: language, isPresent: false)
        }
    }

    func testRuntimeSubtitleExpandsRatherThanTruncatesInEveryLanguage() async throws {
        for language in AppLanguage.allCases {
            for observesHighPower in [false, true] {
                let unknown = try await renderSummary(
                    language: language, isPresent: true,
                    lowPower: true, observesHighPower: observesHighPower
                )
                let estimated = try await renderSummary(
                    language: language, isPresent: true,
                    minutes: 685, lowPower: true, observesHighPower: observesHighPower
                )
                XCTAssertEqual(estimated.width, 330, accuracy: 0.5)
                // 剩余时间的副标题是否换行取决于字体度量（CI 字体下中文/日文可单行放下），
                // 因此只要求加上估算时间后行高不缩水、且仍在预算内，而不强制「必须变高」。
                XCTAssertGreaterThanOrEqual(estimated.height, unknown.height, language.rawValue)
                XCTAssertLessThan(estimated.height, 150, language.rawValue)
            }
        }
    }

    func testConnectedPageFitsEveryLanguageWithAndWithoutSystemTelemetry() async throws {
        // The page now carries a second settings action below the system-power
        // one. Keep the budget tight enough that another whole row still fails.
        let heightBudget: CGFloat = 470
        for language in AppLanguage.allCases {
            let connected = try await render(language: language, available: true, connected: true)
            XCTAssertLessThan(connected.height, heightBudget, language.rawValue)
            let charging = try await render(language: language, available: true, connected: true, charging: true)
            XCTAssertLessThan(charging.height, heightBudget, language.rawValue)
            let missing = try await render(language: language, available: true, connected: true, systemAvailable: false)
            // The diagnostic system read-time row is gone, so a missing SMC
            // sample no longer changes the row count.
            XCTAssertLessThanOrEqual(abs(connected.height - missing.height), 1,
                                     "\(language.rawValue) must not add a read-time row")
        }
    }

    func testThreeDigitInputPowerStaysInsideTheFlowCard() async throws {
        let size = try await render(
            language: .english,
            available: true,
            connected: true,
            allPower: true,
            inputWatts: 110.23
        )
        XCTAssertEqual(size.width, 330, accuracy: 0.5)
    }

    func testBreakdownPageFitsPopoverWithFiveBranches() async throws {
        // Five branches are the tallest possible diagram; the page still has to
        // fit the popover without clipping the actions below it.
        let heightBudget: CGFloat = 620
        for language in AppLanguage.allCases {
            let split = try await render(language: language, available: true, connected: true,
                                         allPower: true, breakdown: true)
            XCTAssertLessThan(split.height, heightBudget, language.rawValue)
            let legacy = try await render(language: language, available: true, connected: true,
                                          allPower: true)
            XCTAssertGreaterThan(split.height, legacy.height, language.rawValue)
        }
    }

    func testPowerRibbonsJoinTheirCardsAndFollowMeasuredShares() throws {
        let state = BatteryPowerFlowState(
            input: .init(label: "Input", value: "28.12 W", watts: 28.12, kind: .input),
            destinations: [
                .init(label: "Battery", value: "0.00 W", watts: 0, kind: .charging),
                .init(label: "Display", value: "4.56 W", watts: 4.56, kind: .display),
                .init(label: "System", value: "23.56 W", watts: 23.56, kind: .system),
            ]
        )
        let layout = PowerFlowCardGeometry(state: state)
        let frames = layout.makeFrames(width: 302)
        let source = try XCTUnwrap(frames.source)
        let shares = state.destinations.map { state.flowFraction(for: $0) }
        let ribbons = layout.makeRibbons(source: source, destinations: frames.destinations, shares: shares)

        XCTAssertEqual(ribbons.map(\.destinationIndex), [1, 2])
        let display = try XCTUnwrap(ribbons.first)
        let system = try XCTUnwrap(ribbons.last)
        XCTAssertEqual(system.startWidth / display.startWidth, 23.56 / 4.56, accuracy: 0.01)
        XCTAssertLessThan(display.start.y + display.startWidth / 2, system.start.y - system.startWidth / 2)
        for ribbon in ribbons {
            let destination = frames.destinations[ribbon.destinationIndex]
            XCTAssertEqual(ribbon.start.x, source.maxX)
            XCTAssertEqual(ribbon.end, CGPoint(x: destination.minX, y: destination.midY))
            XCTAssertLessThanOrEqual(ribbon.endWidth, destination.height - 2 * PowerFlowCardGeometry.cornerRadius)
        }

        let withoutInput = PowerFlowCardGeometry(state: .init(input: nil, destinations: state.destinations))
        let destinationOnlyFrames = withoutInput.makeFrames(width: 302)
        XCTAssertEqual(destinationOnlyFrames.destinations.map(\.width), [302, 302, 302])
        XCTAssertTrue(withoutInput.makeRibbons(source: nil, destinations: destinationOnlyFrames.destinations,
                                              shares: shares).isEmpty)
    }

    func testBatteryDetailsShowChargeToFullAboveTheSettingsActions() async throws {
        let hidden = try await render(language: .english, available: true, connected: true)
        let available = try await render(
            language: .english,
            available: true,
            connected: true,
            chargeToFullNow: .available
        )
        let applying = try await render(
            language: .english,
            available: true,
            connected: true,
            chargeToFullNow: .applying
        )
        let charging = try await render(
            language: .english,
            available: true,
            connected: true,
            chargeToFullNow: .chargingToFull
        )

        XCTAssertEqual(available.width, 330, accuracy: 0.5)
        XCTAssertEqual(applying.width, 330, accuracy: 0.5)
        XCTAssertEqual(charging.width, 330, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(
            available.height,
            hidden.height + 20,
            "the details page must reserve a row for Charge to Full Now"
        )
        XCTAssertEqual(applying.height, available.height, accuracy: 0.5)
        XCTAssertGreaterThan(charging.height, hidden.height)
        XCTAssertLessThan(charging.height, available.height)
    }

    func testFullChargeActionAndStatusStayWithinTheBatterySummaryRow() async throws {
        for language in [AppLanguage.english, .simplifiedChinese] {
            let hidden = try await renderSummary(
                language: language, isPresent: true, lowPower: true, connectedToPower: true
            )
            let available = try await renderSummary(
                language: language, isPresent: true, lowPower: true,
                chargeToFullNow: .available, connectedToPower: true
            )
            let applying = try await renderSummary(
                language: language, isPresent: true, lowPower: true,
                chargeToFullNow: .applying, connectedToPower: true
            )
            let charging = try await renderSummary(
                language: language, isPresent: true, lowPower: true,
                chargeToFullNow: .chargingToFull, connectedToPower: true
            )
            for size in [available, applying, charging] {
                XCTAssertEqual(size.width, 330, accuracy: 0.5)
                XCTAssertEqual(size.height, hidden.height, accuracy: 0.5, language.rawValue)
            }
        }
    }

    func testBatteryActionGlyphsShareTheSummaryVisualCenter() async throws {
        let probe = try await renderSummaryActionProbe()
        let actions = probe.trailingGlyphRects(count: 3, minimumX: 200)
        XCTAssertEqual(actions.count, 2)
        let chevron = try XCTUnwrap(actions.first)
        let leaf = try XCTUnwrap(actions.last)
        let rowCenter = try XCTUnwrap(probe.glyphCenterY(from: 48, to: chevron.minX - 6))
        XCTAssertEqual(try XCTUnwrap(probe.glyphCenterY(in: chevron)), rowCenter, accuracy: 0.75)
        XCTAssertEqual(try XCTUnwrap(probe.glyphCenterY(in: leaf)), rowCenter, accuracy: 0.75)
    }

    func testFullPowerFlowAndApplicationListFitLightAndDarkPanels() async throws {
        for language in [AppLanguage.english, .simplifiedChinese, .german, .arabic] {
            for dark in [false, true] {
                let size = try await render(language: language, available: true, connected: true,
                    charging: true, allPower: true, dark: dark, energyApps: true)
                XCTAssertLessThan(size.height, 650, "\(language.rawValue) dark=\(dark)")
            }
        }
    }

    private func renderSummary(
        language: AppLanguage, isPresent: Bool,
        minutes: Int? = nil, lowPower: Bool = false,
        observesHighPower: Bool = false,
        chargeToFullNow: ChargeToFullNowPresentation = .hidden,
        connectedToPower: Bool = false
    ) async throws -> NSSize {
        let suite = "StatusTrioCoreTests.BatterySummary.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(language))
        let battery = BatteryStatus(
            rawPercentage: isPresent ? 80 : nil,
            isPresent: isPresent,
            isCharging: chargeToFullNow.isChargingToFull,
            timeToFullChargeMinutes: chargeToFullNow.isChargingToFull ? 52 : nil,
            timeToEmptyMinutes: minutes,
            isLowPowerMode: lowPower,
            isConnectedToPower: connectedToPower
        )
        let state = PanelPresentationMapper.battery(
            battery, localization: localization, chargeToFullNow: chargeToFullNow
        )
        if chargeToFullNow.isChargingToFull {
            XCTAssertTrue(state.subtitle.hasPrefix(localization.string(.batteryActionChargeToFullNowCharging)))
            XCTAssertTrue(state.subtitle.hasSuffix(localization.format(.batteryTimeToFullMinutes, 52)))
        }
        let view = BatteryStatusView(
            state: state,
            cautionColor: .yellow,
            onOpenBatteryDetails: {},
            lowPowerMode: LowPowerModeController(initialIsLowPowerMode: lowPower),
            showsLowPowerToggle: lowPower,
            highPowerMode: observesHighPower ? HighPowerModeController() : nil,
            chargeToFullNow: chargeToFullNow
        )
            .padding(14)
            .frame(width: 330)
            .background(Color(white: 0.96))
            .environmentObject(localization)
            .environment(\.colorScheme, .light)
        let snapshot = "battery-\(language.rawValue)-row-\(isPresent ? "present" : "absent")-\(minutes ?? 0)-\(observesHighPower)"
        let suffix = chargeToFullNow == .hidden ? "" : "-\(chargeToFullNow)"
        return try await capture(view, named: snapshot + suffix)
    }

    private func renderSummaryActionProbe() async throws -> SummaryActionAlignmentProbe {
        let suite = "StatusTrioCoreTests.BatteryActionAlignment.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        let battery = BatteryStatus(
            rawPercentage: 80,
            isPresent: true,
            isCharging: false,
            isLowPowerMode: true,
            isConnectedToPower: true
        )
        let controller = LowPowerModeController(initialIsLowPowerMode: true)
        let view = BatteryStatusView(
            state: PanelPresentationMapper.battery(battery, localization: localization),
            cautionColor: .yellow,
            onOpenBatteryDetails: {},
            lowPowerMode: controller,
            showsLowPowerToggle: true
        )
        .padding(14)
        .frame(width: 330)
        .background(Color(white: 0.96))
        .environmentObject(localization)
        .environment(\.colorScheme, .light)
        .environment(\.displayScale, 2)

        let hosting = NSHostingView(rootView: AnyView(view))
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        // A 1x screen quantizes ink centers to half points, coarser than the
        // quarter-point assertion. Pin the capture density on headless CI too.
        return try XCTUnwrap(SummaryActionAlignmentProbe(hosting, pixelScale: 2))
    }

    /// Lays out the mapped fixture synchronously, then records its fitting size
    /// and an optional snapshot. The injected appearance callback is a no-op.
    @discardableResult
    private func capture<V: View>(_ view: V, named name: String) async throws -> NSSize {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: .aqua)
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()
        if let directory = ProcessInfo.processInfo.environment["STATUS_TRIO_BATTERY_SNAPSHOTS"] {
            let bitmap = try XCTUnwrap(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
        return size
    }

    private func render(language: AppLanguage, available: Bool,
                        collecting: Bool = false, connected: Bool = false,
                        systemAvailable: Bool = true, charging: Bool = false,
                        allPower: Bool = false, dark: Bool = false, energyApps: Bool = false,
                        chargeToFullNow: ChargeToFullNowPresentation = .hidden,
                        inputWatts: Double? = nil, breakdown: Bool = false) async throws -> NSSize {
        let suite = "StatusTrioCoreTests.BatteryDetails.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removeTestSuite(named: suite) }
        let localization = Localization(defaults: defaults, preferredLanguages: ["en"])
        localization.setPreference(.language(language))
        let observedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let fixture = BatteryDetails(
            adapterWatts: connected ? 90 : nil,
            cycleCount: 43,
            power: available ? BatteryPowerSample(volts: allPower ? 12.5 : 12.279,
                amps: allPower ? 3.2968 : (connected ? (charging ? 1.528 : 0) : -1.528), updatedAt: observedAt) : nil,
            powerAvailability: collecting ? .collecting : .unavailable,
            systemPower: connected && systemAvailable ? SystemPowerSample(watts: 25.59, readAt: observedAt) : nil,
            inputPower: connected
                ? SystemPowerSample(watts: inputWatts ?? 67, readAt: observedAt) : nil,
            breakdown: breakdown && connected ? BatteryPowerBreakdown(
                source: .adapter,
                sourceWatts: 67,
                display: .init(watts: 8.07, readAt: observedAt),
                usb: .init(watts: 4.5, readAt: observedAt),
                system: .init(watts: 13.22, readAt: observedAt),
                readAt: observedAt) : nil,
            health: BatteryHealthSnapshot(
                designCapacityMAh: 5_000,
                maximumCapacityMAh: 4_500,
                maximumCapacityPercent: 100,
                healthPercent: 90
            ),
            highPowerMode: HighPowerModeSystemStatus(supported: true, enabled: false))
        let battery = BatteryStatus(rawPercentage: 80, isPresent: true, isCharging: charging,
                                    timeToEmptyMinutes: (!connected && available) ? 121 : nil,
                                    isLowPowerMode: false, isConnectedToPower: connected)
        let panelState = PanelDetailMapper.battery(
            status: battery,
            details: fixture,
            localization: localization,
            powerOptions: BatteryPowerDisplayOptions(showsInput: allPower, showsBreakdown: breakdown),
            energyApps: energyApps ? ApplicationEnergyRanking(apps: [
                EnergyApplication(id: "browser", name: "Browser"),
                EnergyApplication(id: "editor", name: "Code Editor"),
                EnergyApplication(id: "video", name: "Video Player"),
                EnergyApplication(id: "chat", name: "Chat"),
                EnergyApplication(id: "music", name: "Music")], phase: .ready) : nil
        )
        let view = BatteryDetailsView(
            state: panelState,
            onBack: {},
            onCopyValue: { _ in },
            onAppear: {},
            chargeToFullNow: chargeToFullNow
        )
            .padding(14)
            .frame(width: 330)
            .background(Color(white: dark ? 0.12 : 0.96))
            .environmentObject(localization)
            .environment(\.colorScheme, dark ? .dark : .light)
        let state = connected
            ? (systemAvailable ? (charging ? "system-charging" : "system") : "system-unavailable")
            : (available ? "power" : (collecting ? "collecting" : "unavailable"))
        let size = try await capture(view, named: "battery-\(language.rawValue)-page-\(state)-\(allPower ? "flow" : "default")-\(breakdown ? "breakdown" : "single")-\(dark ? "dark" : "light")")
        XCTAssertEqual(size.width, 330, accuracy: 0.5)
        return size
    }
}
