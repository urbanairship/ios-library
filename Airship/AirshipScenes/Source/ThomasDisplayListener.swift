/* Copyright Airship and Contributors */

import Foundation
@_spi(AirshipInternal) import AirshipBasement
@_spi(AirshipInternal) import AirshipCore
@_spi(AirshipInternal) public import AirshipSceneRenderer

@MainActor
@_spi(AirshipInternal)
public final class ThomasDisplayListener: ThomasDelegate {
    
    /// - Note: For internal use only. :nodoc:
    public enum DisplayResult: Sendable, Equatable {
        case cancel
        case finished
        /// Dismissed without ever becoming visible, e.g. pending embedded content
        /// a custom style dismissed without showing. `cancel` is the dismissal's
        /// own cancel flag.
        case dropped(cancel: Bool)
    }

    private let analytics: any ThomasLayoutMessageAnalyticsProtocol
    private var onDismiss: (@MainActor @Sendable (DisplayResult) -> Void)?
    private var wasVisible: Bool = false

    public init(
        analytics: any ThomasLayoutMessageAnalyticsProtocol,
        onDismiss: @escaping @MainActor @Sendable (DisplayResult) -> Void
    ) {
        self.analytics = analytics
        self.onDismiss = onDismiss
    }

    public func onVisibilityChanged(isVisible: Bool, isForegrounded: Bool) {
        if isVisible {
            wasVisible = true
        }
        if isVisible, isForegrounded {
            analytics.recordEvent(ThomasLayoutDisplayEvent(), layoutContext: nil)
        }
    }

    public func onReportingEvent(_ event: ThomasReportingEvent) {
        switch(event) {
        case .buttonTap(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutButtonTapEvent(data: event),
                layoutContext: layoutContext
            )
        case .formDisplay(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutFormDisplayEvent(data: event),
                layoutContext: layoutContext
            )
        case .formResult(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutFormResultEvent(data: event),
                layoutContext: layoutContext
            )
        case .gesture(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutGestureEvent(data: event),
                layoutContext: layoutContext
            )
        case .pageAction(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutPageActionEvent(data: event),
                layoutContext: layoutContext
            )
        case .pagerCompleted(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutPagerCompletedEvent(data: event),
                layoutContext: layoutContext
            )
        case .pageSwipe(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutPageSwipeEvent(data: event),
                layoutContext: layoutContext
            )
        case .pageView(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutPageViewEvent(data: event),
                layoutContext: layoutContext
            )
        case .pagerSummary(let event, let layoutContext):
            analytics.recordEvent(
                ThomasLayoutPagerSummaryEvent(data: event),
                layoutContext: layoutContext
            )
        case .dismiss(let event, let displayTime, let layoutContext):
            switch(event) {
            case .buttonTapped(identifier: let identifier, description: let description):
                analytics.recordEvent(
                    ThomasLayoutResolutionEvent.buttonTap(
                        identifier: identifier,
                        description: description,
                        displayTime: displayTime
                    ),
                    layoutContext: layoutContext
                )
            case .timedOut:
                analytics.recordEvent(
                    ThomasLayoutResolutionEvent.timedOut(displayTime: displayTime),
                    layoutContext: layoutContext
                )
            case .userDismissed:
                analytics.recordEvent(
                    ThomasLayoutResolutionEvent.userDismissed(displayTime: displayTime),
                    layoutContext: layoutContext
                )
            @unknown default:
                AirshipLogger.error("Unhandled dismiss type event \(event)")
                analytics.recordEvent(
                    ThomasLayoutResolutionEvent.userDismissed(displayTime: displayTime),
                    layoutContext: layoutContext
                )
            }


        @unknown default: AirshipLogger.error("Unhandled Native reporting event \(event)")
        }
    }

    public func onDismissed(cancel: Bool) {
        let result: DisplayResult = if !wasVisible {
            .dropped(cancel: cancel)
        } else {
            cancel ? .cancel : .finished
        }
        self.onDismiss?(result)
        self.onDismiss = nil
    }
}

