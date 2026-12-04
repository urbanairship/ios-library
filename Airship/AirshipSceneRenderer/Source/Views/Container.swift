/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
@_spi(AirshipInternal) import AirshipBasement

/// Container view.

struct Container: View {
    /// Container model.
    private let info: ThomasViewInfo.Container

    /// View constraints.
    private let constraints: ViewConstraints

    init(info: ThomasViewInfo.Container, constraints: ViewConstraints) {
        self.info = info
        self.constraints = constraints
    }

    var body: some View {
        NewContainer(info: self.info, constraints: self.constraints)
    }
}

fileprivate struct NewContainer: View {
    @EnvironmentObject private var thomasEnvironment: ThomasEnvironment
    @Environment(\.layoutDirection) private var layoutDirection

    /// Container model.
    private let info: ThomasViewInfo.Container

    /// View constraints.
    private let constraints: ViewConstraints

    @State private var measuredSize: CGSize? = nil

#if os(tvOS)
    @FocusState private var focusedItem: Int?
    @State private var itemFrames: [Int: CGRect] = [:]
    @Environment(\.airshipContainerFocusEscape) private var focusEscape
#endif

    /// Whether this container has no length of its own on an axis and no item that could give it one.
    ///
    /// Per axis, unlike a stack: a container overlays its items rather than summing them, so width and
    /// height are settled independently and one can lack a basis while the other doesn't. Settled in
    /// `init` because both are read once per child and answering them walks the whole subtree, while
    /// neither input changes for the life of the view.
    private let verticalLacksBasis: Bool
    private let horizontalLacksBasis: Bool

    init(info: ThomasViewInfo.Container, constraints: ViewConstraints) {
        self.info = info
        self.constraints = constraints
        // A ratio derives one axis from the other, so a box with one has a length whatever its
        // items declare, and the items are a share of something real.
        let hasRatio = constraints.aspectRatio != nil
        self.verticalLacksBasis = constraints.height == nil && !hasRatio
            && Self.lacksBasis(info: info, on: .vertical)
        self.horizontalLacksBasis = constraints.width == nil && !hasRatio
            && Self.lacksBasis(info: info, on: .horizontal)
    }

    private static func lacksBasis(info: ThomasViewInfo.Container, on axis: Axis) -> Bool {
        let items = info.properties.items
        return !items.isEmpty && items.allSatisfy { item in
            let constraint = item.size.constraint(on: axis)
            // Exactly 100% counts as a basis: a container is its largest item on either axis, and
            // 100% of the largest is the largest, so the measurement fed back settles on the first
            // pass instead of walking. Fractions below the whole still walk to zero.
            if case .percent(let percent) = constraint, percent == 100 {
                return false
            }
            return !constraint.establishesLength(view: item.view, on: axis)
        }
    }

    var body: some View {
        ContainerLayout(
            constraints: self.constraints,
            layoutDirection: layoutDirection
        ) {
            ForEach(0..<info.properties.items.count, id: \.self) { idx in
                childItem(idx, item: info.properties.items[idx])
            }
        }
        .accessibilityElement(children: .contain)
        .airshipGeometryGroupCompat()
        .constraints(constraints)
        .airshipMeasureView($measuredSize)
#if os(tvOS)
        .coordinateSpace(name: Self.focusSpace)
        .onPreferenceChange(ItemFramesKey.self) { itemFrames = $0 }
        // Frames are in this container's own space, so an enclosing container must not see them.
        .transformPreference(ItemFramesKey.self) { $0 = [:] }
#endif
        .clipped()
        .thomasBackgrounds(info.properties.backgrounds)
        .thomasCommon(self.info)
    }

    /// Returns our measured length on `axis`, clamped to the `maxWidth`/`maxHeight` we are given there.
    ///
    /// Unclamped, a ceiling that shrinks after the first pass never reaches us: the old measurement
    /// becomes a `100%` item's floor and the item holds us at it. Not clamped on a scrolling axis,
    /// where the maximum is the viewport and content is meant to measure past it.
    ///
    /// - Parameter axis: The axis to read.
    /// - Returns: The measured length, clamped, or nil before we have been measured.
    private func measuredLength(on axis: Axis) -> CGFloat? {
        let axisSet: Axis.Set = axis == .vertical ? .vertical : .horizontal
        let measured = axis == .vertical ? measuredSize?.height : measuredSize?.width
        let ceiling = axis == .vertical ? constraints.maxHeight : constraints.maxWidth
        guard let measured, let ceiling, !constraints.scrollingAxes.contains(axisSet) else { return measured }
        return min(measured, ceiling)
    }

    @ViewBuilder
    @MainActor
    private func childItem(_ index: Int, item: ThomasViewInfo.Container.Item) -> some View {
        let safeAreaModes = item.resolvedSafeArea

        // A share of our own measurement is a floor for the item, not a length.
        //
        // We are as tall as our tallest item, so an item asking for the whole of us is asking for
        // the whole of itself. Handed that as a length it is capped at what it was already measured
        // to be, and then we measure the cap coming back — an answer any height satisfies, so the
        // container held whatever it started at and nothing below could grow it. A scroll whose
        // content had reached 812 sat in a container settled at 389, which was only ever its own
        // answer going round.
        //
        // As a floor it still fills us, since that is what a share of the whole means, but it is
        // free to be taller — and what it turns out to be is what we measure, and what we are. The
        // space we were given still caps it, so it cannot outrun a ceiling further up.
        //
        // Only for a length that came from measuring ourselves. One handed down by our own parent
        // is a real length, and a share of it is exactly that share.
        //
        // Excludes an uncapped axis — a scroll's own scrolling direction — which has no real ceiling
        // to converge to: a floor that only ever grows just keeps raising what we measure ourselves
        // at next, with nothing to stop it.
        let measuredShareAxes: Axis.Set = {
            var axes: Axis.Set = []
            if constraints.width == nil, !constraints.uncappedAxes.contains(.horizontal) {
                axes.insert(.horizontal)
            }
            if constraints.height == nil, !constraints.uncappedAxes.contains(.vertical) {
                axes.insert(.vertical)
            }
            return axes
        }()

        let childConstraints = self.constraints
            // Nothing rather than the measurement on an axis with no basis. Feeding the measurement
            // back would let the items settle on their own content while still calling it a share of
            // the container, which is circular. Leaving the length nil says the same thing honestly:
            // percent resolves to auto, the items size to their content, and there is nothing to
            // re-resolve on the next pass.
            .fillingMeasured(
                width: horizontalLacksBasis ? nil : measuredLength(on: .horizontal),
                height: verticalLacksBasis ? nil : measuredLength(on: .vertical)
            )
            // Our stroke was taken out of our own length before we got it, so this is the content
            // box already; the child's stroke comes out of the child's length the same way.
            .childConstraints(
                item.size,
                margin: item.margin,
                borderStrokeWidth: item.view.borderStrokeWidth,
                safeAreaModes: safeAreaModes
            )
            .flooringMeasuredShare(of: item.size, on: measuredShareAxes)

        thomasEnvironment.viewFactory.createView(
            item.view,
            constraints: childConstraints
        )
        // Margins are inside a percentage's share. With no basis the share is never taken, so the item
        // falls back to its content and its margins belong around that content as usual.
        .margin(item.margin)
        .padding(safeAreaModes.consumed(self.constraints.safeAreaInsets))
        .frame(
            alignment: item.position.alignment
        )
        .layoutValue(key: ContainerLayout.ContainerItemPositionKey.self, value: item.position)
#if os(tvOS)
        .airshipApplyIf(info.properties.items.count > 1 && item.view.containsFocusableControl) {
            $0.background(
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: ItemFramesKey.self,
                        value: [index: proxy.frame(in: .named(Self.focusSpace))]
                    )
                }
            )
            .focused($focusedItem, equals: index)
            .onMoveCommand { move in
                if let direction = ContainerFocusDirection(move) {
                    routeFocus(from: index, direction: direction)
                }
            }
            .environment(\.airshipContainerFocusEscape) { routeFocus(from: index, direction: $0) }
        }
#endif
    }

#if os(tvOS)
    private static let focusSpace = "airship.container.focus"

    /// Moves focus to the nearest overlapping item that lies in `direction`.
    ///
    /// tvOS only finds controls beyond the focused control's edge, so a control drawn inside another's
    /// frame is otherwise unreachable. Only items with a focusable control take part. When none
    /// qualifies the press goes to the enclosing container, and the system's own focus move still runs.
    private func routeFocus(from index: Int, direction routed: ContainerFocusDirection) {
        if let target = ContainerFocusRouting.target(from: index, direction: routed, frames: itemFrames) {
            focusedItem = target
        } else {
            // Only the innermost move handler receives the press, so the enclosing container has to be handed it.
            focusEscape?(routed)
        }
    }
#endif
}

extension ThomasViewInfo {
    /// Whether this view, or anything it hosts, is a control the remote can focus.
    var containsFocusableControl: Bool {
        switch self {
        case .labelButton, .imageButton, .stackImageButton, .buttonLayout,
             .checkbox, .radioInput, .textInput, .score, .toggle,
             .basicToggleLayout, .checkboxToggleLayout, .radioInputToggleLayout, .scoreToggleLayout:
            true
        default:
            immediateChildren?.contains { $0.containsFocusableControl } ?? false
        }
    }
}

enum ContainerFocusDirection: Sendable {
    case up, down, left, right

#if os(tvOS)
    init?(_ move: MoveCommandDirection) {
        switch move {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        @unknown default: return nil
        }
    }
#endif
}

enum ContainerFocusRouting {
    /// Picks the item focus should move to from an item whose frame is overlapped by other items.
    ///
    /// - Parameters:
    ///   - index: The focused item.
    ///   - direction: The direction of the move.
    ///   - frames: Each item's frame in a shared coordinate space, keyed by item index.
    /// - Returns: The nearest other item whose frame intersects the focused item's and whose centre lies
    ///   in `direction` from it, the later (drawn on top) of two equally near ones; nil when there is none.
    static func target(
        from index: Int,
        direction: ContainerFocusDirection,
        frames: [Int: CGRect]
    ) -> Int? {
        guard let origin = frames[index] else { return nil }

        func distance(_ frame: CGRect) -> CGFloat {
            hypot(frame.midX - origin.midX, frame.midY - origin.midY)
        }

        return frames
            .filter { $0.key != index && $0.value.intersects(origin) }
            .filter { _, frame in
                switch direction {
                case .up: frame.midY < origin.midY
                case .down: frame.midY > origin.midY
                case .left: frame.midX < origin.midX
                case .right: frame.midX > origin.midX
                }
            }
            .min { lhs, rhs in
                let (l, r) = (distance(lhs.value), distance(rhs.value))
                return l == r ? lhs.key > rhs.key : l < r
            }?
            .key
    }
}

#if os(tvOS)
/// Hands a directional move this container couldn't route to the container it sits in.
private struct ContainerFocusEscapeKey: EnvironmentKey {
    static let defaultValue: (@MainActor (ContainerFocusDirection) -> Void)? = nil
}

private extension EnvironmentValues {
    var airshipContainerFocusEscape: (@MainActor (ContainerFocusDirection) -> Void)? {
        get { self[ContainerFocusEscapeKey.self] }
        set { self[ContainerFocusEscapeKey.self] = newValue }
    }
}

fileprivate struct ItemFramesKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}
#endif

fileprivate struct ContainerLayout: Layout {
    struct ContainerItemPositionKey: LayoutValueKey {
        static let defaultValue: ThomasPosition = ThomasPosition(horizontal: .center, vertical: .center)
    }

    let constraints: ViewConstraints
    let layoutDirection: LayoutDirection

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        // The proposal is a ceiling to grow from, not a size to adopt, and it arrives infinite
        // often enough to matter — a scroll proposes ∞ on its axis, and `maxHeight: .infinity`
        // above us propagates one down. Taking it raw returns an infinite size, which the
        // measuring GeometryReader in the background then has to place content inside of.
        var maxWidth: CGFloat = (constraints.width == nil) ? 0 : (proposal.width?.safeValue ?? 0)
        var maxHeight: CGFloat = (constraints.height == nil) ? 0 : (proposal.height?.safeValue ?? 0)

        for subview in subviews {
            let size = subview.dimensions(in: proposal)
            maxWidth = max(maxWidth, size.width.safeValue ?? 0)
            maxHeight = max(maxHeight, size.height.safeValue ?? 0)
        }

        // No larger than the space we were given, so an item taller than that overflows from where
        // its own position puts it inside us. Reporting the item's full extent instead hands the
        // overflow to the frame above, which centres it whatever the item asked for.
        //
        // Only a real ceiling. One derived from measuring an ancestor is that ancestor's last answer,
        // and capping at it lets a container shrink each pass and never grow back -- down to whatever
        // item can't be squeezed.
        if let ceiling = constraints.maxWidth, caps(.horizontal) {
            maxWidth = min(maxWidth, ceiling)
        }
        if let ceiling = constraints.maxHeight, caps(.vertical) {
            maxHeight = min(maxHeight, ceiling)
        }

        // A floor from flooringMeasuredShare, not just the children's own extent — otherwise this
        // reports (and gets placed at) their small natural size, and the outer frame that does read
        // the floor centers that whole island inside the larger space instead of us filling it, which
        // moves every child's own position along with it.
        maxWidth = max(maxWidth, constraints.minWidth ?? 0)
        maxHeight = max(maxHeight, constraints.minHeight ?? 0)

        return CGSize(width: maxWidth, height: maxHeight)
    }

    /// Whether `constraints`' maximum on an axis is space this container was actually given: not a
    /// scroll's open axis, and not a length worked out from measuring an ancestor.
    private func caps(_ axis: Axis.Set) -> Bool {
        !constraints.uncappedAxes.contains(axis) && !constraints.measuredAxes.contains(axis)
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        for subview in subviews {
            let position = subview[ContainerItemPositionKey.self]

            // Re-measure with the actual bounds so placement uses the size the child
            // will actually occupy, not a stale cached size from an earlier sizeThatFits
            // pass (e.g. an ideal-size pass that proposed full-width).
            let placementProposal = ProposedViewSize(
                width: bounds.width,
                height: bounds.height
            )
            let dims = subview.dimensions(in: placementProposal)
            let childSize = CGSize(
                width: dims.width.safeValue ?? 0,
                height: dims.height.safeValue ?? 0
            )

            // SwiftUI mirrors a layout's placements in RTL, so start is always minX here.
            let x: CGFloat = switch position.horizontal {
            case .start:
                bounds.minX
            case .end:
                bounds.maxX - childSize.width
            case .center:
                bounds.midX - (childSize.width / 2)
            }

            let y: CGFloat = switch position.vertical {
            case .top:
                bounds.minY
            case .bottom:
                bounds.maxY - childSize.height
            case .center:
                bounds.midY - (childSize.height / 2)
            }

            subview.place(
                at: CGPoint(
                    x: x.safeValue ?? bounds.minX,
                    y: y.safeValue ?? bounds.minY
                ),
                proposal: placementProposal
            )
        }
    }
}

extension ViewConstraints {
    /// Moves a percentage's length to the floor, on an axis where the share came from a measurement.
    ///
    /// The length is taken as it stands rather than worked out again from the percentage. It has
    /// already had this item's margins, any safe-area insets it consumes and its own border stroke
    /// taken out of it, and a floor recomputed from the raw share carries none of that: the item
    /// stands at the whole share and wears its margins outside it, so its footprint comes to more
    /// than the measurement the share was taken from, and the next pass takes a share of that.
    ///
    /// A ratio is left alone. It has already derived one axis from the other by this point, and the
    /// two are a pair — releasing the one the share settled leaves a hard length on one axis, a free
    /// one on the other, and `.aspectRatio(.fit)` over the top of both.
    func flooringMeasuredShare(of size: ThomasSize, on axes: Axis.Set) -> ViewConstraints {
        guard size.aspectRatio == nil else { return self }

        var copy = self

        // Only the whole share is floored, matching `lacksBasis`'s own special case: 100% of the
        // largest is the largest, so the floor this raises and the ceiling already sitting in
        // `maxWidth`/`maxHeight` name the same number on this pass and the next. A fractional share
        // is only ever a share of *this* pass's measurement — nothing says it stays that fraction
        // once the container measures again — so fixing it, not flooring it, is what keeps a 50%
        // item at 50% instead of freeing it to grow into whatever its content wants.
        if axes.contains(.horizontal), case .percent(100) = size.width, let share = copy.width {
            copy.width = nil
            copy.minWidth = max(copy.minWidth ?? 0, share)
            copy.pinnedAxes.insert(.horizontal)
        }

        if axes.contains(.vertical), case .percent(100) = size.height, let share = copy.height {
            copy.height = nil
            copy.minHeight = max(copy.minHeight ?? 0, share)
            copy.pinnedAxes.insert(.vertical)
        }

        return copy
    }
}
