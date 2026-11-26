import CoreGraphics

struct PowerFlowCardGeometry {
    struct Ribbon {
        let destinationIndex: Int
        let start: CGPoint
        let end: CGPoint
        let startWidth: CGFloat
        let endWidth: CGFloat
    }

    static let cornerRadius: CGFloat = 11
    private static let sourceHeight: CGFloat = 60
    private static let branchHeight: CGFloat = 43
    private static let systemHeight: CGFloat = 48
    private static let rowGap: CGFloat = 8
    private static let minimumRibbonWidth: CGFloat = 2.5
    static let loadingHeight = columnHeight(for: [branchHeight, systemHeight])

    let hasSource: Bool
    let destinationHeights: [CGFloat]
    let height: CGFloat

    init(state: BatteryPowerFlowState) {
        hasSource = state.input != nil
        destinationHeights = state.destinations.map { $0.kind == .system ? Self.systemHeight : Self.branchHeight }
        let columnHeight = Self.columnHeight(for: destinationHeights)
        height = max(hasSource ? Self.sourceHeight : 0, columnHeight)
    }

    private static func columnHeight(for rows: [CGFloat]) -> CGFloat {
        rows.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * rowGap
    }

    func makeFrames(width: CGFloat) -> (source: CGRect?, destinations: [CGRect]) {
        let sourceWidth = destinationHeights.isEmpty ? width : floor(width * 0.35)
        let destinationWidth = hasSource ? floor(width * 0.37) : width
        let source = hasSource ? CGRect(x: 0, y: (height - Self.sourceHeight) / 2,
                                       width: sourceWidth, height: Self.sourceHeight) : nil
        var top = (height - Self.columnHeight(for: destinationHeights)) / 2
        let destinations = destinationHeights.map { rowHeight in
            let frame = CGRect(x: width - destinationWidth, y: top, width: destinationWidth, height: rowHeight)
            top += rowHeight + Self.rowGap
            return frame
        }
        return (source, destinations)
    }

    func makeRibbons(source: CGRect?, destinations: [CGRect], shares: [Double?]) -> [Ribbon] {
        guard let source, let first = destinations.first, first.minX > source.maxX else { return [] }
        let live = shares.indices.filter { (shares[$0] ?? 0) > 0 }
        guard !live.isEmpty else { return [] }

        // Fit the streams along the straight portion of the source card's edge.
        // Give small streams a visible floor and leave a gap between colours.
        let bundleWidth = min(30, source.height - 2 * Self.cornerRadius)
        let gapCount = CGFloat(live.count - 1)
        let gap = min(2, bundleWidth / CGFloat(live.count) * 0.15)
        let available = bundleWidth - gapCount * gap
        let widths = live.map { max(Self.minimumRibbonWidth, available * CGFloat(shares[$0] ?? 0)) }
        let total = widths.reduce(0, +)
        let scale = min(1, available / total)
        var top = source.midY - (total * scale + gapCount * gap) / 2

        return zip(live, widths).map { index, width in
            let destination = destinations[index]
            let startWidth = width * scale
            let endWidth = min(startWidth * 0.92, destination.height - 2 * Self.cornerRadius)
            let ribbon = Ribbon(destinationIndex: index,
                                start: CGPoint(x: source.maxX, y: top + startWidth / 2),
                                end: CGPoint(x: destination.minX, y: destination.midY),
                                startWidth: startWidth, endWidth: endWidth)
            top += startWidth + gap
            return ribbon
        }
    }
}
