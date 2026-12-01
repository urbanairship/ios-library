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
    /// How far the software keyboard reaches up from the window's bottom edge.
    private var keyboardOverlap: CGFloat = 0
    private var keyboardObserver: (any NSObjectProtocol)?
    private var heightConstraint: NSLayoutConstraint?
    private var widthConstraint: NSLayoutConstraint?

    private let thomasBannerConstraints: ThomasBannerConstraints

    private var subscription: AnyCancellable?

    init(
        rootView: BannerView,
        constraints: ThomasBannerConstraints
    ) {
        self.thomasBannerConstraints = constraints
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
            if let contentPlacement {
                self?.handleBannerConstraints(contentPlacement: contentPlacement)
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
        keyboardOverlap = overlap
        guard let contentPlacement = thomasBannerConstraints.contentPlacement else { return }
        UIView.animate(withDuration: duration) {
            self.handleBannerConstraints(contentPlacement: contentPlacement)
            window.layoutIfNeeded()
        }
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

        let edgeInsets = contentPlacement.additionalEdgeInsets

        // An anchored edge attaches to the window edge when the region is the window and the edge doesn't
        // respect the safe area, else to the safe area guide; a centred axis that doesn't fill reaches neither edge, so it centres in the window.
        let safeArea = contentPlacement.safeArea
        let inWindow = safeArea.region == .window

        // A filled axis reaches both edges: anchored at its start, its length already leaves out the far edge it keeps clear of.
        let horizontal: ThomasPosition.Horizontal = safeArea.fillsWidth ? .start : contentPlacement.position.horizontal
        let vertical: ThomasPosition.Vertical = safeArea.fillsHeight ? .top : contentPlacement.position.vertical

        switch horizontal {
        case .start:
            self.leadingConstraint = self.view.leadingAnchor.constraint(
                equalTo: inWindow && safeArea.modes.leading != .respect
                    ? window.leadingAnchor
                    : window.safeAreaLayoutGuide.leadingAnchor,
                constant: edgeInsets.leading
            )
            self.leadingConstraint?.isActive = true

        case .end:
            self.trailingConstraint = self.view.trailingAnchor.constraint(
                equalTo: inWindow && safeArea.modes.trailing != .respect
                    ? window.trailingAnchor
                    : window.safeAreaLayoutGuide.trailingAnchor,
                constant: -edgeInsets.trailing
            )
            self.trailingConstraint?.isActive = true

        case .center:
            // Shift horizontal constraint by start/end margins
            // Positive leading margin shifts right, positive trailing margin shifts left
            let horizontalOffset = edgeInsets.leading - edgeInsets.trailing
            self.centerXConstraint = self.view.centerXAnchor.constraint(
                equalTo: window.centerXAnchor,
                constant: horizontalOffset
            )
            self.centerXConstraint?.isActive = true
        }

        switch vertical {
        case .top:
            self.topConstraint = self.view.topAnchor.constraint(
                equalTo: inWindow && safeArea.modes.top != .respect
                    ? window.topAnchor
                    : window.safeAreaLayoutGuide.topAnchor,
                constant: edgeInsets.top
            )
            self.topConstraint?.isActive = true

        case .bottom:
            let bottomConstraint = self.view.bottomAnchor.constraint(
                equalTo: inWindow && safeArea.modes.bottom != .respect
                    ? window.bottomAnchor
                    : window.safeAreaLayoutGuide.bottomAnchor,
                constant: -edgeInsets.bottom
            )
            if avoidsKeyboard {
                // The window's safe area leaves out the keyboard, so the anchor above gives way to this one while the keyboard is up.
                bottomConstraint.priority = .defaultHigh
                self.keyboardConstraint = self.view.bottomAnchor.constraint(
                    lessThanOrEqualTo: window.bottomAnchor,
                    constant: -(keyboardOverlap + edgeInsets.bottom)
                )
                self.keyboardConstraint?.isActive = true
            }
            bottomConstraint.isActive = true
            self.bottomConstraint = bottomConstraint

        case .center:
            // Shift vertical constraint by top/bottom margins
            let verticalOffset = edgeInsets.top - edgeInsets.bottom
            self.centerYConstraint = self.view.centerYAnchor.constraint(
                equalTo: window.centerYAnchor,
                constant: verticalOffset
            )
            self.centerYConstraint?.isActive = true
        }

        self.view.layoutIfNeeded()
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

    init(windowSize: CGSize) {
        self.windowSize = windowSize
        self.safeAreaSize = windowSize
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

