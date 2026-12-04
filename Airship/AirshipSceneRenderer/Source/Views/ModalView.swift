/* Copyright Airship and Contributors */

import SwiftUI
@_spi(AirshipInternal) import AirshipBasement

struct ModalView: View {

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let presentation: ThomasPresentationInfo.Modal
    let layout: AirshipLayout
    @ObservedObject
    var thomasEnvironment: ThomasEnvironment

    /// Window size at display time, so the first frame resolves against the real window.
    let initialWindowSize: CGSize

    let onDismiss: () -> Void

    @State private var contentSize: CGSize? = nil
    @State private var unclampedContent: UnclampedContent? = nil
    @State private var isShowing: Bool = false
    @State private var isDismissing: Bool = false
    
    private static let animateInDuration: Double = 0.2
    private static let animateOutDuration: Double = 0.3
    
    var body: some View {
        GeometryReader { metrics in
            RootView(
                thomasEnvironment: thomasEnvironment,
                layout: layout,
                initialWindowSize: initialWindowSize
            ) { environment in
                // Against the orientation we are actually in: `lock_orientation` doesn't override it,
                // since nothing rotates the scene to match.
                let placement = ThomasPresentationInfo.placement(
                    selectors: presentation.placementSelectors,
                    defaultPlacement: presentation.defaultPlacement,
                    in: environment
                )
                ZStack {
                    if isShowing {
                        if placement.transition?.isPlainFade ?? true {
                            createModalContent(placement: placement, metrics: metrics)
                                .background(
                                    modalBackground(placement, environment: environment)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                )
                                .airshipApplyModalTransition(
                                    transition: placement.transition,
                                    reduceMotion: reduceMotion
                                )
                        } else {
                            modalBackground(placement, environment: environment)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .transition(.opacity)

                            createModalContent(placement: placement, metrics: metrics)
                                .airshipApplyModalTransition(
                                    transition: placement.transition,
                                    reduceMotion: reduceMotion
                                )
                        }
                    }
                }
                .reportsHostFrame(.init(
                    width: metrics.size.width + metrics.safeAreaInsets.leading + metrics.safeAreaInsets.trailing,
                    height: metrics.size.height + metrics.safeAreaInsets.top + metrics.safeAreaInsets.bottom
                ))
                .onAppear {
                    setShowing(transition: placement.transition, state: true)
                }
                .airshipOnChangeOf(thomasEnvironment.isDismissed) { _ in
                    isDismissing = true
                    setShowing(transition: placement.transition, state: false) {
                        onDismiss()
                    }
                }
            }
        }
        .allowsHitTesting(!isDismissing)
        .ignoresSafeArea(ignoreKeyboardSafeArea ? [.keyboard] : [])
    }

    private func setShowing(
        transition: ThomasPresentationInfo.Modal.Transition?,
        state: Bool,
        completion: (() -> Void)? = nil)
    {
        guard thomasEnvironment.extensions.animationsEnabled else {
            isShowing = state
            completion?()
            return
        }
        let duration = if state {
            transition?.enter.durationMilliseconds.map { Double($0) / 1000 } ?? Self.animateInDuration
        } else {
            transition?.exit.durationMilliseconds.map { Double($0) / 1000 } ?? Self.animateOutDuration
        }
        let animation: Animation = state ? .easeIn(duration: duration) : .easeOut(duration: duration)
        withAnimation(animation) {
            isShowing = state
        }

        DispatchQueue.main.asyncAfter(
            deadline: .now() + duration
        ) {
            completion?()
        }
    }

    private var ignoreKeyboardSafeArea: Bool {
        presentation.ios?.keyboardAvoidance == .overTheTop
    }

    private func createModalContent(
        placement: ThomasPresentationInfo.Modal.Placement,
        metrics: GeometryProxy
    ) -> some View {
        let safeArea = placement.safeArea
        let insets = metrics.safeAreaInsets

        let alignment = Alignment(
            horizontal: placement.position?.horizontal.alignment ?? .center,
            vertical: placement.position?.vertical.alignment ?? .center
        )

        var windowConstraints = ViewConstraints(
            size: metrics.size,
            extendedBy: safeArea.regionExtension(insets),
            safeAreaInsets: EdgeInsets()
        )

        // The placement's border is drawn inside the size the author declared, so the content is
        // sized to that size less the stroke on both edges and the border modifier's padding brings
        // the footprint back to what was asked for.
        let strokeWidth = placement.border?.strokeWidth ?? 0
        let placementStroke = CGFloat(strokeWidth * 2)

        let regionSize = CGSize(width: windowConstraints.width ?? 0, height: windowConstraints.height ?? 0)
        let unclampedContentSize = unclampedContent.flatMap {
            $0.placement == placement && $0.region == regionSize ? $0.size : nil
        }
        windowConstraints.safeAreaInsets = safeArea.handedDown(
            insets,
            frameDistance: Self.frameDistance(
                placement: placement,
                safeArea: safeArea,
                windowConstraints: windowConstraints,
                unclampedContentSize: unclampedContentSize
            )
        )

        // An auto axis keeps clear by margin so its ceiling drops; a declared length is shortened instead,
        // since a larger margin would also shrink what its percentage resolves against.
        let clearance = Self.respectedEdgeClearance(
            placement: placement,
            safeArea: safeArea,
            windowConstraints: windowConstraints,
            insets: insets,
            unclampedContentSize: unclampedContentSize
        )
        let autoAxes = placement.size.autoAxes
        let measuresHorizontally = autoAxes.contains(.horizontal) && clearance.leading + clearance.trailing == 0
        let measuresVertically = autoAxes.contains(.vertical) && clearance.top + clearance.bottom == 0
        var contentConstraints = windowConstraints.contentConstraints(
            placement.size,
            contentSize: self.contentSize,
            margin: placement.margin.adding(clearance.on(autoAxes)),
            borderStrokeWidth: strokeWidth
        )
        .shortened(by: clearance.on(autoAxes.complement))

        // Min_height / min_width floor, in points. Kept as a frame below, after the content, so the
        // modal still stands at its floor if it is ever handed a layout whose root declines to.
        // `contentConstraints` carries the same floor down as `minHeight`/`minWidth`, which is what
        // holds the content itself open — and what a percentage inside it takes its share of.
        //
        // Less the stroke, like every other bound: this frame sits inside the border modifier, so a
        // floor left at its declared value would hold the content open to the whole footprint and
        // the modal would stand a stroke too tall on each edge.
        let parentWidth = windowConstraints.width?.subtract(
            placement.margin?.horizontalMargins ?? 0
        )
        let parentHeight = windowConstraints.height?.subtract(
            placement.margin?.verticalMargins ?? 0
        )
        // Capped by the shortened length, or the room when auto, so the floor can't push the frame back into a respected inset.
        let roomWidth = parentWidth.map { max(0, $0 - clearance.leading - clearance.trailing - placementStroke) }
        let roomHeight = parentHeight.map { max(0, $0 - clearance.top - clearance.bottom - placementStroke) }
        let minWidthFloor = placement.size.minWidth?.calculateSize(parentWidth)
            .map { max(0, $0 - placementStroke) }
            .map { clearance.leading + clearance.trailing > 0 ? min($0, contentConstraints.width ?? roomWidth ?? $0) : $0 }
        let minHeightFloor = placement.size.minHeight?.calculateSize(parentHeight)
            .map { max(0, $0 - placementStroke) }
            .map { clearance.top + clearance.bottom > 0 ? min($0, contentConstraints.height ?? roomHeight ?? $0) : $0 }

        // A respected edge's inset is carried as margin, which a percentage minimum would otherwise lose from its share of the region.
        if clearance.leading + clearance.trailing > 0, contentConstraints.width == nil, let minWidthFloor {
            contentConstraints.minWidth = minWidthFloor
        }
        if clearance.top + clearance.bottom > 0, contentConstraints.height == nil, let minHeightFloor {
            contentConstraints.minHeight = minHeightFloor
        }

        let windowRegion: CGSize? = if safeArea.region == .window, let width = windowConstraints.width, let height = windowConstraints.height {
            CGSize(width: width, height: height)
        } else {
            nil
        }

        let safeAreasToIgnore: SafeAreaRegions = if safeArea.region == .window {
            [.container, .keyboard]
        } else {
            []
        }

        return VStack {
            thomasEnvironment.viewFactory.createView(
                self.layout.view,
                constraints: contentConstraints.deductingBorder(of: self.layout.view)
            )
            .background(
                GeometryReader { contentMetrics -> Color in
                    let measured = contentMetrics.size
                    DispatchQueue.main.async {
                        // A zero is not an answer about how tall the content is, and taking it as
                        // one made a capped auto-height modal jitter forever: zero fails the
                        // comparison against the ceiling, so the length is dropped, so a scroll
                        // inside goes back to hugging its full content, so the modal measures its
                        // uncapped self and caps again. Nothing here can legitimately be zero, so
                        // the last real measurement stands.
                        guard measured.width > 0, measured.height > 0 else { return }
                        self.contentSize = measured

                        // Only an axis laid out without clearance measures the content's own length; a clamped one measures the clamp.
                        var unclamped = unclampedContentSize ?? measured
                        if measuresHorizontally { unclamped.width = measured.width }
                        if measuresVertically { unclamped.height = measured.height }
                        let content = UnclampedContent(placement: placement, region: regionSize, size: unclamped)
                        if self.unclampedContent != content {
                            self.unclampedContent = content
                        }
                    }
                    return Color.clear
                }
            )
            .airshipApplyIf(minWidthFloor != nil || minHeightFloor != nil) { view in
                view.frame(
                    minWidth: minWidthFloor,
                    minHeight: minHeightFloor,
                    alignment: .center
                )
            }
            .thomasBackground(
                color: placement.backgroundColor,
                border: placement.border,
                shadow: placement.shadow
            )
            .margin(placement.margin)
            .padding(clearance)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        // The window region is exactly the window: sized from the proposal, a flexible min-size frame inside grows it past the window edge.
        .frame(width: windowRegion?.width, height: windowRegion?.height, alignment: alignment)
        .ignoresSafeArea(safeAreasToIgnore)
        .opacity(self.contentSize == nil ? 0 : 1)
        .animation(nil, value: self.contentSize)
        .accessibilityElement(children: .contain)
    }

    /// Returns how far each side of the placement's frame moves in from its region to stay out of the respected insets.
    ///
    /// The frame is first laid out in the region as if there were no insets, then each side that crosses a
    /// respected inset moves in to it. A declared length is known without measuring. An `auto` length is the
    /// content's unclamped length, held between the minimum and the ceiling; until that is measured the axis
    /// is left unclamped. On a clamped `auto` axis the result also carries the frame's distance from the region
    /// edges, so the content's ceiling is the clamped frame: a centred 300pt frame in a 400pt region under a
    /// 60pt top inset is 60 on top and 50 on the bottom, not 10 and 0.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - safeArea: The placement's region and edge modes.
    ///   - windowConstraints: The region's constraints.
    ///   - insets: The window's safe area insets.
    ///   - unclampedContentSize: The content's size measured on axes laid out without clearance, if known.
    /// - Returns: The amount each side moves in.
    private static func respectedEdgeClearance(
        placement: ThomasPresentationInfo.Modal.Placement,
        safeArea: ThomasPlacementSafeArea,
        windowConstraints: ViewConstraints,
        insets: EdgeInsets,
        unclampedContentSize: CGSize?
    ) -> EdgeInsets {
        guard safeArea.region == .window,
              let windowWidth = windowConstraints.width,
              let windowHeight = windowConstraints.height
        else {
            return EdgeInsets()
        }

        let footprint = Self.footprint(
            placement: placement,
            windowConstraints: windowConstraints,
            unclampedContentSize: unclampedContentSize
        )
        let width = footprint.width
        let height = footprint.height
        let horizontalMargins = placement.margin?.horizontalMargins ?? 0
        let verticalMargins = placement.margin?.verticalMargins ?? 0

        let horizontal = ThomasPlacementSafeArea.Anchor(placement.position?.horizontal)
        let vertical = ThomasPlacementSafeArea.Anchor(placement.position?.vertical)
        var clearance = safeArea.intrusion(
            frame: CGSize(width: width ?? 0, height: height ?? 0),
            window: CGSize(width: windowWidth, height: windowHeight),
            insets: insets,
            horizontal: horizontal,
            vertical: vertical
        )

        if !footprint.isWidthDeclared, let width, clearance.leading + clearance.trailing > 0 {
            let slack = Self.slack(max(0, windowWidth - horizontalMargins - width), anchor: horizontal)
            clearance.leading += slack.start
            clearance.trailing += slack.end
        }
        if !footprint.isHeightDeclared, let height, clearance.top + clearance.bottom > 0 {
            let slack = Self.slack(max(0, windowHeight - verticalMargins - height), anchor: vertical)
            clearance.top += slack.start
            clearance.bottom += slack.end
        }
        return clearance
    }

    /// Returns the frame's size on each axis, margins excluded, as laid out before any respected edge moves it in.
    ///
    /// A declared length is known without measuring. An `auto` length is the content's unclamped length, held
    /// between the minimum and the ceiling, and is nil until that is measured.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - windowConstraints: The region's constraints; its width and height must be known.
    ///   - unclampedContentSize: The content's size measured on axes laid out without clearance, if known.
    /// - Returns: The frame's width and height, and whether each was declared.
    private static func footprint(
        placement: ThomasPresentationInfo.Modal.Placement,
        windowConstraints: ViewConstraints,
        unclampedContentSize: CGSize?
    ) -> Footprint {
        let windowWidth = windowConstraints.width ?? 0
        let windowHeight = windowConstraints.height ?? 0
        let strokeWidth = placement.border?.strokeWidth ?? 0
        let stroke = CGFloat(strokeWidth * 2)
        let declared = windowConstraints.contentConstraints(
            placement.size,
            contentSize: nil,
            margin: placement.margin,
            borderStrokeWidth: strokeWidth
        )

        func footprint(
            _ length: CGFloat?,
            content: CGFloat?,
            min: ThomasSizeConstraint?,
            max: ThomasSizeConstraint?,
            window: CGFloat,
            margins: CGFloat
        ) -> CGFloat? {
            if let length { return length + stroke }
            guard let content else { return nil }
            let room = window - margins
            let declaredMax = max.flatMap { $0.isPercent ? $0.calculateSize(window).map { Swift.min($0, window) - margins } : $0.calculateSize(window) }
            let ceiling = declaredMax.map { Swift.min($0, room) } ?? room
            let floor = min?.calculateSize(room) ?? 0
            return Swift.min(ceiling, Swift.max(floor, content + stroke))
        }

        let horizontalMargins = placement.margin?.horizontalMargins ?? 0
        let verticalMargins = placement.margin?.verticalMargins ?? 0
        let width = footprint(
            declared.width,
            content: unclampedContentSize?.width,
            min: placement.size.minWidth,
            max: placement.size.maxWidth,
            window: windowWidth,
            margins: horizontalMargins
        )
        let height = footprint(
            declared.height,
            content: unclampedContentSize?.height,
            min: placement.size.minHeight,
            max: placement.size.maxHeight,
            window: windowHeight,
            margins: verticalMargins
        )

        return Footprint(
            width: width,
            height: height,
            isWidthDeclared: declared.width != nil,
            isHeightDeclared: declared.height != nil
        )
    }

    /// A frame's size on each axis, margins excluded; nil on an `auto` axis not yet measured.
    private struct Footprint {
        let width: CGFloat?
        let height: CGFloat?
        let isWidthDeclared: Bool
        let isHeightDeclared: Bool
    }

    /// Returns the frame's distance from each window edge under `auto` in the window region, once its size is known.
    ///
    /// - Parameters:
    ///   - placement: The placement.
    ///   - safeArea: The placement's region and edge modes.
    ///   - windowConstraints: The region's constraints.
    ///   - unclampedContentSize: The content's size measured on axes laid out without clearance, if known.
    /// - Returns: The distance on each edge, or nil when it isn't needed or the size isn't known yet.
    private static func frameDistance(
        placement: ThomasPresentationInfo.Modal.Placement,
        safeArea: ThomasPlacementSafeArea,
        windowConstraints: ViewConstraints,
        unclampedContentSize: CGSize?
    ) -> EdgeInsets? {
        guard safeArea.isAuto, safeArea.region == .window,
              let windowWidth = windowConstraints.width,
              let windowHeight = windowConstraints.height
        else {
            return nil
        }
        let size = footprint(placement: placement, windowConstraints: windowConstraints, unclampedContentSize: unclampedContentSize)
        guard let width = size.width, let height = size.height else { return nil }
        return safeArea.frameDistance(
            frame: CGSize(width: width, height: height),
            window: CGSize(width: windowWidth, height: windowHeight)
        )
    }

    /// Returns how `slack` splits before and after a frame placed at `anchor`.
    ///
    /// - Parameters:
    ///   - slack: The region's length less the frame's.
    ///   - anchor: Where the frame sits on the axis.
    /// - Returns: The space before and after the frame.
    private static func slack(_ slack: CGFloat, anchor: ThomasPlacementSafeArea.Anchor) -> (start: CGFloat, end: CGFloat) {
        switch anchor {
        case .start: (0, slack)
        case .center: (slack / 2, slack / 2)
        case .end: (slack, 0)
        }
    }

    private func modalBackground(
        _ placement: ThomasPresentationInfo.Modal.Placement,
        environment: ThomasSelectorEnvironment
    ) -> some View {
        Rectangle()
            .foreground(placement.shade, selectorEnvironment: environment, fallbackColor: .airshipTappableClear)
            .ignoresSafeArea(.all)
            .airshipApplyIf(self.presentation.dismissOnTouchOutside == true) { view in
                view.addTapGesture {
                    self.thomasEnvironment.dismiss()
                }
            }
    }
}

/// The content's size on each `auto` axis laid out without clearance, and the layout it was measured in.
private struct UnclampedContent: Equatable {
    let placement: ThomasPresentationInfo.Modal.Placement
    let region: CGSize
    let size: CGSize
}

extension ThomasConstrainedSize {
    /// The axes whose length is `auto`.
    fileprivate var autoAxes: Axis.Set {
        var axes: Axis.Set = []
        if case .auto = width { axes.insert(.horizontal) }
        if case .auto = height { axes.insert(.vertical) }
        return axes
    }
}

extension Axis.Set {
    fileprivate var complement: Axis.Set {
        Axis.Set([.horizontal, .vertical]).subtracting(self)
    }
}

extension EdgeInsets {
    /// Returns these insets with every edge off `axes` zeroed.
    fileprivate func on(_ axes: Axis.Set) -> EdgeInsets {
        EdgeInsets(
            top: axes.contains(.vertical) ? top : 0,
            leading: axes.contains(.horizontal) ? leading : 0,
            bottom: axes.contains(.vertical) ? bottom : 0,
            trailing: axes.contains(.horizontal) ? trailing : 0
        )
    }
}

extension Optional where Wrapped == ThomasMargin {
    /// Returns the margin grown by `insets`, unchanged when there is nothing to add.
    fileprivate func adding(_ insets: EdgeInsets) -> ThomasMargin? {
        guard insets != EdgeInsets() else { return self }
        return ThomasMargin(
            top: (self?.top ?? 0) + insets.top,
            bottom: (self?.bottom ?? 0) + insets.bottom,
            start: (self?.start ?? 0) + insets.leading,
            end: (self?.end ?? 0) + insets.trailing
        )
    }
}

extension ViewConstraints {
    /// Returns these constraints with each declared length shortened by `insets` on its axis.
    fileprivate func shortened(by insets: EdgeInsets) -> ViewConstraints {
        guard insets != EdgeInsets() else { return self }
        var result = self
        if let width {
            let shortened = max(0, width - insets.leading - insets.trailing)
            result.width = shortened
            result.maxWidth = shortened
        }
        if let height {
            let shortened = max(0, height - insets.top - insets.bottom)
            result.height = shortened
            result.maxHeight = shortened
        }
        return result
    }
}

private extension View {

    @ViewBuilder
    func airshipApplyModalTransition(
        transition: ThomasPresentationInfo.Modal.Transition?,
        reduceMotion: Bool
    ) -> some View {
        // Reduce Motion replaces movement with a plain cross-fade; the authored
        // durations still apply through the surrounding withAnimation.
        if let transition, !reduceMotion {
            self.transition(
                .asymmetric(
                    insertion: .thomasTransition(for: transition.enter),
                    removal: .thomasTransition(for: transition.exit)
                )
            )
        } else {
            self.transition(.opacity)
        }
    }
}

private extension AnyTransition {

    /// The transition for one direction's own effect -- shared by insertion and removal, so a
    /// shape animates identically regardless of which side of a mixed pair it came from.
    static func thomasTransition(for effect: ThomasPresentationInfo.Modal.Effect) -> AnyTransition {
        switch effect {
        case .fade:
            return .opacity
        case .slide(let slideEffect):
            return .move(edge: slideEffect.edge)
        case .explode(let explodeEffect):
            return .move(corner: explodeEffect.corner)
        }
    }

    static func move(edge: ThomasEdgePosition) -> AnyTransition {
        if (edge.horizontal == .center) {
            switch edge.vertical {
            case .top: return .move(edge: .top)
            case .bottom: return .move(edge: .bottom)
            case .center: break
            }
        }

        if (edge.vertical == .center) {
            switch edge.horizontal {
            case .start: return .move(edge: .leading)
            case .end: return .move(edge: .trailing)
            case .center: break
            }
        }

        return .opacity
    }

    /// A diagonal move to (or from) one corner -- `insertion`/`removal` on the outer
    /// `.asymmetric` transition already say which direction this plays, so there's only ever
    /// the one corner to move against here, not an enter/exit pair.
    static func move(corner: ThomasCornerPosition) -> AnyTransition {
        let verticalEdge: Edge = (corner.vertical == .top) ? .top : .bottom
        let horizontalEdge: Edge = (corner.horizontal == .start) ? .leading : .trailing
        return .move(edge: verticalEdge).combined(with: .move(edge: horizontalEdge))
    }
}
