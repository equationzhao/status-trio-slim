import AppKit
import GlassRuntimeBridge
import QuartzCore

/// Owns coalesced, bounded optical parameter adjustments for one status panel's
/// SwiftUI hosting subtree. Never installs a display link or background timer;
/// once the layer tree settles, no work runs until the next lifecycle event.
@MainActor
final class StatusPanelGlassOpticalController {
    enum Trigger: String {
        case show
        case reveal
        case contentInstalled
        case layout
        case backgroundStyleChanged
        case accessibilityChanged
        case appearanceChanged
        case keyStateChanged
        case routeTransition
        case profileChanged
    }

    private static let retryDelays: [Duration] = [
        .milliseconds(50),
        .milliseconds(150),
        .milliseconds(350)
    ]

    private weak var window: NSWindow?
    private weak var hostingView: NSView?
    private var isGlassStyleActive = false
    private var profile: StatusPanelGlassOpticalProfile
    private var ledger = StatusPanelGlassParameterLedger<ObjectIdentifier>()
    private var scheduledTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private(set) var passCount = 0

    init(
        window: NSWindow,
        profile: StatusPanelGlassOpticalProfile = .productionDefault
    ) {
        self.window = window
        self.profile = profile.isValid ? profile : .systemDefault
    }

    deinit {
        scheduledTask?.cancel()
    }

    func attach(hostingView: NSView, isGlassStyleActive: Bool) {
        if self.hostingView !== hostingView {
            ledger.reset()
        }
        self.hostingView = hostingView
        self.isGlassStyleActive = isGlassStyleActive
        scheduleUpdate(reason: .contentInstalled)
    }

    func setGlassStyleActive(_ active: Bool, reason: Trigger) {
        let changed = isGlassStyleActive != active
        isGlassStyleActive = active
        guard changed || active else { return }
        if !active {
            // Synchronously restore any values we still own before cancelling retries.
            cancelPendingWork()
            _ = runPass(allowTuning: false)
            ledger.reset()
            return
        }
        scheduleUpdate(reason: reason)
    }

    func setProfile(_ newProfile: StatusPanelGlassOpticalProfile) {
        let sanitized = newProfile.isValid ? newProfile : .systemDefault
        guard sanitized != profile else { return }
        profile = sanitized
        scheduleUpdate(reason: .profileChanged)
    }

    func scheduleUpdate(reason: Trigger) {
        guard #available(macOS 26.0, *) else { return }
        guard let window, window.isVisible, hostingView != nil else { return }
        guard isGlassStyleActive else { return }

        generation &+= 1
        let currentGeneration = generation
        scheduledTask?.cancel()
        scheduledTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.generation == currentGeneration else { return }
            await self.runCoalescedSequence(generation: currentGeneration, reason: reason)
        }
    }

    func cancelPendingWork() {
        generation &+= 1
        scheduledTask?.cancel()
        scheduledTask = nil
    }

    func handlePanelHidden() {
        cancelPendingWork()
    }

    private func runCoalescedSequence(generation: UInt64, reason: Trigger) async {
        var stableMatches = 0
        for attempt in 0...Self.retryDelays.count {
            guard !Task.isCancelled,
                  self.generation == generation,
                  let window,
                  window.isVisible,
                  isGlassStyleActive
            else { return }

            if attempt > 0 {
                try? await Task.sleep(for: Self.retryDelays[attempt - 1])
                guard !Task.isCancelled,
                      self.generation == generation,
                      let window = self.window,
                      window.isVisible,
                      self.isGlassStyleActive
                else { return }
            }

            let result = runPass(allowTuning: profile.isEnabled)

            if result.matchedFilterCount > 0 && result.writesPerformed == 0 {
                stableMatches += 1
                if stableMatches >= 1 && (attempt > 0 || !profile.isEnabled) {
                    break
                }
                if stableMatches >= 2 {
                    break
                }
            } else {
                stableMatches = 0
            }
        }
        if self.generation == generation {
            scheduledTask = nil
        }
    }

    private struct PassResult {
        let matchedFilterCount: Int
        let writesPerformed: Int
    }

    private func runPass(allowTuning: Bool) -> PassResult {
        passCount += 1
        guard let rootLayer = hostingView?.layer else {
            return PassResult(matchedFilterCount: 0, writesPerformed: 0)
        }

        var activeFilterIDs: Set<ObjectIdentifier> = []
        var matchedFilterCount = 0
        var totalWrites = 0

        walk(layer: rootLayer) { layer in
            guard let filters = layer.filters, !filters.isEmpty else { return }
            var layerMutated = false
            for rawFilter in filters {
                let filter = rawFilter as AnyObject
                guard StatusPanelGlassFilterIdentifier.isPanelGlassFilter(filter) else { continue }
                matchedFilterCount += 1
                let filterID = ObjectIdentifier(filter)
                activeFilterIDs.insert(filterID)
                let filterName = STGlassFilterName(filter)
                let parameters = StatusPanelGlassFilterIdentifier.availableNumericParameters(on: filter)

                for parameter in parameters {
                    var current: Double = 0
                    guard STGlassFilterReadNumber(filter, parameter.rawValue, &current) else { continue }
                    let slot = StatusPanelGlassParameterLedger<ObjectIdentifier>.Slot(
                        filterID: filterID,
                        parameter: parameter
                    )
                    let previousLastApplied = ledger.entries[slot]?.lastApplied
                    let decision = ledger.reconcile(
                        filterID: filterID,
                        parameter: parameter,
                        current: current,
                        multiplier: profile.multiplier(for: parameter),
                        isEnabled: allowTuning
                    )
                    let valueToWrite: Double? = switch decision {
                    case .noChange: nil
                    case let .write(value): value
                    case let .restore(value): value
                    }
                    if let valueToWrite {
                        if STGlassFilterWriteNumber(layer, filter, filterName, parameter.rawValue, valueToWrite) {
                            layerMutated = true
                            totalWrites += 1
                        } else {
                            ledger.recordWriteFailure(
                                filterID: filterID,
                                parameter: parameter,
                                previousLastApplied: previousLastApplied
                            )
                        }
                    }
                }
            }
            if layerMutated {
                _ = STGlassLayerCommitFilters(layer, filters)
            }
        }

        ledger.prune(keeping: activeFilterIDs)
        return PassResult(matchedFilterCount: matchedFilterCount, writesPerformed: totalWrites)
    }

    private func walk(layer: CALayer, visit: (CALayer) -> Void) {
        visit(layer)
        layer.sublayers?.forEach { walk(layer: $0, visit: visit) }
    }
}
