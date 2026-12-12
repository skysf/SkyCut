import SwiftUI

// Size the whole padded time and note for the panel, independently of the pin.
// The panel chooses the screen and position. Its host asks for the ideal size
// with no proposed width, so measure again at the actual wrapping width.
struct MarkerTooltipLayout: Layout {
    let available: CGSize

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let natural = content.sizeThatFits(.unspecified)
        func measured(upTo limit: CGFloat) -> CGSize {
            let width = min(ceil(natural.width), limit, available.width)
            let wrapped = content.sizeThatFits(ProposedViewSize(width: width, height: nil))
            return CGSize(width: width, height: ceil(wrapped.height))
        }
        let small = measured(upTo: 220)
        guard small.height > available.height else { return small }
        let large = measured(upTo: 420)
        return CGSize(width: large.width, height: min(large.height, available.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}
