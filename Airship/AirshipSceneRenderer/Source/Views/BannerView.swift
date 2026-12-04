/* Copyright Airship and Contributors */

import SwiftUI
@_spi(AirshipInternal) import AirshipBasement

#if canImport(UIKit)
import UIKit
#endif

struct BannerView: View {
    @Environment(\.layoutState) private var layoutState
    @Environment(\.windowSize) private var windowSize
    @Environment(\.orientation) private var orientation
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let animationInOutDuration: Double = 0.3

    /// A drag released without a fling toward the dismiss edge dismisses when it
    /// covers at least this fraction of the banner's extent along the swipe axis.
    private static let idleDismissDragFraction: CGFloat = 0.4

    /// A drag released with a fling toward the dismiss edge dismisses when it
    /// covers more than this fraction of the banner's extent along the swipe axis.
    private static let flingDismissDragFraction: CGFloat = 0.1

    /// Absolute drag distance along the swipe axis that dismisses when the
    /// banner's extent is unknown (e.g. right after rotation clears the cached
    /// content size).
    private static let fallbackDismissDistance: CGFloat = 100
    
    let presentation: ThomasPresentationInfo.Banner
    private let layout: AirshipLayout

    @ObservedObject
    private var thomasEnvironment: ThomasEnvironment

    @ObservedObject
    private var bannerConstraints: ThomasBannerConstraints

    @StateObject
    private var timer: AirshipObservableTimer

    /// The dismiss action callback
    private let onDismiss: () -> Void

    @State private var isShowing: Bool = false
    @State private var swipeOffset: CGFloat = 0
    @State private var isButtonTapsDisabled: Bool = false
    @State private var contentSize: CGSize? = nil

    init(
        presentation: ThomasPresentationInfo.Banner,
        layout: AirshipLayout,
        thomasEnvironment: ThomasEnvironment,
        bannerConstraints: ThomasBannerConstraints,
        onDismiss: @escaping () -> Void
    ) {
        self.presentation = presentation
        self.layout = layout
        self.thomasEnvironment = thomasEnvironment
        self.bannerConstraints = bannerConstraints
        // A nil duration never starts a timer, so the banner never auto-dismisses
        self._timer = StateObject(
            wrappedValue: AirshipObservableTimer(duration: presentation.durationSeconds)
        )
        self.onDismiss = onDismiss
    }

    var body: some View {
        ZStack {
            GeometryReader { _ in
                RootView(
                    thomasEnvironment: thomasEnvironment,
                    layout: layout,
                    initialWindowSize: bannerConstraints.windowSize
                ) { environment in
                    let placement = ThomasPresentationInfo.placement(
                        selectors: presentation.placementSelectors,
                        defaultPlacement: presentation.defaultPlacement,
                        in: environment
                    )

                    let banner = createBanner(placement: placement)
                    Group {
                        if isShowing {
                            banner
                        } else {
                            banner.opacity(0)
                        }
                    }
                    .airshipApplyBannerTransition(
                        position: placement.position,
                        transition: placement.transition,
                        reduceMotion: reduceMotion
                    )
                    // The window, not this view: the view controller shrinks this view to the banner.
                    .reportsHostFrame(.init(
                        width: bannerConstraints.windowSize.width,
                        height: bannerConstraints.windowSize.height
                    ))
                    .airshipOnChangeOf(thomasEnvironment.isDismissed) { _ in
                        setShowing(state: false, transition: placement.transition) {
                            self.swipeOffset = 0
                            onDismiss()
                        }
                        timer.onDisappear()
                    }
                    .onAppear {
                        timer.onAppear()
                        if contentSize != nil {
                            setShowing(state: true, transition: placement.transition)
                        }
                    }
                    .airshipOnChangeOf(contentSize) { size in
                        if size != nil && !isShowing {
                            setShowing(state: true, transition: placement.transition)
                        }
                    }
                }
                
                .airshipOnChangeOf(swipeOffset) { value in
                    self.isButtonTapsDisabled = value != 0
                    self.timer.isPaused = value != 0
                }
                .onReceive(timer.$isExpired) { expired in
                    if expired {
                        self.thomasEnvironment.dismiss()
                    }
                }
            }
            .ignoresSafeArea(ignoreKeyboardSafeArea ? [.keyboard] : [])
        }
    }

    private var ignoreKeyboardSafeArea: Bool {
        presentation.ios?.keyboardAvoidance == .overTheTop
    }

    /// The window's safe area insets, with leading and trailing in the current layout direction.
    private var windowInsets: EdgeInsets {
        let insets = bannerConstraints.windowSafeAreaInsets
        let isRightToLeft = layoutDirection == .rightToLeft
        return EdgeInsets(
            top: insets.top,
            leading: isRightToLeft ? insets.trailing : insets.leading,
            bottom: insets.bottom,
            trailing: isRightToLeft ? insets.leading : insets.trailing
        )
    }

    /// Returns the window's insets less the part of the bottom inset covered by a keyboard the banner sits on.
    ///
    /// - Parameters:
    ///   - safeArea: The placement's region and edge modes.
    ///   - position: The placement's position.
    /// - Returns: The insets the banner's content can still be under.
    private func insetsAboveKeyboard(_ safeArea: ThomasPlacementSafeArea, position: ThomasEdgePosition) -> EdgeInsets {
        var insets = windowInsets
        // A filled height is anchored at the top, so only a bottom-anchored banner rides the keyboard.
        if position.vertical == .bottom, !safeArea.fillsHeight {
            insets.bottom = max(0, insets.bottom - bannerConstraints.keyboardOverlap)
        }
        return insets
    }

    /// Returns the size the banner's percentages resolve against: its region, less how far each respected inset on a filled axis extends past that edge's margin.
    ///
    /// The margin counts toward a respected inset: a side with a 50pt inset and a 10pt margin loses 40 here and
    /// 10 to the margin, so that edge sits 50pt in.
    ///
    /// - Parameters:
    ///   - safeArea: The placement's region, edge modes and margins.
    ///   - position: The placement's position.
    /// - Returns: The region's size.
    private func regionSize(_ safeArea: ThomasPlacementSafeArea, position: ThomasEdgePosition) -> CGSize {
        guard safeArea.region == .window else { return bannerConstraints.safeAreaSize }
        let window = bannerConstraints.windowSize
        let kept = safeArea.keptClear(
            windowInsets,
            horizontal: .init(position.horizontal),
            vertical: .init(position.vertical)
        )
        let margin = safeArea.margin
        func pastMargin(_ inset: CGFloat, _ margin: CGFloat) -> CGFloat { max(0, inset - margin) }
        return CGSize(
            width: window.width - (safeArea.fillsWidth ? pastMargin(kept.leading, margin.leading) + pastMargin(kept.trailing, margin.trailing) : 0),
            height: window.height - (safeArea.fillsHeight ? pastMargin(kept.top, margin.top) + pastMargin(kept.bottom, margin.bottom) : 0)
        )
    }

    /// Returns the banner's distance from each window edge under `auto` in the window region, once its size is known.
    ///
    /// - Parameters:
    ///   - safeArea: The placement's region, edge modes and anchors.
    ///   - contentConstraints: The banner's content constraints, border excluded.
    ///   - strokeWidth: The placement's border stroke width.
    /// - Returns: The distance on each edge, or nil when it isn't needed or the size isn't known yet.
    private func frameDistance(
        _ safeArea: ThomasPlacementSafeArea,
        contentConstraints: ViewConstraints,
        strokeWidth: Double
    ) -> EdgeInsets? {
        guard safeArea.isAuto, safeArea.region == .window else { return nil }
        let stroke = CGFloat(strokeWidth * 2)
        // `contentSize` is measured outside the border, so it is already the footprint.
        guard let width = contentConstraints.width.map({ $0 + stroke }) ?? contentSize?.width,
              let height = contentConstraints.height.map({ $0 + stroke }) ?? contentSize?.height
        else {
            return nil
        }
        return safeArea.frameDistance(
            frame: CGSize(width: width, height: height),
            window: bannerConstraints.windowSize
        )
    }

    private func createBanner(placement: ThomasPresentationInfo.Banner.Placement) -> some View {
        let alignment = placement.position.asPosition.alignment

        let safeArea = placement.safeArea
        let constraints = ViewConstraints(
            size: regionSize(safeArea, position: placement.position),
            safeAreaInsets: EdgeInsets()
        )

        // The placement's border is drawn inside the size the author declared, as it is on Android
        // and on a modal here, so the content is sized to that size less the stroke on both edges
        // and the border modifier's padding brings the footprint back to what was asked for.
        let strokeWidth = placement.border?.strokeWidth ?? 0

        // Unlike a modal, the measurement below is taken *outside* the border modifier, so it is
        // the footprint rather than the content box. The bounds it gets compared against are the
        // content box, so bring it into those terms before handing it over. The trip back out is
        // `addingBorder` at the measurement callback below; the two are defined together.
        let measuredContent = self.contentSize.map { measured in
            ViewConstraints.deductingBorder(from: measured, strokeWidth: strokeWidth)
        }

        var contentConstraints = constraints.contentConstraints(
            placement.size,
            contentSize: measuredContent,
            margin: placement.margin,
            borderStrokeWidth: strokeWidth
        )
        contentConstraints.safeAreaInsets = safeArea.handedDown(
            insetsAboveKeyboard(safeArea, position: placement.position),
            frameDistance: frameDistance(safeArea, contentConstraints: contentConstraints, strokeWidth: strokeWidth)
        )

        /**
         * Banners rely on the viewController to reduce the parent view to avoid blocking the underlying view from recieving taps outside of the
         * banner. When we adjust the view controller size, it also adjusts the GeometryReader metrics making them inaccurate, so sizes and insets
         * come from the window's figures in the shared bannerConstraints. Placement margins are also handled by the
         * viewController to avoid margins being touchable dead areas.
         */
        return VStack {
            thomasEnvironment.viewFactory.createView(
                layout.view,
                constraints: contentConstraints.deductingBorder(of: layout.view)
            )
            .thomasBackground(
                color: placement.backgroundColor,
                border: placement.border,
                shadow: placement.shadow
            )
            .offset(
                x: placement.position.vertical == .center ? swipeOffset : 0,
                y: placement.position.vertical == .center ? 0 : swipeOffset
            )
#if !os(tvOS)
            .airshipApplyIf(placement.isSwipeToDismissEnabled) { view in
                view.simultaneousGesture(swipeGesture(placement: placement))
            }
#endif
            .background(
                GeometryReader(content: { contentMetrics -> Color in
                    let size = contentMetrics.size
                    DispatchQueue.main.async {
                        // A zero is not an answer about how big the content is. A banner sized to
                        // its content applies its maximum by comparing this measurement against it,
                        // and a zero fails that comparison, releasing a bound that was correctly
                        // held - which is what sent a capped modal round the same loop forever
                        // until it was guarded there. Nothing here can legitimately be zero: a
                        // banner with nothing to measure has no bound to release. So the last real
                        // measurement stands.
                        guard size.width > 0, size.height > 0 else { return }

                        // The host window is sized to the banner as rendered, so it wants the
                        // footprint: `size` already is one, and the constraints are put back into
                        // the same terms. Left as the content box, the window would come up short
                        // by the stroke on each edge and clip the border it sits behind.
                        self.bannerConstraints.updateContentSize(
                            size,
                            constraints: contentConstraints.addingBorder(strokeWidth),
                            placement: placement
                        )
                        if self.contentSize != size {
                            // Update cached size if constraints match
                            self.contentSize = size
                        }
                    }
                    return Color.airshipTappableClear
                })
            )
           
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .edgesIgnoringSafeArea(.all)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) {
            onDismiss()
        }
    }

    private func setShowing(state: Bool, transition: ThomasPresentationInfo.Banner.Transition? , completion: (() -> Void)? = nil) {
        guard thomasEnvironment.extensions.animationsEnabled else {
            self.isShowing = state
            completion?()
            return
        }
        let duration = if state {
            transition?.enter.durationMilliseconds.map { Double($0) / 1000 } ?? BannerView.animationInOutDuration
        } else {
            transition?.exit.durationMilliseconds.map { Double($0) / 1000 } ?? BannerView.animationInOutDuration
        }
        let animation: Animation = state ? .easeIn(duration: duration) : .easeOut(duration: duration)
        withAnimation(animation) {
            self.isShowing = state
        }

        DispatchQueue.main.asyncAfter(
            deadline: .now() + duration
        ) {
            completion?()
        }
    }

#if !os(tvOS)
    private func swipeGesture(placement: ThomasPresentationInfo.Banner.Placement) -> some Gesture {
        let position = placement.position
        let isVerticalSwipe = position.vertical != .center

        return DragGesture(minimumDistance: 10)
            .onChanged { gesture in
                withAnimation(.interpolatingSpring(stiffness: 300, damping: 20)) {
                    let offset = isVerticalSwipe ? gesture.translation.height : gesture.translation.width
                    if Self.isTowardDismissEdge(offset, position: position, layoutDirection: layoutDirection) {
                        self.swipeOffset = offset
                    }
                }
            }
            .onEnded { gesture in
                withAnimation(.interpolatingSpring(stiffness: 300, damping: 20)) {
                    let offset = isVerticalSwipe ? gesture.translation.height : gesture.translation.width
                    let predictedOffset = isVerticalSwipe
                        ? gesture.predictedEndTranslation.height
                        : gesture.predictedEndTranslation.width
                    swipeOffset = offset

                    let shouldDismiss = Self.shouldDismissOnSwipe(
                        offset: offset,
                        predictedEndOffset: predictedOffset,
                        extent: isVerticalSwipe ? self.contentSize?.height : self.contentSize?.width,
                        position: position,
                        layoutDirection: layoutDirection
                    )

                    if shouldDismiss {
                        thomasEnvironment.dismiss()
                    } else {
                        // Return to origin
                        swipeOffset = 0
                    }
                }
            }
    }

    /// Whether releasing a drag along the swipe axis should dismiss the banner.
    /// `extent` is the banner's size along the swipe axis, or nil when unknown.
    static func shouldDismissOnSwipe(
        offset: CGFloat,
        predictedEndOffset: CGFloat,
        extent: CGFloat?,
        position: ThomasEdgePosition,
        layoutDirection: LayoutDirection
    ) -> Bool {
        guard isTowardDismissEdge(offset, position: position, layoutDirection: layoutDirection) else {
            return false
        }

        // Fling: the predicted end position continues past the release
        // point toward the dismiss edge. Flings back toward the resting
        // position never dismiss.
        let isFlingTowardDismissEdge = isTowardDismissEdge(
            predictedEndOffset - offset,
            position: position,
            layoutDirection: layoutDirection
        )

        guard let extent, extent > 0 else {
            // Extent unknown (e.g. right after rotation clears the cached
            // content size): fall back to an absolute drag distance or a
            // fling toward the dismiss edge.
            return abs(offset) > Self.fallbackDismissDistance || isFlingTowardDismissEdge
        }

        let dragFraction = abs(offset) / extent
        return dragFraction >= Self.idleDismissDragFraction ||
            (isFlingTowardDismissEdge && dragFraction > Self.flingDismissDragFraction)
    }

    /// Whether a drag offset along the swipe axis moves the banner toward its dismiss edge.
    /// Banners anchored to a vertical edge dismiss toward that edge; vertically-centered
    /// banners dismiss toward their horizontal edge.
    static func isTowardDismissEdge(
        _ offset: CGFloat,
        position: ThomasEdgePosition,
        layoutDirection: LayoutDirection
    ) -> Bool {
        guard offset != 0 else { return false }
        switch position.vertical {
        case .top:
            return offset < 0
        case .bottom:
            return offset > 0
        case .center:
            let towardLeading = layoutDirection == .rightToLeft ? offset > 0 : offset < 0
            return position.horizontal == .start ? towardLeading : !towardLeading
        }
    }
#endif
}

extension ThomasEdgePosition {
    /// The edge a banner slides in from and out to. The vertical edge wins for corners;
    /// vertically-centered banners slide from their horizontal edge.
    var bannerSlideEdge: Edge {
        switch vertical {
        case .top: return .top
        case .bottom: return .bottom
        case .center:
            switch horizontal {
            case .start: return .leading
            case .end: return .trailing
            case .center:
                // Unreachable: ThomasEdgePosition requires at least one non-center axis
                assertionFailure("ThomasEdgePosition invariant violated: both axes are center")
                return .top
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func airshipApplyBannerTransition(
        position: ThomasEdgePosition,
        transition: ThomasPresentationInfo.Banner.Transition?,
        reduceMotion: Bool
    ) -> some View {
        // A missing transition defaults to sliding both ways, matching Android.
        let enter = transition?.enter ?? .slide(.init())
        let exit = transition?.exit ?? .slide(.init())
        let edge = position.bannerSlideEdge
        // Reduce Motion replaces the slide with a plain cross-fade; the authored
        // durations still apply through the surrounding withAnimation.
        let resolved: AnyTransition = reduceMotion ? .opacity : .asymmetric(
            insertion: .bannerTransition(for: enter, edge: edge, isExit: false),
            removal: .bannerTransition(for: exit, edge: edge, isExit: true)
        )
        self.transition(resolved)
    }
}

private extension AnyTransition {
    /// The transition for one direction of a banner's own effect -- a slide's exit also fades,
    /// which the entrance does not. A banner's slide has no shape of its own to resolve, unlike
    /// a modal's -- it's always the banner's own placement edge.
    static func bannerTransition(
        for effect: ThomasPresentationInfo.Banner.Effect,
        edge: Edge,
        isExit: Bool
    ) -> AnyTransition {
        switch effect {
        case .fade:
            return .opacity
        case .slide:
            return isExit ? .move(edge: edge).combined(with: .opacity) : .move(edge: edge)
        }
    }
}
