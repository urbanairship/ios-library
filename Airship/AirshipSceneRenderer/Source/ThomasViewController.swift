/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
import Combine

#if !os(watchOS) && !os(macOS)

class ThomasViewController<Content> : UIHostingController<Content> where Content : View {

    var onDismiss: (() -> Void)?
    private var scrollViewsUpdated: Bool = false

    override init(rootView: Content) {
        super.init(rootView: rootView)
        self.view.backgroundColor = .clear
    }

    @objc
    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.onDismiss?()
    }

#if !os(tvOS)
    /// Just to be explicit about what we expect from these view controllers. Layouts never lock
    /// orientation, so they rotate and resize with whatever the scene does.
    ///
    /// `lock_orientation` used to be honored here, but this mask reorients the whole *scene*, which
    /// the Airship window shares with the host app, and the host's content does not necessarily
    /// follow it -- leaving the app underneath visibly broken rather than merely rotated. iOS 27
    /// reduces the mask to a preference it ignores in resizable environments anyway, leaving no
    /// version of it worth keeping.
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return .all
    }
#endif

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !scrollViewsUpdated {
            updateScrollViews(view: self.view)
            scrollViewsUpdated = true
        }
    }

    override func accessibilityPerformEscape() -> Bool {
        self.onDismiss?()
        return true
    }

    func updateScrollViews(view: UIView) {
        view.subviews.forEach { subView in
            if let subView = subView as? UIScrollView {
                if (subView.bounces) {
                    subView.bounces = false
#if os(tvOS)
                    subView.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
#endif
                }
            }

            updateScrollViews(view: subView)
        }
    }
}


final class ThomasBannerViewController: ThomasViewController<BannerView> {
    private var centerXConstraint: NSLayoutConstraint?
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var centerYConstraint: NSLayoutConstraint?
    private var topConstraint: NSLayoutConstraint?
    private var bottomConstraint: NSLayoutConstraint?
    private var keyboardConstraint: NSLayoutConstraint?
    /// Keeps each respected edge out of the window's safe area insets, in the window region.
    private var safeAreaFloorConstraints: [NSLayoutConstraint] = []
    /// How far the software keyboard reaches up from the window's bottom edge.
    private var keyboardOverlap: CGFloat = 0
    /// When the keyboard's current animation ends; a content resize before then animates to end with it.
    private var keyboardAnimationEnd: Date = .distantPast
    private var keyboardObserver: (any NSObjectProtocol)?
    private var heightConstraint: NSLayoutConstraint?
    private var widthConstraint: NSLayoutConstraint?

    private let thomasBannerConstraints: ThomasBannerConstraints
    private let keyboardTracker: ThomasKeyboardTracker

    private var subscription: AnyCancellable?

    init(
        rootView: BannerView,
        constraints: ThomasBannerConstraints,
        keyboardTracker: ThomasKeyboardTracker = .shared
    ) {
        self.thomasBannerConstraints = constraints
        self.keyboardTracker = keyboardTracker
        super.init(rootView: rootView)
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        createBannerConstraints()

        if UIAccessibility.isVoiceOverRunning {
            DispatchQueue.main.asyncAfter(deadline: .now() + BannerView.animationInOutDuration) {
                UIAccessibility.post(notification: .screenChanged, argument: self)
            }
        }

#if !os(tvOS)
        // A keyboard that is already up reports nothing more until it moves.
        if let window = view.window, let keyboard = keyboardTracker.frame {
            updateKeyboardOverlap(keyboardIntrusion(of: keyboard, in: window))
        }
        keyboardObserver = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double
            MainActor.assumeIsolated {
                self?.keyboardFrameWillChange(to: frame, duration: duration ?? 0)
            }
        }
#endif

        subscription = thomasBannerConstraints.$contentPlacement.sink { [weak self] contentPlacement in
            guard let self, let contentPlacement else { return }
            // Content that resized because the keyboard covered its inset follows the keyboard instead of jumping.
            let keyboardAnimationRemaining = self.keyboardAnimationEnd.timeIntervalSinceNow
            guard keyboardAnimationRemaining > 0, let window = self.view.window else {
                self.handleBannerConstraints(contentPlacement: contentPlacement)
                return
            }
            UIView.animate(withDuration: keyboardAnimationRemaining) {
                self.handleBannerConstraints(contentPlacement: contentPlacement)
                window.layoutIfNeeded()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        self.thomasBannerConstraints.updateWindowSize(
            self.view.window?.frame.size,
            safeAreaSize: self.view.window?.safeAreaLayoutGuide.layoutFrame.size,
            safeAreaInsets: self.view.window.map { window in
                EdgeInsets(
                    top: window.safeAreaInsets.top,
                    leading: window.safeAreaInsets.left,
                    bottom: window.safeAreaInsets.bottom,
                    trailing: window.safeAreaInsets.right
                )
            }
        )

    }

    override func viewWillDisappear(_ animated: Bool) {
        subscription?.cancel()
        keyboardObserver.map(NotificationCenter.default.removeObserver)
        keyboardObserver = nil
        super.viewWillDisappear(animated)
    }

    func createBannerConstraints() {
        self.view.translatesAutoresizingMaskIntoConstraints = false

        if self.view.window != nil {
            // Positioning constraints are created per placement in
            // handleBannerConstraints once the content placement is known.
            heightConstraint = self.view.heightAnchor.constraint(
                equalToConstant: thomasBannerConstraints.windowSize.height
            )
            widthConstraint = self.view.widthAnchor.constraint(
                equalToConstant: thomasBannerConstraints.windowSize.width
            )
        }
    }

    private var avoidsKeyboard: Bool {
#if os(tvOS)
        false
#else
        rootView.presentation.ios?.keyboardAvoidance != .overTheTop
#endif
    }

    /// Re-anchors a bottom banner above the keyboard's new frame, given in screen coordinates.
    ///
    /// - Parameters:
    ///   - frame: The keyboard's end frame, or nil when the notification carries none.
    ///   - duration: The keyboard's animation duration, in seconds.
    private func keyboardFrameWillChange(to frame: CGRect?, duration: Double) {
        guard let window = self.view.window else { return }
        let overlap = frame.map { keyboardIntrusion(of: $0, in: window) } ?? 0
        guard overlap != keyboardOverlap else { return }
        keyboardAnimationEnd = Date(timeIntervalSinceNow: duration)
        updateKeyboardOverlap(overlap)
        guard let contentPlacement = thomasBannerConstraints.contentPlacement else { return }
        UIView.animate(withDuration: duration) {
            self.handleBannerConstraints(contentPlacement: contentPlacement)
            window.layoutIfNeeded()
        }
    }

    /// Records how far the keyboard reaches into the window, and tells the banner's content when the banner sits on it.
    ///
    /// - Parameter overlap: The keyboard's reach up from the window's bottom edge, in points.
    private func updateKeyboardOverlap(_ overlap: CGFloat) {
        keyboardOverlap = overlap
        thomasBannerConstraints.updateKeyboardOverlap(avoidsKeyboard ? overlap : 0)
    }

    /// How far a keyboard frame given in screen coordinates reaches up from the window's bottom edge.
    ///
    /// - Parameters:
    ///   - keyboard: The keyboard's end frame, in screen coordinates.
    ///   - window: The window the banner is shown in.
    /// - Returns: The overlap in points, `0` when the keyboard doesn't intersect the window.
    private func keyboardIntrusion(of keyboard: CGRect, in window: UIWindow) -> CGFloat {
#if os(visionOS)
        // visionOS windows have no screen to convert from, and no keyboard docked to them.
        return 0
#else
        let inWindow = window.convert(keyboard, from: window.screen.coordinateSpace)
        return inWindow.intersects(window.bounds) ? max(0, window.bounds.maxY - inWindow.minY) : 0
#endif
    }

    private func handleBannerConstraints(contentPlacement: ContentPlacement) {
        // Ensure view is still in window hierarchy before updating constraints
        guard let window = self.view.window else { return }

        // Use content size directly - margins will be handled by positioning
        self.heightConstraint?.isActive = true
        self.widthConstraint?.isActive = true
        self.widthConstraint?.constant = contentPlacement.width
        self.heightConstraint?.constant = contentPlacement.height

        // Deactivate old constraints before creating new ones
        self.centerXConstraint?.isActive = false
        self.leadingConstraint?.isActive = false
        self.trailingConstraint?.isActive = false
        self.centerYConstraint?.isActive = false
        self.topConstraint?.isActive = false
        self.bottomConstraint?.isActive = false
        self.keyboardConstraint?.isActive = false
        NSLayoutConstraint.deactivate(self.safeAreaFloorConstraints)
        self.safeAreaFloorConstraints = []

        let edgeInsets = contentPlacement.additionalEdgeInsets

        // In the window region an anchored edge sits its margin in from the window edge, and a respected one at least its inset in;
        // in the safe area region it sits its margin in from the safe area. A centred axis that doesn't fill centres in the window.
        let safeArea = contentPlacement.safeArea

        // A filled axis reaches both edges: anchored at its start, its length already leaves out the far edge it keeps clear of.
        let horizontal: ThomasPosition.Horizontal = safeArea.fillsWidth ? .start : contentPlacement.position.horizontal
        let vertical: ThomasPosition.Vertical = safeArea.fillsHeight ? .top : contentPlacement.position.vertical

        switch horizontal {
        case .start:
            self.leadingConstraint = activateEdge(
                self.view.leadingAnchor,
                window: window.leadingAnchor,
                safeArea: window.safeAreaLayoutGuide.leadingAnchor,
                side: .start,
                margin: edgeInsets.leading,
                mode: safeArea.modes.leading,
                region: safeArea.region
            )

        case .end:
            self.trailingConstraint = activateEdge(
                self.view.trailingAnchor,
                window: window.trailingAnchor,
                safeArea: window.safeAreaLayoutGuide.trailingAnchor,
                side: .end,
                margin: edgeInsets.trailing,
                mode: safeArea.modes.trailing,
                region: safeArea.region
            )

        case .center:
            // Centred between the margins; centerXAnchor is physical, so the leading side flips in right-to-left.
            let direction: CGFloat = self.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
            let horizontalOffset = direction * (edgeInsets.leading - edgeInsets.trailing) / 2
            self.centerXConstraint = self.view.centerXAnchor.constraint(
                equalTo: window.centerXAnchor,
                constant: horizontalOffset
            )
            self.centerXConstraint?.isActive = true
        }

        switch vertical {
        case .top:
            self.topConstraint = activateEdge(
                self.view.topAnchor,
                window: window.topAnchor,
                safeArea: window.safeAreaLayoutGuide.topAnchor,
                side: .start,
                margin: edgeInsets.top,
                mode: safeArea.modes.top,
                region: safeArea.region
            )

        case .bottom:
            // The window's safe area leaves out the keyboard, so the bottom edge gives way to this one while the keyboard is up.
            if avoidsKeyboard {
                self.keyboardConstraint = self.view.bottomAnchor.constraint(
                    lessThanOrEqualTo: window.bottomAnchor,
                    constant: -(keyboardOverlap + edgeInsets.bottom)
                )
                self.keyboardConstraint?.isActive = true
            }
            self.bottomConstraint = activateEdge(
                self.view.bottomAnchor,
                window: window.bottomAnchor,
                safeArea: window.safeAreaLayoutGuide.bottomAnchor,
                side: .end,
                margin: edgeInsets.bottom,
                mode: safeArea.modes.bottom,
                region: safeArea.region,
                priority: avoidsKeyboard ? .defaultHigh : .required
            )

        case .center:
            // Centred between the margins.
            let verticalOffset = (edgeInsets.top - edgeInsets.bottom) / 2
            self.centerYConstraint = self.view.centerYAnchor.constraint(
                equalTo: window.centerYAnchor,
                constant: verticalOffset
            )
            self.centerYConstraint?.isActive = true
        }

        self.view.layoutIfNeeded()
    }

    /// Which end of its axis a banner edge is on.
    private enum EdgeSide {
        /// The leading or top edge.
        case start
        /// The trailing or bottom edge.
        case end
    }

    /// Activates the constraints that place one of the banner's edges `margin` in from its region's edge, and returns the one that sets the margin.
    ///
    /// In the window region an edge that respects the safe area sits at the larger of its margin and the
    /// window's inset, so the margin counts toward the inset: with a 50pt inset a 10pt margin puts the edge
    /// at 50, and a 60pt margin at 60. That edge also gets a required floor at the safe area, kept in
    /// `safeAreaFloorConstraints`. In the safe area region the margin is measured from the safe area.
    ///
    /// - Parameters:
    ///   - edge: The banner view's edge anchor.
    ///   - window: The window's matching edge anchor.
    ///   - safeArea: The window safe area guide's matching edge anchor.
    ///   - side: Which end of its axis the edge is on.
    ///   - margin: The placement's margin on that edge.
    ///   - mode: The edge's resolved safe-area mode.
    ///   - region: The placement's region.
    ///   - priority: The highest priority the margin constraint may take; an edge with a floor never goes above `.defaultHigh`.
    /// - Returns: The active constraint that places the edge at its margin.
    private func activateEdge<Axis: AnyObject>(
        _ edge: NSLayoutAnchor<Axis>,
        window: NSLayoutAnchor<Axis>,
        safeArea: NSLayoutAnchor<Axis>,
        side: EdgeSide,
        margin: CGFloat,
        mode: ThomasSafeAreaInsets.Mode,
        region: ThomasPlacementSafeArea.Region,
        priority: UILayoutPriority = .required
    ) -> NSLayoutConstraint {
        let inward: CGFloat = side == .end ? -1 : 1
        let inWindow = region == .window
        let constraint = edge.constraint(equalTo: inWindow ? window : safeArea, constant: inward * margin)
        constraint.priority = priority
        if inWindow, mode == .respect {
            constraint.priority = min(priority, .defaultHigh)
            let floor = side == .end
                ? edge.constraint(lessThanOrEqualTo: safeArea)
                : edge.constraint(greaterThanOrEqualTo: safeArea)
            floor.isActive = true
            safeAreaFloorConstraints.append(floor)
        }
        constraint.isActive = true
        return constraint
    }
}

/// Remembers the software keyboard's last reported frame, so a banner shown while the keyboard is already up can sit on it.
///
/// The keyboard reports its frame only when it moves, so one raised before `start()` stays unknown until it next moves.
/// - Note: For internal use only. :nodoc:
@MainActor
@_spi(AirshipInternal)
public final class ThomasKeyboardTracker {
    public static let shared = ThomasKeyboardTracker()

    /// The keyboard's last end frame, in screen coordinates, or nil while it is hidden or before it has reported one.
    private(set) var frame: CGRect?
    /// Removed in `deinit`, which runs nonisolated; only written on the main actor.
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Starts listening for keyboard frame changes. Calling it again does nothing.
    public func start() {
#if !os(tvOS)
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                MainActor.assumeIsolated {
                    self?.frame = frame
                }
            },
            // A hidden keyboard's off-screen frame is in the old orientation's coordinates, and nothing reports a
            // new one on rotation, so kept it would read as a keyboard over the rotated screen.
            center.addObserver(
                forName: UIResponder.keyboardDidHideNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.frame = nil
                }
            },
        ]
#endif
    }
}

final class ThomasModalViewController : ThomasViewController<ModalView> {

    override init(rootView: ModalView) {
        super.init(rootView: rootView)
        self.modalPresentationStyle = .currentContext
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

#if os(tvOS)
    // The modal is its own key window, so an unhandled Back press would send the user to the Home screen.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard !presses.contains(where: { $0.type == .menu }) else { return }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.contains(where: { $0.type == .menu }) else {
            super.pressesEnded(presses, with: event)
            return
        }
        rootView.thomasEnvironment.dismiss()
    }
#endif
}

#elseif os(macOS)

@available(iOS 13.0.0, tvOS 13.0, *)
class ThomasViewController<Content> : NSHostingController<Content> where Content : View {

    var onDismiss: (() -> Void)?
    private var scrollViewsUpdated: Bool = false

    override init(rootView: Content) {
        super.init(rootView: rootView)
        self.view.layer?.backgroundColor = NSColor.clear.cgColor
    }

    @objc
    required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }


    override func viewWillDisappear() {
        super.viewWillDisappear()
        self.onDismiss?()
    }

}


final class ThomasBannerViewController: ThomasViewController<BannerView> {
    private var centerXConstraint: NSLayoutConstraint?
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var centerYConstraint: NSLayoutConstraint?
    private var topConstraint: NSLayoutConstraint?
    private var bottomConstraint: NSLayoutConstraint?
    private var heightConstraint: NSLayoutConstraint?
    private var widthConstraint: NSLayoutConstraint?

    private let thomasBannerConstraints: ThomasBannerConstraints

    private let position: ThomasEdgePosition?

    private var subscription: AnyCancellable?

    init(rootView: BannerView,
        position: ThomasEdgePosition,
        constraints: ThomasBannerConstraints
    ) {
        self.thomasBannerConstraints = constraints

        self.position = position
        super.init(rootView: rootView)
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear() {
        super.viewDidAppear()

        createBannerConstraints()
        handleBannerConstraints(size: self.thomasBannerConstraints.windowSize)

        let isVoiceOverRunning = AXIsProcessTrusted()
        if isVoiceOverRunning {
            DispatchQueue.main.asyncAfter(deadline: .now() + BannerView.animationInOutDuration) {
                NSAccessibility.post(element: self, notification: .layoutChanged)
            }
        }

        subscription = thomasBannerConstraints.$windowSize.sink { [weak self] size in
            self?.handleBannerConstraints(size: size)
        }
    }

    override func viewWillDisappear() {
        subscription?.cancel()
        super.viewWillDisappear()
    }

    func createBannerConstraints() {
        self.view.translatesAutoresizingMaskIntoConstraints = false
        if let contentView = self.view.window?.contentView {
            centerXConstraint = self.view.centerXAnchor.constraint(equalTo: contentView.centerXAnchor)
            leadingConstraint = self.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
            trailingConstraint = self.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
            centerYConstraint = self.view.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
            topConstraint = self.view.topAnchor.constraint(equalTo: contentView.topAnchor)
            bottomConstraint = self.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)

            heightConstraint = self.view.heightAnchor.constraint(equalToConstant: self.thomasBannerConstraints.windowSize.height)
            widthConstraint = self.view.widthAnchor.constraint(equalToConstant: self.thomasBannerConstraints.windowSize.width)
        }
    }

    func handleBannerConstraints(size: CGSize) {
        // Ensure view is still in window hierarchy before updating constraints
        guard self.view.window != nil else { return }

        self.heightConstraint?.isActive = true
        self.widthConstraint?.isActive = true
        self.widthConstraint?.constant = size.width

        switch self.position?.horizontal {
        case .start:
            self.leadingConstraint?.isActive = true
            self.trailingConstraint?.isActive = false
            self.centerXConstraint?.isActive = false

        case .end:
            self.leadingConstraint?.isActive = false
            self.trailingConstraint?.isActive = true
            self.centerXConstraint?.isActive = false

        default:
            self.leadingConstraint?.isActive = false
            self.trailingConstraint?.isActive = false
            self.centerXConstraint?.isActive = true
        }

        switch self.position?.vertical {
        case .top:
            self.topConstraint?.isActive = true
            self.bottomConstraint?.isActive = false
            self.centerYConstraint?.isActive = false
            self.heightConstraint?.constant = size.height + self.view.safeAreaInsets.top

        case .center:
            self.topConstraint?.isActive = false
            self.bottomConstraint?.isActive = false
            self.centerYConstraint?.isActive = true
            self.heightConstraint?.constant = size.height

        default:
            self.topConstraint?.isActive = false
            self.bottomConstraint?.isActive = true
            self.centerYConstraint?.isActive = false
            self.heightConstraint?.constant = size.height + self.view.safeAreaInsets.bottom
        }

        self.view.layoutSubtreeIfNeeded()
    }
}

final class ThomasModalViewController : ThomasViewController<ModalView> {

    override init(rootView: ModalView) {
        super.init(rootView: rootView)
    }

    @objc required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}


#endif

@MainActor
final class ThomasBannerConstraints: ObservableObject {
    @Published
    fileprivate var contentPlacement: ContentPlacement?

    @Published
    private(set) var windowSize: CGSize

    /// The window's safe area size, which a banner sized relative to the safe area takes its percentages of.
    @Published
    private(set) var safeAreaSize: CGSize

    /// The window's safe area insets, in left-to-right terms.
    @Published
    private(set) var windowSafeAreaInsets: EdgeInsets = EdgeInsets()

    /// How far the keyboard a bottom banner sits on reaches up from the window's bottom edge; zero when the banner lets it slide over the top.
    @Published
    private(set) var keyboardOverlap: CGFloat = 0

    init(windowSize: CGSize) {
        self.windowSize = windowSize
        self.safeAreaSize = windowSize
    }

    func updateKeyboardOverlap(_ overlap: CGFloat) {
        if self.keyboardOverlap != overlap {
            self.keyboardOverlap = overlap
        }
    }

    func updateContentSize(
        _ size: CGSize,
        constraints: ViewConstraints,
        placement: ThomasPresentationInfo.Banner.Placement
    ) {
        let width = if let width = constraints.width {
            width
        } else {
            size.width
        }

        let height = if let height = constraints.height {
            height
        } else {
            size.height
        }

        let additionalEdgeInsets = EdgeInsets(
            top: placement.margin?.top ?? 0,
            leading: placement.margin?.start ?? 0,
            bottom: placement.margin?.bottom ?? 0,
            trailing: placement.margin?.end ?? 0
        )

        let contentPlacement = ContentPlacement(
            position: placement.position,
            additionalEdgeInsets: additionalEdgeInsets,
            width: width,
            height: height,
            safeArea: placement.safeArea
        )

        if self.contentPlacement != contentPlacement {
            self.contentPlacement = contentPlacement
        }
    }

    func updateWindowSize(_ size: CGSize?, safeAreaSize: CGSize? = nil, safeAreaInsets: EdgeInsets? = nil) {
        if self.windowSafeAreaInsets != safeAreaInsets, let safeAreaInsets {
            self.windowSafeAreaInsets = safeAreaInsets
        }
        if self.windowSize != size, let size {
            self.windowSize = size
        }
        if self.safeAreaSize != safeAreaSize, let safeAreaSize {
            self.safeAreaSize = safeAreaSize
        }
    }
}

fileprivate struct ContentPlacement: Sendable, Equatable {
    fileprivate let position: ThomasEdgePosition
    fileprivate let additionalEdgeInsets: EdgeInsets
    fileprivate let width: Double
    fileprivate let height: Double
    fileprivate let safeArea: ThomasPlacementSafeArea
}

