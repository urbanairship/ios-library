/* Copyright Airship and Contributors */

public import Foundation

@_spi(AirshipInternal) import AirshipBasement
@_spi(AirshipInternal) import AirshipCore

/// In-app messaging
public protocol InAppMessaging: AnyObject, Sendable {

    /// Called when the Message  is requested to be displayed.
    /// Return `true` if the message is ready to display,  `false`  otherwise.
    @MainActor
    var onIsReadyToDisplay: (@MainActor @Sendable (_ message: InAppMessage, _ scheduleID: String) -> Bool)? { get set }

    /// Theme manager
    @MainActor
    var themeManager: InAppAutomationThemeManager { get }

    /// Display interval
    @MainActor
    var displayInterval: TimeInterval { get set }

    /// Display delegate
    @MainActor
    var displayDelegate: (any InAppMessageDisplayDelegate)? { get set }

#if !os(macOS)
    /// Scene delegate
    @MainActor
    var sceneDelegate: (any InAppMessageSceneDelegate)? { get set }
#endif

    /// Sets a factory block for a custom display adapter.
    /// If the factory block returns a nil adapter, the default adapter will be used.
    ///
    /// - Parameters:
    ///     - forType: The type
    ///     - factoryBlock: The factory block
    @MainActor
    func setCustomAdapter(
        forType: CustomDisplayAdapterType,
        factoryBlock: @escaping @Sendable (DisplayAdapterArgs) -> (any CustomDisplayAdapter)?
    )

    /// Notifies In-App messages that the display conditions should be reevaluated.
    /// This should only be called when state that was used to prevent a display with  `InAppMessageDisplayDelegate` changes.
    @MainActor
    func notifyDisplayConditionsChanged()

    /// Called during schedule preparation to allow app-side logic to suppress the message before
    /// assets are fetched. Throwing causes the prepare operation to retry with backoff — catch
    /// internally to fail open instead.
    @MainActor
    var onCheckSuppression: (@Sendable (_ message: InAppMessage, _ scheduleID: String) async throws -> SuppressionResult)? { get set }

    /// Emits each time an in-app message becomes visible on screen.
    ///
    /// Emits for every message source, even when reporting is disabled on the message or analytics is disabled in
    /// the privacy manager. Only events emitted after the stream is created are received, and a consumer that falls
    /// behind drops the oldest events.
    var messageDisplayedEvents: AsyncStream<InAppMessageDisplayedEvent> { get }
}

public extension InAppMessaging {
    @MainActor
    var onCheckSuppression: (@Sendable (_ message: InAppMessage, _ scheduleID: String) async throws -> SuppressionResult)? {
        get { nil }
        set { }
    }

    var messageDisplayedEvents: AsyncStream<InAppMessageDisplayedEvent> {
        AsyncStream { $0.finish() }
    }
}


final class DefaultInAppMessaging: InAppMessaging {

    let executor: InAppMessageAutomationExecutor
    let preparer: InAppMessageAutomationPreparer
    private let displayedEvents: AirshipAsyncChannel<InAppMessageDisplayedEvent>

    private static let displayedEventsBuffer: Int = 64

    var messageDisplayedEvents: AsyncStream<InAppMessageDisplayedEvent> {
        displayedEvents.makeNonIsolatedStream(
            bufferPolicy: .bufferingNewest(Self.displayedEventsBuffer),
            transform: { $0 }
        )
    }

    @MainActor
    let themeManager: InAppAutomationThemeManager = InAppAutomationThemeManager()

    @MainActor
    var displayInterval: TimeInterval {
        get {
            return preparer.displayInterval
        }
        set {
            preparer.displayInterval = newValue
        }
    }

    @MainActor
    var onIsReadyToDisplay: (@MainActor @Sendable (InAppMessage, String) -> Bool)? {
        get {
            return executor.onIsReadyToDisplay
        }
        set {
            executor.onIsReadyToDisplay = newValue
        }
    }

    @MainActor
    weak var displayDelegate: (any InAppMessageDisplayDelegate)? {
        get {
            return executor.displayDelegate
        }
        set {
            executor.displayDelegate = newValue
        }
    }

#if !os(macOS)
    @MainActor
    weak var sceneDelegate: (any InAppMessageSceneDelegate)? {
        get {
            return executor.sceneDelegate
        }
        set {
            executor.sceneDelegate = newValue
        }
    }
#endif

    @MainActor
    func setAdapterFactoryBlock(
        forType type: CustomDisplayAdapterType,
        factoryBlock: @escaping @Sendable (InAppMessage, any AirshipCachedAssetsProtocol) -> (any CustomDisplayAdapter)?
    ) {
        self.setCustomAdapter(forType: type) { args in
            factoryBlock(args.message, args.assets)
        }
    }

    @MainActor
    func setCustomAdapter(
        forType type: CustomDisplayAdapterType,
        factoryBlock: @escaping @Sendable (DisplayAdapterArgs) -> (any CustomDisplayAdapter)?
    ) {
        self.preparer.setAdapterFactoryBlock(forType: type, factoryBlock: factoryBlock)
    }

    @MainActor
    init(
        executor: InAppMessageAutomationExecutor,
        preparer: InAppMessageAutomationPreparer,
        displayedEvents: AirshipAsyncChannel<InAppMessageDisplayedEvent>
    ) {
        self.executor = executor
        self.preparer = preparer
        self.displayedEvents = displayedEvents
    }

    @MainActor
    func notifyDisplayConditionsChanged() {
        executor.notifyDisplayConditionsChanged()
    }

    @MainActor
    var onCheckSuppression: (@Sendable (_ message: InAppMessage, _ scheduleID: String) async throws -> SuppressionResult)? {
        get { preparer.onCheckSuppression }
        set { preparer.onCheckSuppression = newValue }
    }
}
