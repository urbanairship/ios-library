/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
import Combine
@_spi(AirshipInternal) import AirshipBasement

#if canImport(UIKit)
import UIKit
#endif

#if canImport(AppKit)
import AppKit
#endif

@MainActor
struct Pager: View {

    private enum PagerEvent {
        case gesture(identifier: String, reportingMetadata: AirshipJSON?)
        case automated(identifier: String, reportingMetadata: AirshipJSON?)
        case accessibilityAction(ThomasAccessibilityAction)
        case defaultSwipe(PagerState.NavigationResult)
    }

    // For debugging, set to true to force legacy pager behavior on iOS 17+
    private static let forceLegacyPager: Bool = false

    private static let timerTransition: CGFloat = 0.01
    private static let minDragDistance: CGFloat = 60.0
    static let animationSpeed: TimeInterval = 0.75

    @EnvironmentObject private var formState: ThomasFormState
    @EnvironmentObject private var pagerState: PagerState
    @EnvironmentObject private var thomasState: ThomasState
    @EnvironmentObject private var thomasEnvironment: ThomasEnvironment
    @EnvironmentObject private var asyncViewState: ThomasAsyncViewState

    @Environment(\.isVisible) private var isVisible
    @Environment(\.layoutState) private var layoutState
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.isVoiceOverRunning) private var isVoiceOverRunning
#if !os(tvOS) && !os(watchOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
#endif

    private let info: ThomasViewInfo.Pager
    private let constraints: ViewConstraints

    @State private var lastReportedPageID: String?
    @State private var hasReportedCompleted: Bool = false
    @GestureState private var translation: CGFloat = 0
    @State private var size: CGSize?

    /// The modern page track's live scroll position, read only by the parallax layers.
    @State private var offsetTracker = ThomasContentOffsetTracker()
    @State private var pagerScrollSpaceID = UUID()
    @State private var scrollPosition: String?
    @State private var pageHeights: [String: CGFloat] = [:]
    @State private var gestureExclusionFrames: [CGRect] = []
    @State private var widthResyncTask: Task<Void, Never>?
    @State private var lastWidthResyncDate: Date?
    @State private var isInitialWidthSync: Bool = true
    private static let widthResyncInterval: TimeInterval = 0.15
    private static let initialWidthResyncDelay: TimeInterval = 0.03
    private let timer: Publishers.Autoconnect<Timer.TimerPublisher>

    /// Per-pager coordinate space that interactive children report their frames into so region
    /// tap gestures can skip taps that land on them. Keyed by the resolved pager ID to avoid
    /// collisions between nested pagers.
    private var gestureExclusionSpaceName: String {
        "airship.pager.gestureExclusion.\(resolvedPagerID)"
    }

    private var pagerScrollSpaceName: String {
        "airship.pager.scrollOffset.\(pagerScrollSpaceID)"
    }

    /// Mirrors `makePager`'s own choice, so a background reads the live signal that actually
    /// matches which track is on screen rather than assuming one or the other.
    private var usesScrollViewPager: Bool {
        if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
            return !Self.forceLegacyPager
        }
        return false
    }

    private var resolvedPagerID: String {
        let pagerID = self.info.properties.identifier ?? pagerState.identifier
#if !os(tvOS) && !os(watchOS)
        let verticalClass = verticalSizeClass == .regular ? "p" : "l"
        return "\(pagerID)-\(verticalClass)"
#else
        return pagerID
#endif
    }

    /// Whether the pager's own height is a floor to grow past, rather than a fixed cap --
    /// `makePager()` only calls into `makeAutoHeightPager` when this holds.
    private var pagerHeightIsFloor: Bool {
        constraints.height == nil
    }

    private var isLegacyPageSwipeEnabled: Bool {
        if #available(iOS 17.0, *) {
            return if Self.forceLegacyPager {
                self.info.isDefaultSwipeEnabled
            } else {
                false
            }
        }

        return self.info.isDefaultSwipeEnabled
    }

    private var shouldAddSwipeGesture: Bool {
        if isLegacyPageSwipeEnabled { return true }
        if self.info.containsGestures([.swipe]) { return true }
        return false
    }

    private var shouldAddA11ySwipeActions: Bool {
        if isVoiceOverRunning {
            return false
        }
        if self.info.isDefaultSwipeEnabled { return true }
        if self.info.containsGestures([.swipe]) { return true }
        return false
    }

    init(
        info: ThomasViewInfo.Pager,
        constraints: ViewConstraints
    ) {
        self.info = info
        self.constraints = constraints
        self.timer = Timer.publish(
            every: Pager.timerTransition,
            on: .main,
            in: .default
        )
        .autoconnect()
    }

    @ViewBuilder
    func makePager() -> some View {
        // The single-page fast path must not apply to branching pagers: their resolved
        // page count changes as state changes, and switching between this structure and
        // the multi-page one resets the SwiftUI identity (and any @StateObject) of every
        // view on the page.
        if (pagerState.pageItems.count == 1 && !pagerState.isBranching) {
            self.makeSinglePagePager()
        } else if constraints.height == nil {
            self.makeAutoHeightPager()
        } else {
            self.makeMultiPagePager()
        }
    }

    @ViewBuilder
    private func makeAutoHeightPager() -> some View {
        let currentPageHeight = pageHeights[pagerState.currentPageId ?? ""]
        let childConstraints = ViewConstraints(
            width: constraints.width,
            height: nil,
            isHorizontalFixedSize: self.constraints.isHorizontalFixedSize,
            isVerticalFixedSize: self.constraints.isVerticalFixedSize,
            isHorizontalAbsoluteSize: self.constraints.isHorizontalAbsoluteSize,
            isVerticalAbsoluteSize: false,
            safeAreaInsets: self.constraints.safeAreaInsets
        )

        if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *),
           !Self.forceLegacyPager {
            makeScrollViewPager(
                childConstraints: childConstraints,
                width: constraints.width,
                height: currentPageHeight
            )
            .fixedSize(horizontal: false, vertical: true)
            .airshipMeasureView(self.$size)
        } else {
            makeLegacyPager(
                childConstraints: childConstraints,
                width: constraints.width,
                height: currentPageHeight
            )
            .fixedSize(horizontal: false, vertical: true)
            .airshipMeasureView(self.$size)
        }
    }

    @ViewBuilder
    private func makeMultiPagePager() -> some View {
        GeometryReader { metrics in
            let width = metrics.size.width.safeValue
            let height = metrics.size.height.safeValue
            let childConstraints = ViewConstraints(
                width: width,
                height: height,
                isHorizontalFixedSize: self.constraints.isHorizontalFixedSize,
                isVerticalFixedSize: self.constraints.isVerticalFixedSize,
                isHorizontalAbsoluteSize: self.constraints.isHorizontalAbsoluteSize,
                isVerticalAbsoluteSize: self.constraints.isVerticalAbsoluteSize,
                safeAreaInsets: self.constraints.safeAreaInsets
            )

            if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
                if (Self.forceLegacyPager) {
                    makeLegacyPager(childConstraints: childConstraints, width: width, height: height)
                } else {
                    makeScrollViewPager(childConstraints: childConstraints, width: width, height: height)
                }
            } else {
                makeLegacyPager(childConstraints: childConstraints, width: width, height: height)
            }
        }
        .airshipMeasureView(self.$size)
    }

    @ViewBuilder
    private func makeSinglePagePager() -> some View {
        thomasEnvironment.viewFactory.createView(
            pagerState.pageItems[0].view,
            constraints: constraints
        )
        .environment(\.isVisible, self.isVisible)
        .environment(
            \.pageIdentifier,
             pagerState.pageItems[0].identifier
        )
        .constraints(constraints)
        .airshipMeasureView(self.$size)
    }

    @ViewBuilder
    private func makeLegacyPager(
        childConstraints: ViewConstraints,
        width: CGFloat?,
        height: CGFloat?
    ) -> some View {
        VStack {
            HStack(spacing: 0) {
                ForEach(0..<pagerState.pageItems.count, id: \.self) { index in
                    makePageView(
                        for: index,
                        childConstraints: childConstraints,
                        width: width,
                        height: height,
                        isLegacyPager: true
                    )
                    .onAppear {
                        if pagerState.pageItems[index].identifier == pagerState.currentPageId {
                            pagerState.confirmNavigation()
                        }
                    }
                }
            }
            .offset(x: -((width ?? 0) * CGFloat(pagerState.pageIndex)))
            .offset(x: calcDragOffset(index: pagerState.pageIndex))
            .animation(.interactiveSpring(duration: Pager.animationSpeed), value: pagerState.pageIndex)
        }
        .frame(width: width, alignment: .leading)
        .airshipHeight(height, floor: pagerHeightIsFloor, alignment: .leading)
        .clipped()
    }


    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @ViewBuilder
    private func makeScrollViewPager(
        childConstraints: ViewConstraints,
        width: CGFloat?,
        height: CGFloat?
    ) -> some View {
        ScrollViewReader { proxy in
            makePageScrollView(childConstraints: childConstraints, width: width, height: height)
            .coordinateSpace(name: pagerScrollSpaceName)
            .scrollDisabled(self.info.properties.disableSwipe == true || self.pagerState.isScrollingDisabled)
            .allowsHitTesting(!pagerState.isNavigationInProgress)
            .scrollTargetBehavior(Self.scrollTargetBehavior)
            .scrollPosition(id: $scrollPosition)
            .scrollIndicators(.never)
            .accessibilityElement(children: .contain)
            .airshipOnChangeOf(scrollPosition, initial: false) { value in
                // onChange fires inside the view update transaction — publishing
                // state from here is undefined behavior. Hop off the transaction
                // before reacting.
                Task { @MainActor in
                    guard let value, value != self.pagerState.currentPageId else {
                        return
                    }

                    // While a programmatic navigation is settling the scroll view can
                    // re-report the outgoing page (branching re-layout while the lazily
                    // inserted destination loads). Ignoring it is not enough — the
                    // writeback re-anchors this binding to the wrong page, and the next
                    // re-layout visually snaps back to it. Re-assert the destination.
                    guard !self.pagerState.isNavigationInProgress else {
                        if let current = self.pagerState.currentPageId, value != current {
                            withAnimation {
                                self.scrollPosition = current
                            }
                        }
                        return
                    }

                    let result = self.pagerState.navigateToPage(id: value)
                    if let result {
                        handleEvents(.defaultSwipe(result))
                    }
                }
            }
            .frame(width: width, alignment: .leading)
            .airshipHeight(height, floor: pagerHeightIsFloor, alignment: .leading)
            .clipped()
            .id(resolvedPagerID)
            .task(id: resolvedPagerID) {
                proxy.scrollTo(scrollPosition)
            }
            .airshipOnChangeOf(width, initial: true) { _ in
                // The scroll view's content offset is stored in absolute points and doesn't
                // re-derive itself from the new page width as the container resizes (e.g. a
                // live macOS window drag), so the offset drifts between pages. `initial: true`
                // also runs this on first appearance: on macOS the ScrollView's lazy content can
                // still be settling its real page frames when the one-shot `.task` above fires
                // its first `scrollTo`, and nothing else re-corrects that afterward.
                let isInitial = isInitialWidthSync
                isInitialWidthSync = false
                scheduleResync(isInitial: isInitial, proxy: proxy)
            }
            .airshipOnChangeOf(isVisible) { visible in
                guard visible else { return }
                // Re-appearing (e.g. a Message Center split/stack swap) can find the lazy
                // ScrollView's content still settling, same as a true first appearance, so take
                // the fast settle-correction path again. Handled here rather than by touching
                // isInitialWidthSync: that flag is only consulted the next time width actually
                // changes, which reappearance alone doesn't trigger, so setting it wouldn't
                // schedule anything -- this calls the correction directly instead.
                scheduleResync(isInitial: true, proxy: proxy)
            }
        }
    }

    /// The horizontal scroll view holding the pages, reporting its offset to parallax layers when it has any.
    ///
    /// The page track stays the scroll view's direct content. Wrapping it, even in a conditional that
    /// applies nothing, stops the pager snapping when it is nested in another pager or has parallax.
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    @ViewBuilder
    private func makePageScrollView(
        childConstraints: ViewConstraints,
        width: CGFloat?,
        height: CGFloat?
    ) -> some View {
        let hasParallax = info.properties.backgrounds?.hasParallax == true
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
            ScrollView(.horizontal) {
                makePageTrack(childConstraints: childConstraints, width: width, height: height)
            }
            .airshipApplyIf(hasParallax) {
                $0.thomasTrackScrollOffset(offsetTracker, axis: .horizontal)
            }
        } else if hasParallax {
            ScrollView(.horizontal) {
                makePageTrack(childConstraints: childConstraints, width: width, height: height)
                    .thomasTrackContentOffset(
                        offsetTracker,
                        axis: .horizontal,
                        coordinateSpaceName: pagerScrollSpaceName,
                        viewportLength: size?.width ?? 0
                    )
            }
        } else {
            ScrollView(.horizontal) {
                makePageTrack(childConstraints: childConstraints, width: width, height: height)
            }
        }
    }

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    private func makePageTrack(
        childConstraints: ViewConstraints,
        width: CGFloat?,
        height: CGFloat?
    ) -> some View {
        LazyHStack(spacing: 0) {
            ForEach(0..<pagerState.pageItems.count, id: \.self) { index in
                makePageView(
                    for: index,
                    childConstraints: childConstraints,
                    width: width,
                    height: height,
                    isLegacyPager: false
                )
                .containerRelativeFrame(.horizontal)
                .onAppear {
                    if pagerState.pageItems[index].identifier == pagerState.currentPageId {
                        pagerState.confirmNavigation()
                    }
                }
            }
        }
        .scrollTargetLayout()
    }

    /// Corrects the scroll offset, either right away, after a short settle delay, or both.
    ///
    /// Correcting on every single tick isn't safe -- scrollTo's underlying offset change is
    /// itself asynchronous, so a fast burst can race the previous correction. Throttle instead:
    /// fire right away if it's been a while since the last correction (bounds how far a long
    /// resize can drift), and always schedule a trailing correction too, so the last tick in a
    /// burst still gets one final correction once things settle.
    ///
    /// `isInitial` skips that throttle for a settle-correction that isn't part of a resize burst
    /// (first appearance, or reappearance finding lazy content still settling) -- it doesn't need
    /// to wait out the full resize-throttle window, just long enough for the layout pass to land,
    /// which is much sooner.
    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    private func scheduleResync(isInitial: Bool, proxy: ScrollViewProxy) {
        let delay = isInitial ? Self.initialWidthResyncDelay : Self.widthResyncInterval

        widthResyncTask?.cancel()

        let now = Date()
        if isInitial || (lastWidthResyncDate.map({ now.timeIntervalSince($0) >= Self.widthResyncInterval }) ?? true) {
            resyncScrollPosition(proxy)
        }

        widthResyncTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            resyncScrollPosition(proxy)
        }
    }

    @available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
    private func resyncScrollPosition(_ proxy: ScrollViewProxy) {
        lastWidthResyncDate = Date()

        // No animation -- animating here would sweep through intermediate pages and fire
        // spurious navigateToPage calls, same as the nil-scrollPosition case in `body`.
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            proxy.scrollTo(scrollPosition)
        }
    }

    @ViewBuilder
    private func makePageView(
        for index: Int,
        childConstraints: ViewConstraints,
        width: CGFloat?,
        height: CGFloat?,
        isLegacyPager: Bool
    ) -> some View {
        let pageItem = pagerState.pageItems[index]
        let isCurrentPage = self.isVisible && pageItem.identifier == pagerState.currentPageId

        VStack {
            thomasEnvironment.viewFactory.createView(
                pageItem.view,
                constraints: childConstraints
            )
            .airshipApplyIf(isLegacyPager) { view in
                view.allowsHitTesting(isCurrentPage)
            }
            .environment(\.isVisible, isCurrentPage)
            .environment(\.pageIdentifier, pageItem.identifier)
            .accessibilityActions {
                makeAccessibilityActions(pageItem: pageItem)
            }
            .accessibilityHidden(!isCurrentPage)
        }
        .airshipApplyIf(self.constraints.height == nil) { view in
            view.airshipMeasureView { newSize in
                guard let height = newSize.height.safeValue else { return }
                if pageHeights[pageItem.identifier] != height {
                    pageHeights[pageItem.identifier] = height
                }
            }
        }
        .frame(width: width, alignment: .center)
        .airshipHeight(height, floor: pagerHeightIsFloor, alignment: .center)
        .environment(
            \.isButtonActionsEnabled,
             (!self.isLegacyPageSwipeEnabled || self.translation == 0)
        )
        .accessibilityElement(children: .contain)
        .id(pageItem.identifier)
    }

    @ViewBuilder
    private func makeAccessibilityActions(pageItem: ThomasViewInfo.Pager.Item) -> some View {
        if let actions = pageItem.accessibilityActions {
            ForEach(0..<actions.count, id: \.self) { i in
                let action = actions[i]
                Button {
                    handleEvents(.accessibilityAction(action))
                    self.process(action.preparedOutcomes())
                } label: {
                    Text(
                        thomasEnvironment.resolveContentDescription(for: action.accessible) ?? "unknown"
                    )
                }
                .accessibilityRemoveTraits(.isButton)
            }
        }
    }

    @ViewBuilder
    var body: some View {
        makePager()
            .coordinateSpace(name: gestureExclusionSpaceName)
            .transformEnvironment(\.pagerTapExclusionSpace) { space in
                // Only override when this pager has tap gestures; otherwise leave any
                // enclosing pager's space in place so its exclusions keep working
                // through this pager's subtree.
                if self.info.containsGestures([.tap]) {
                    space = gestureExclusionSpaceName
                }
            }
            .onPreferenceChange(PagerGestureExclusionFramesKey.self) { [spaceName = gestureExclusionSpaceName] frames in
                // Preferences bubble past this pager to enclosing pagers; keep only the
                // frames measured in this pager's coordinate space.
                let resolved = frames.filter { $0.space == spaceName }.map(\.frame)
                Task { @MainActor in
                    self.gestureExclusionFrames = resolved
                }
            }
            .onAppear(perform: attachToPagerState)
            .onDisappear {
                widthResyncTask?.cancel()
            }
            .airshipOnChangeOf(pagerState.completed) { completed in
                guard completed else { return }
                Task { @MainActor in
                    reportCompleted()
                }
            }
            .airshipOnChangeOf(pagerState.currentPageId, initial: true) { pageID in
                guard let pageID else { return }

                // onChange fires inside the view update transaction. reportPage
                // publishes (state actions, analytics, progress) and the scroll
                // below mutates state — doing either mid-transaction is what floods
                // "Publishing changes from within view updates" and leaves the
                // scroll view in an undefined state. Hop off the transaction first.
                Task { @MainActor in
                    handlePageChange(pageID)
                }
            }
            .airshipOnChangeOf(isVisible) { visible in
                guard visible else { return }
                Task { @MainActor in
                    if let pageID = pagerState.currentPageId {
                        reportPage(pageID: pageID)
                    }
                    if pagerState.completed {
                        reportCompleted()
                    }
                }
            }
            .onReceive(self.timer) { _ in
                onTimer()
            }

#if !os(tvOS)
            .airshipApplyIf(self.shouldAddSwipeGesture) { view in
                view.simultaneousGesture(
                    makeSwipeGesture()
                )
            }
            .airshipApplyIf(self.shouldAddA11ySwipeActions) { view in
                view.accessibilityScrollAction  { edge in
                    let swipeDirection = PagerSwipeDirection.from(
                        edge: edge,
                        layoutDirection: self.layoutDirection
                    )
                    handleSwipe(direction: swipeDirection, isAccessibilityScrollAction: true)
                }
            }
            .airshipApplyIf(self.info.containsGestures([.hold, .tap])) { view in
                view.addPagerTapGesture(
                    onTouch: { isPressed in
                        handleTouch(isPressed: isPressed)
                    },
                    onTap: { location in
                        handleTap(tapLocation: location)
                    }
                )
            }
#endif
            .constraints(constraints)
            .airshipApplyIf(usesScrollViewPager) {
                $0.thomasParallaxBackgrounds(
                    info.properties.backgrounds,
                    axis: .horizontal,
                    offsetTracker: offsetTracker,
                    maxTravel: pagerMaxTravel
                )
            }
            .airshipApplyIf(!usesScrollViewPager) {
                // The same spring makeLegacyPager keys its own offset to.
                $0.thomasParallaxBackgrounds(
                    info.properties.backgrounds,
                    axis: .horizontal,
                    contentOffset: legacyPagerContentOffset,
                    maxTravel: pagerMaxTravel,
                    animation: .interactiveSpring(duration: Pager.animationSpeed),
                    animationValue: pagerState.pageIndex
                )
            }
            .thomasCommon(self.info)
            .airshipGeometryGroupCompat()
            .accessibilityElement(children: .contain)

    }

    // MARK: Handle Gesture


#if !os(tvOS)
    private func makeSwipeGesture() -> some Gesture {
        return DragGesture(minimumDistance: Self.minDragDistance)
            .updating(self.$translation) { value, state, _ in
                guard self.isLegacyPageSwipeEnabled else {
                    return
                }

                if (abs(value.translation.width) > Self.minDragDistance) {
                    state = if (value.translation.width > 0) {
                        value.translation.width - Self.minDragDistance
                    } else {
                        value.translation.width + Self.minDragDistance
                    }
                } else {
                    state = 0
                }
            }
            .onEnded { value in
                guard
                    let size = self.size,
                    let swipeDirection = PagerSwipeDirection.from(
                        dragValue: value,
                        size: size,
                        layoutDirection: layoutDirection
                    )
                else {
                    return
                }

                handleSwipe(direction: swipeDirection)
            }
    }

    private func handleTap(tapLocation: CGPoint)  {
        guard let size = size else {
            return
        }

        // A tap that lands on an interactive child (e.g. a button) is consumed by that child
        // and should not also fire a region gesture. Buttons report their frames via
        // reportPagerGestureExclusion(); skip the region gesture when the tap is inside one.
        if let excluded = gestureExclusionFrames.first(where: { $0.contains(tapLocation) }) {
            AirshipLogger.trace(
                "Pager region tap at \(tapLocation) excluded: landed on interactive element frame \(excluded)"
            )
            return
        }

        let pagerGestureExplorer = PagerGestureMapExplorer(
            CGRect(
                x: 0,
                y: 0,
                width: size.width,
                height: size.height
            )
        )

        let locations = pagerGestureExplorer.location(
            layoutDirection: layoutDirection,
            forPoint: tapLocation
        )

        locations.forEach { location in
            self.info.retrieveGestures(type: ThomasViewInfo.Pager.Gesture.Tap.self)
                .filter { $0.location == location }
                .forEach { gesture in
                    handleEvents(
                        .gesture(
                            identifier: gesture.identifier,
                            reportingMetadata: gesture.reportingMetadata
                        )
                    )
                
                    self.process(gesture.outcomes ?? gesture.behavior?.makeOutcomes())
                }
        }
    }

#endif

    // MARK: Utils methods

    /// Reacts to a currentPageId change: reports the page view and scrolls the
    /// pager to it. Must run OUTSIDE the view update transaction (see the
    /// onChange(currentPageId) handler) — it publishes state and mutates
    /// scrollPosition.
    private func handlePageChange(_ pageID: String) {
        reportPage(pageID: pageID)

        // Dismiss the keyboard on any page change — button, programmatic, or swipe. This
        // runs before the scroll-sync guard below so it fires even for a swipe (which has
        // already moved scrollPosition to the new page). A focused text input on the
        // outgoing page otherwise stays first responder and UIKit keyboard-avoidance
        // scrolls the pager back to reveal it — undoing the navigation. The signal only
        // resigns this layout's focused input (RootView bridges focusedID to the SwiftUI
        // focus state); it never touches the host app's keyboard, so it's always safe.
        thomasEnvironment.focusedID = nil

        guard pageID != scrollPosition else { return }

        if scrollPosition != nil {
            if #available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *) {
                // Hold the navigation lock for the whole scroll animation —
                // the fixed cooldown expires mid-flight, and a stale
                // scrollPosition writeback after that (branching re-layout
                // while the lazily inserted destination settles) reads as a
                // user swipe back to the outgoing page.
                pagerState.beginNavigation()
                withAnimation {
                    scrollPosition = pageID
                } completion: {
                    // A spurious writeback during the animation can leave the
                    // binding anchored to the outgoing page — repair it before
                    // releasing the navigation lock.
                    if let current = pagerState.currentPageId, scrollPosition != current {
                        withAnimation {
                            scrollPosition = current
                        }
                    }
                    pagerState.endNavigation()
                }
            } else {
                // No animation completion pre-iOS 17 — begin/end immediately so the
                // tail cooldown provides the (previous, fixed-length) lock window.
                pagerState.beginNavigation()
                withAnimation {
                    scrollPosition = pageID
                }
                pagerState.endNavigation()
            }
        } else {
            // Nil means the scroll view was just created or recreated (e.g. after
            // rotation rebuilds via .id(verticalSizeClass)). Set directly without
            // animation — animating from offset 0 sweeps intermediate pages and
            // fires spurious navigateToPage calls via onChange(scrollPosition).
            scrollPosition = pageID
        }
    }

    private func attachToPagerState() {
        pagerState.setPagesAndListenForUpdates(
            pages: info.properties.items,
            thomasState: thomasState,
            swipeDisableSelectors: info.properties.disableSwipePredicate
        )
    }

    private func handleSwipe(
        direction: PagerSwipeDirection,
        isAccessibilityScrollAction: Bool = false
    ) {
        switch(direction) {
        case .up: fallthrough
        case .down:
            self.info.retrieveGestures(type: ThomasViewInfo.Pager.Gesture.Swipe.self)
                .filter {
                    if ($0.direction == .up && direction == .up) {
                        return true
                    }

                    if ($0.direction == .down && direction == .down) {
                        return true
                    }

                    return false
                }
                .forEach { gesture in
                    handleEvents(
                        .gesture(
                            identifier: gesture.identifier,
                            reportingMetadata: gesture.reportingMetadata
                        )
                    )
                    
                    self.process(gesture.outcomes ?? gesture.behavior?.makeOutcomes())
                }
        case .start:
            guard
                !pagerState.isFirstPage, self.pagerState.canGoBack,
                isAccessibilityScrollAction || self.isLegacyPageSwipeEnabled
            else {
                return
            }

            // Treat a11y swipes as page requests so they animate
            if let result = pagerState.process(request: .back) {
                self.handleEvents(.defaultSwipe(result))
            }
        case .end:
            guard
                !pagerState.isLastPage,
                isAccessibilityScrollAction || self.isLegacyPageSwipeEnabled
            else {
                return
            }

            // Treat a11y swipes as page requests so they animate
            if let result = pagerState.process(request: .next) {
                self.handleEvents(.defaultSwipe(result))
            }
        }
    }

    private func handleTouch(isPressed: Bool) {
        self.info.retrieveGestures(type: ThomasViewInfo.Pager.Gesture.Hold.self).forEach { gesture in
            if !isPressed {
                handleEvents(
                    .gesture(
                        identifier: gesture.identifier,
                        reportingMetadata: gesture.reportingMetadata
                    )
                )
            }
            
            let outcomes = if isPressed {
                gesture.pressOutcomes ?? gesture.pressBehavior?.makeOutcomes()
            } else {
                gesture.releaseOutcomes ?? gesture.releaseBehavior?.makeOutcomes()
            }
            
            self.process(outcomes)
        }
    }

    private func onTimer() {
        // `pageIndex` comes from `pageItems`, so `pageItems` still needs its own bounds
        // check here; `currentPageState` already guards the `pageStates` side for the
        // same index.
        let index = self.pagerState.pageIndex

        guard !isVoiceOverRunning,
              self.pagerState.pageItems.indices.contains(index),
              let pageState = self.pagerState.currentPageState,
              let automatedActions = self.pagerState.pageItems[index].automatedActions
        else {
            return
        }

        let duration = pageState.delay
        let safeDuration = (duration > 0 && duration.isFinite) ? duration : 1.0

        if self.pagerState.inProgress {
            if (self.pagerState.progress < 1) {
                self.pagerState.progress += Pager.timerTransition / safeDuration
            }

            // Check for any automated action past the current duration that have not been executed yet
            automatedActions.filter {
                let isExecuted = (self.pagerState.currentPageState?.automatedActionStatus[$0.identifier] == true)
                let isOlder = (self.pagerState.progress * duration) >= ($0.delay ?? 0.0)
                return !isExecuted && isOlder
            }.forEach { action in
                self.processAutomatedAction(action)
            }
        }
    }

    private func processAutomatedAction(_ automatedAction: ThomasAutomatedAction) {
        self.handleEvents(
            .automated(
                identifier: automatedAction.identifier,
                reportingMetadata: automatedAction.reportingMetadata
            )
        )

        self.process(automatedAction.preparedOutcomes())

        self.pagerState.markAutomatedActionExecuted(automatedAction.identifier)
    }

    private func process(_ outcomes: [ThomasOutcome]?) {
        guard let outcomes else { return }
        
        Task {
            await thomasState.process(
                outcomes: outcomes,
                actionsDelegate: { [weak thomasEnvironment = thomasEnvironment, layoutState] outcome in
                    switch outcome {
                    case .formAction: break
                    case .dismiss(let outcome):
                        thomasEnvironment?.dismiss(cancel: outcome.cancel ?? false, layoutState: layoutState)
                    case .runAction(let outcome):
                        thomasEnvironment?.runActions(outcome.actions, layoutState: layoutState)
                    }
                }
            )
        }
    }

    private func handleEvents(_ event: PagerEvent) {
        AirshipLogger.debug("Processing pager event: \(event)")

        switch event {
        case .defaultSwipe(let navigationResult):
            if let from = navigationResult.fromPage {
                thomasEnvironment.pageSwiped(
                    pagerState: self.pagerState,
                    from: from,
                    to: navigationResult.toPage,
                    layoutState: layoutState
                )
            }

        case .gesture(let identifier, let reportingMetadata):
            thomasEnvironment.pageGesture(
                identifier: identifier,
                reportingMetadata: reportingMetadata,
                layoutState: layoutState
            )
        case .automated(let identifier, let reportingMetadata):
            thomasEnvironment.pageAutomated(
                identifier: identifier,
                reportingMetadata: reportingMetadata,
                layoutState: layoutState
            )
        case .accessibilityAction(_):
            /// TODO add accessibility action analytics event
            break
        }
    }

    private func reportCompleted() {
        guard isVisible, !hasReportedCompleted else { return }
        self.hasReportedCompleted = true
        self.thomasEnvironment.pagerCompleted(
            pagerState: pagerState,
            layoutState: layoutState
        )
    }

    private func reportPage(pageID: String) {
        guard
            isVisible,
            self.lastReportedPageID != pageID,
            let page = pagerState.pageItems.first(where: { $0.identifier == pageID })
        else {
            return
        }

        self.thomasEnvironment.pageViewed(
            pagerState: self.pagerState,
            pageInfo: self.pagerState.pageInfo(pageIdentifier: pageID),
            layoutState: layoutState
        )
        self.lastReportedPageID = pageID

        if isVoiceOverRunning {
            // Small delay to allow the UI to settle after navigation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
#if os(watchOS)
                // watchOS handles accessibility focus via the system pager automatically
#elseif os(macOS)
                // For macOS, notify that the layout has changed within the app
                NSAccessibility.post(
                    element: (NSApp.mainWindow ?? NSApp) as Any,
                    notification: .layoutChanged
                )
#else
                // For iOS, tvOS, and visionOS
                UIAccessibility.post(notification: .layoutChanged, argument: nil)
#endif
            }
        }

        // Run any actions set on the current page
        self.process(page.preparedOutcomes())

        // Process any automated navigation actions
        onTimer()
    }

    private func calcDragOffset(index: Int) -> CGFloat {
        var dragOffSet = self.translation
        if index <= 0 {
            dragOffSet = min(dragOffSet, 0)
        } else if index >= pagerState.pageItems.count - 1 {
            dragOffSet = max(dragOffSet, 0)
        }

        return dragOffSet
    }

    /// The legacy page track's own offset (`makeLegacyPager`'s two `.offset(x:)` calls, combined).
    /// Always <= 0: pages only ever advance forward from 0.
    private var legacyPagerContentOffset: CGFloat {
        let width = self.size?.width ?? 0
        return -(width * CGFloat(pagerState.pageIndex)) + calcDragOffset(index: pagerState.pageIndex)
    }

    private var pagerMaxTravel: CGFloat {
        Self.parallaxTravel(pageWidth: self.size?.width ?? 0, pageCount: pagerState.pageItems.count)
    }

    /// Returns how far the page track can move from the first page to the last: one page width
    /// per page after the first.
    ///
    /// A layer is oversized by `factor` times this, so counting the first page too oversizes (and
    /// zooms) it by an extra `factor` page widths and misplaces it on every page.
    ///
    /// - Parameters:
    ///   - pageWidth: The width of one page.
    ///   - pageCount: The number of pages in the track.
    /// - Returns: The track's full travel, `0` for a single page or none.
    static func parallaxTravel(pageWidth: CGFloat, pageCount: Int) -> CGFloat {
        pageWidth * CGFloat(max(0, pageCount - 1))
    }
}

extension ThomasAccessibilityAction {
    func preparedOutcomes() -> [ThomasOutcome] {
        if let outcomes = properties.outcomes { return outcomes }
        
        var result = properties.behaviors?.map(\.asOutcome) ?? []
        if let actions = properties.actions {
            let actionOutcomes = actions.enumerated().map { index, action in
                action.asOutcome(index: index)
            }
            result.append(contentsOf: actionOutcomes)
        }
        
        return result
    }
}

extension ThomasViewInfo.Pager.Gesture.GestureBehavior {
    func makeOutcomes() -> [ThomasOutcome] {
        let behaviors = behaviors?.map(\.asOutcome) ?? []
        let actions = actions?.enumerated().map { index, action in
            action.asOutcome(index: index)
        } ?? []
        
        return behaviors + actions
    }
}

extension ThomasAutomatedAction {
    func preparedOutcomes() -> [ThomasOutcome] {
        if let outcomes = outcomes { return outcomes }
        
        let behaviors = behaviors?.map(\.asOutcome) ?? []
        let actions = actions?.enumerated().map { index, action in
            action.asOutcome(index: index)
        } ?? []
        return behaviors + actions
    }
}

extension ThomasViewInfo.Pager.Item {
    func preparedOutcomes() -> [ThomasOutcome] {
        if let outcomes = displayOutcomes { return outcomes }
        
        var result: [ThomasOutcome] = stateActions?.map(\.asOutcome) ?? []
        
        if let actions = displayActions {
            result.append(actions.asOutcome())
        }
        
        return result
    }
}

@available(iOS 17.0, macOS 14.0, tvOS 17.0, watchOS 10.0, *)
extension Pager {
    // Use .viewAligned instead of .paging — .paging has a SwiftUI bug where full-screen
    // pagers with clipped images misalign pages at exactly 100% of the window width.
    private static var scrollTargetBehavior: ViewAlignedScrollTargetBehavior {
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *) {
            return .viewAligned(limitBehavior: .alwaysByOne)
        } else {
            return .viewAligned(limitBehavior: .always)
        }
    }
}

private extension View {
    /// Pins `height` as a hard limit, or leaves it open as only a floor.
    ///
    /// A single `.frame(_:)` call whose arguments vary, not two conditionally-applied modifiers
    /// -- branching the modifier would give this view a different identity per branch, so if a
    /// still-live pager's own height ever flips between fixed and auto (a placement selector
    /// swapping in a different height mode on rotation), unrelated @State like `pageHeights`
    /// would reset for no reason related to height.
    ///
    /// - Parameters:
    ///   - height: The height to apply; `nil` leaves the axis unconstrained.
    ///   - heightIsFloor: `true` lets the view grow past `height`; `false` pins it exactly.
    ///   - alignment: Alignment within the resulting frame.
    /// - Returns: This view with the height constraint applied.
    @ViewBuilder
    func airshipHeight(_ height: CGFloat?, floor heightIsFloor: Bool, alignment: Alignment) -> some View {
        self.frame(minHeight: height, maxHeight: heightIsFloor ? nil : height, alignment: alignment)
    }
}

