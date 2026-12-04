import Foundation
import GlassRuntimeBridge

enum StatusPanelGlassParameterKey: String, CaseIterable, Hashable, Sendable {
    case innerRefractionAmount = "inputInnerRefractionAmount"
    case outerRefractionAmount = "inputOuterRefractionAmount"
    case blurRadius = "inputBlurRadius"
}

struct StatusPanelGlassOpticalProfile: Equatable, Sendable {
    var isEnabled: Bool
    var innerRefractionMultiplier: Double
    var outerRefractionMultiplier: Double
    var blurRadiusMultiplier: Double

    static let systemDefault = Self(
        isEnabled: false,
        innerRefractionMultiplier: 1.0,
        outerRefractionMultiplier: 1.0,
        blurRadiusMultiplier: 1.0
    )

    static let productionDefault = Self(
        isEnabled: true,
        innerRefractionMultiplier: 1.30,
        outerRefractionMultiplier: 1.80,
        blurRadiusMultiplier: 0.40
    )

    func multiplier(for key: StatusPanelGlassParameterKey) -> Double {
        switch key {
        case .innerRefractionAmount: innerRefractionMultiplier
        case .outerRefractionAmount: outerRefractionMultiplier
        case .blurRadius: blurRadiusMultiplier
        }
    }

    var isValid: Bool {
        innerRefractionMultiplier.isFinite && innerRefractionMultiplier > 0
            && outerRefractionMultiplier.isFinite && outerRefractionMultiplier > 0
            && blurRadiusMultiplier.isFinite && blurRadiusMultiplier > 0
    }
}

/// Tracks per-filter, per-parameter system baselines and our most recent writes
/// so repeated passes never compound multipliers, system writebacks refresh the
/// baseline, and disabling tuning only restores values we still own.
struct StatusPanelGlassParameterLedger<FilterID: Hashable> {
    struct Entry: Equatable {
        var baseline: Double
        var lastApplied: Double?
    }

    struct Slot: Hashable {
        let filterID: FilterID
        let parameter: StatusPanelGlassParameterKey
    }

    enum Decision: Equatable {
        case noChange
        case write(Double)
        case restore(Double)
    }

    let tolerance: Double
    private(set) var entries: [Slot: Entry] = [:]

    init(tolerance: Double = 1e-4) {
        self.tolerance = tolerance
    }

    mutating func reconcile(
        filterID: FilterID,
        parameter: StatusPanelGlassParameterKey,
        current: Double,
        multiplier: Double,
        isEnabled: Bool
    ) -> Decision {
        guard current.isFinite, multiplier.isFinite, multiplier > 0 else {
            return .noChange
        }

        let slot = Slot(filterID: filterID, parameter: parameter)
        var entry: Entry
        if let existing = entries[slot] {
            entry = existing
            if let applied = entry.lastApplied {
                if abs(current - applied) > tolerance {
                    // The system wrote a new value to the same filter object.
                    entry.baseline = current
                    entry.lastApplied = nil
                }
            } else {
                entry.baseline = current
            }
        } else {
            entry = Entry(baseline: current, lastApplied: nil)
        }

        let wantsAdjustment = isEnabled && abs(multiplier - 1.0) > tolerance
        if !wantsAdjustment {
            defer { entries[slot] = entry }
            guard let applied = entry.lastApplied, abs(current - applied) <= tolerance else {
                return .noChange
            }
            let baseline = entry.baseline
            entry.lastApplied = nil
            guard abs(baseline - current) > tolerance else {
                return .noChange
            }
            return .restore(baseline)
        }

        // Never fabricate an offset from a zero system baseline.
        guard abs(entry.baseline) > tolerance else {
            entry.lastApplied = nil
            entries[slot] = entry
            return .noChange
        }

        let target = entry.baseline * multiplier
        guard target.isFinite else {
            entries[slot] = entry
            return .noChange
        }

        entry.lastApplied = target
        entries[slot] = entry
        guard abs(current - target) > tolerance else {
            return .noChange
        }
        return .write(target)
    }

    mutating func recordWriteFailure(
        filterID: FilterID,
        parameter: StatusPanelGlassParameterKey,
        previousLastApplied: Double?
    ) {
        let slot = Slot(filterID: filterID, parameter: parameter)
        entries[slot]?.lastApplied = previousLastApplied
    }

    mutating func prune(keeping activeFilterIDs: Set<FilterID>) {
        entries = entries.filter { activeFilterIDs.contains($0.key.filterID) }
    }

    mutating func reset() {
        entries.removeAll()
    }
}

enum StatusPanelGlassFilterIdentifier {
    static func isPanelGlassFilter(_ filter: AnyObject) -> Bool {
        guard let keys = STGlassFilterInputKeys(filter), !keys.isEmpty else {
            return false
        }
        let keySet = Set(keys)
        let hasBlur = keySet.contains(StatusPanelGlassParameterKey.blurRadius.rawValue)
        let hasRefraction = keySet.contains(StatusPanelGlassParameterKey.innerRefractionAmount.rawValue)
            || keySet.contains(StatusPanelGlassParameterKey.outerRefractionAmount.rawValue)
        let hasGlassSignature = keySet.contains("inputBlurOpacity0")
            || keySet.contains("inputFaceOpacity")
            || (STGlassFilterType(filter)?.localizedCaseInsensitiveContains("glass") ?? false)
            || (STGlassFilterName(filter)?.localizedCaseInsensitiveContains("glass") ?? false)
        return hasBlur && (hasRefraction || hasGlassSignature)
    }

    static func availableNumericParameters(on filter: AnyObject) -> [StatusPanelGlassParameterKey] {
        guard let keys = STGlassFilterInputKeys(filter) else { return [] }
        let keySet = Set(keys)
        return StatusPanelGlassParameterKey.allCases.filter { keySet.contains($0.rawValue) }
    }
}
