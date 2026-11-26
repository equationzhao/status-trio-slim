import SwiftUI

/// Gives every visible hardware metric an equal share of the panel width.
struct HardwareMetricColumnLayout: Layout {
    var spacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 288
        let column = columnWidth(for: width, count: subviews.count)
        let height = subviews.map { $0.sizeThatFits(.init(width: column, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let column = columnWidth(for: bounds.width, count: subviews.count)
        var x = bounds.minX
        for subview in subviews {
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                          proposal: .init(width: column, height: bounds.height))
            x += column + spacing
        }
    }

    private func columnWidth(for width: CGFloat, count: Int) -> CGFloat {
        let columns = CGFloat(max(1, count))
        return max(0, (width - spacing * (columns - 1)) / columns)
    }
}
