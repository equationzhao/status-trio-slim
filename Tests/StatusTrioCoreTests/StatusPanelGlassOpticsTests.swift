import AppKit
import GlassRuntimeBridge
import SwiftUI
import XCTest
@testable import StatusTrioCore

final class StatusPanelGlassOpticsTests: XCTestCase {
    private func assertWrite(
        _ decision: StatusPanelGlassParameterLedger<String>.Decision,
        equals expected: Double,
        accuracy: Double = 1e-9,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case let .write(actual) = decision else {
            XCTFail("Expected .write(\(expected)), got \(decision)", file: file, line: line)
            return
        }
        XCTAssertEqual(actual, expected, accuracy: accuracy, file: file, line: line)
    }

    func testLedgerDoesNotCompoundAcrossRepeatedPasses() {
        var ledger = StatusPanelGlassParameterLedger<String>(tolerance: 1e-4)

        let first = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -24.0,
            multiplier: 1.15,
            isEnabled: true
        )
        assertWrite(first, equals: -27.6)

        // Second pass reads back our written value: must not multiply again.
        let second = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -27.6,
            multiplier: 1.15,
            isEnabled: true
        )
        XCTAssertEqual(second, .noChange)

        // Within float tolerance should also stay a no-op.
        let third = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -27.60002,
            multiplier: 1.15,
            isEnabled: true
        )
        XCTAssertEqual(third, .noChange)
    }

    func testLedgerRecognizesSystemWritebackOnSameFilterIdentity() {
        var ledger = StatusPanelGlassParameterLedger<String>(tolerance: 1e-4)

        let initial = ledger.reconcile(
            filterID: "filter-1",
            parameter: .blurRadius,
            current: 5.0,
            multiplier: 0.85,
            isEnabled: true
        )
        XCTAssertEqual(initial, .write(4.25))

        // System updates the same filter object's blurRadius to 8.0 (e.g., key/appearance change).
        let afterSystemWrite = ledger.reconcile(
            filterID: "filter-1",
            parameter: .blurRadius,
            current: 8.0,
            multiplier: 0.85,
            isEnabled: true
        )
        XCTAssertEqual(afterSystemWrite, .write(6.8))

        // Confirm baseline updated to 8.0 so disabling restores 8.0, not stale 5.0.
        let restore = ledger.reconcile(
            filterID: "filter-1",
            parameter: .blurRadius,
            current: 6.8,
            multiplier: 0.85,
            isEnabled: false
        )
        XCTAssertEqual(restore, .restore(8.0))
    }

    func testLedgerDisableRestoresOnlyWhenCurrentMatchesLastApplied() {
        var ledger = StatusPanelGlassParameterLedger<String>(tolerance: 1e-4)

        _ = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -20.0,
            multiplier: 1.15,
            isEnabled: true
        )

        // Case 1: current still matches lastApplied (-23.0) -> restore baseline (-20.0).
        let restored = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -23.0,
            multiplier: 1.15,
            isEnabled: false
        )
        XCTAssertEqual(restored, .restore(-20.0))

        // Subsequent disabled pass does nothing.
        let settled = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -20.0,
            multiplier: 1.15,
            isEnabled: false
        )
        XCTAssertEqual(settled, .noChange)

        // Case 2: re-enable, then system writes a new value (-32.0) before we disable.
        _ = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -20.0,
            multiplier: 1.15,
            isEnabled: true
        )
        let skippedRestore = ledger.reconcile(
            filterID: "filter-1",
            parameter: .innerRefractionAmount,
            current: -32.0,
            multiplier: 1.15,
            isEnabled: false
        )
        XCTAssertEqual(skippedRestore, .noChange)
    }

    func testLedgerIgnoresZeroBaselineAndNonFiniteValues() {
        var ledger = StatusPanelGlassParameterLedger<String>()

        XCTAssertEqual(
            ledger.reconcile(
                filterID: "filter-1",
                parameter: .outerRefractionAmount,
                current: 0.0,
                multiplier: 1.15,
                isEnabled: true
            ),
            .noChange
        )
        XCTAssertEqual(
            ledger.reconcile(
                filterID: "filter-1",
                parameter: .blurRadius,
                current: .nan,
                multiplier: 0.85,
                isEnabled: true
            ),
            .noChange
        )
        XCTAssertEqual(
            ledger.reconcile(
                filterID: "filter-1",
                parameter: .blurRadius,
                current: 5.0,
                multiplier: .infinity,
                isEnabled: true
            ),
            .noChange
        )
    }

    func testLedgerPreservesSignAndPrunesRemovedFilters() {
        var ledger = StatusPanelGlassParameterLedger<String>()

        assertWrite(
            ledger.reconcile(
                filterID: "keep",
                parameter: .outerRefractionAmount,
                current: 10.0,
                multiplier: 1.15,
                isEnabled: true
            ),
            equals: 11.5
        )
        assertWrite(
            ledger.reconcile(
                filterID: "drop",
                parameter: .innerRefractionAmount,
                current: -19.0,
                multiplier: 1.15,
                isEnabled: true
            ),
            equals: -21.85
        )

        ledger.prune(keeping: ["keep"])
        XCTAssertEqual(ledger.entries.count, 1)
        XCTAssertNotNil(ledger.entries[.init(filterID: "keep", parameter: .outerRefractionAmount)])
    }

    @MainActor
    func testRuntimeBridgeFiltersInvalidNumericValues() {
        let dict: NSDictionary = [
            "boolKey": NSNumber(value: true),
            "doubleKey": NSNumber(value: 4.5),
            "nanKey": NSNumber(value: Double.nan)
        ]
        var numeric: Double = 0
        XCTAssertFalse(STGlassFilterReadNumber(dict, "boolKey", &numeric))
        XCTAssertFalse(STGlassFilterReadNumber(dict, "nanKey", &numeric))
        XCTAssertTrue(STGlassFilterReadNumber(dict, "doubleKey", &numeric))
        XCTAssertEqual(numeric, 4.5, accuracy: 1e-9)
    }

    @MainActor
    func testOpticalControllerStopsPollingWhenIdle() async {
        guard #available(macOS 26.0, *) else { return }

        let panel = AnchoredStatusPanel()
        panel.disablesDismissOnResignForTesting = true
        panel.disablesKeyWindowForTesting = true
        panel.avoidsOrderFrontRegardlessForTesting = true

        let hosting = StatusPanelHostingController(
            rootView: Text("84% · 18.4 W")
                .padding(16)
                .glassEffect(.regular, in: Capsule())
        )
        panel.installContent(hosting, backgroundStyle: .liquidGlass)
        panel.setFrame(NSRect(x: 200, y: 200, width: 240, height: 80), display: true)
        panel.orderFront(nil)
        panel.glassOpticalControllerForTesting.scheduleUpdate(reason: .show)

        try? await Task.sleep(for: .milliseconds(700))
        let settledPassCount = panel.glassOpticalControllerForTesting.passCount
        XCTAssertGreaterThan(settledPassCount, 0)

        // Remain idle for 600ms: no additional passes should fire.
        try? await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(panel.glassOpticalControllerForTesting.passCount, settledPassCount)

        panel.close()
    }
}
