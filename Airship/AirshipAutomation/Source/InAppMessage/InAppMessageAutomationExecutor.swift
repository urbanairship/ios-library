/* Copyright Airship and Contributors */

import Foundation
@_spi(AirshipInternal) import AirshipBasement

@_spi(AirshipInternal) import AirshipCore
@_spi(AirshipInternal) import AirshipScenes

final class InAppMessageAutomationExecutor: AutomationExecutorDelegate {
    typealias ExecutionData = PreparedInAppMessageData

    private let delegates: Delegates = Delegates()
    private let assetManager: any AssetCacheManagerProtocol
    private let analyticsFactory: any InAppMessageAnalyticsFactoryProtocol
    private let scheduleConditionsChangedNotifier: ScheduleConditionsChangedNotifier
    private let ledger: any AutomationLedgerProtocol
    private let appStateTracker: any AppStateTrackerProtocol

    /// Injected at module load so the view-testing `displayTest` path can build a layout
    /// adapter without resolving the AI manager from the shared `Airship` instance.
    /// `nil` when no on-device model is available.
    private let aiManager: (any AirshipAI.InternalManager)?

#if os(macOS)
    @MainActor
    init(
        assetManager: any AssetCacheManagerProtocol,
        analyticsFactory: any InAppMessageAnalyticsFactoryProtocol,
        scheduleConditionsChangedNotifier: ScheduleConditionsChangedNotifier,
        aiManager: (any AirshipAI.InternalManager)? = nil,
        ledger: any AutomationLedgerProtocol,
        appStateTracker: (any AppStateTrackerProtocol)? = nil
    ) {
        self.assetManager = assetManager
        self.analyticsFactory = analyticsFactory
        self.scheduleConditionsChangedNotifier = scheduleConditionsChangedNotifier
        self.aiManager = aiManager
        self.ledger = ledger
        self.appStateTracker = appStateTracker ?? AppStateTracker.shared
    }
#else
    private let sceneManager: any InAppMessageSceneManagerProtocol


    @MainActor
    weak var sceneDelegate: (any InAppMessageSceneDelegate)? {
        get {
            return sceneManager.delegate
        }
        set {
            sceneManager.delegate = newValue
        }
    }

    @MainActor
    init(
        sceneManager: any InAppMessageSceneManagerProtocol,
        assetManager: any AssetCacheManagerProtocol,
        analyticsFactory: any InAppMessageAnalyticsFactoryProtocol,
        scheduleConditionsChangedNotifier: ScheduleConditionsChangedNotifier,
        aiManager: (any AirshipAI.InternalManager)? = nil,
        ledger: any AutomationLedgerProtocol,
        appStateTracker: (any AppStateTrackerProtocol)? = nil
    ) {
        self.sceneManager = sceneManager
        self.assetManager = assetManager
        self.analyticsFactory = analyticsFactory
        self.scheduleConditionsChangedNotifier = scheduleConditionsChangedNotifier
        self.aiManager = aiManager
        self.ledger = ledger
        self.appStateTracker = appStateTracker ?? AppStateTracker.shared
    }
#endif

    @MainActor
    weak var displayDelegate: (any InAppMessageDisplayDelegate)? {
        get {
            return delegates.displayDelegate
        }
        set {
            delegates.displayDelegate = newValue
        }
    }

    @MainActor
    var onIsReadyToDisplay: (@MainActor @Sendable (InAppMessage, String) -> Bool)? {
        get {
            return delegates.onIsReadyToDisplay
        }
        set {
            delegates.onIsReadyToDisplay = newValue
        }
    }
    



    func isReady(
        data: PreparedInAppMessageData,
        preparedScheduleInfo: PreparedScheduleInfo
    ) -> ScheduleReadyResult {

        guard data.displayAdapter.isReady else {
            AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) display adapter not ready")
            Task { [scheduleConditionsChangedNotifier] in
                await data.displayAdapter.waitForReady()
                scheduleConditionsChangedNotifier.notify()
            }
            return .notReady
        }

        if preparedScheduleInfo.resolvedToVariantNoMessage {
            // Skips the display slot, but waits for the app to be active like a display would.
            guard self.appStateTracker.state == .active else {
                AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) app not active")
                Task { @MainActor [appStateTracker, scheduleConditionsChangedNotifier] in
                    // `stateUpdates` starts with the current state; `waitForActive` would miss an activation that lands first.
                    for await state in appStateTracker.stateUpdates {
                        if state == .active { break }
                    }
                    scheduleConditionsChangedNotifier.notify()
                }
                return .notReady
            }
        } else {
            guard data.displayCoordinator.isReady else {
                AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) display coordinator not ready")
                Task { [scheduleConditionsChangedNotifier] in
                    await data.displayCoordinator.waitForReady()
                    scheduleConditionsChangedNotifier.notify()
                }
                return .notReady
            }
        }

        var isReady: Bool?
        if let onDisplay = self.onIsReadyToDisplay {
            isReady = onDisplay(
                data.message,
                preparedScheduleInfo.scheduleID
            )
        } else if let displayDelegate = self.displayDelegate {
            isReady = displayDelegate.isMessageReadyToDisplay(
                data.message,
                scheduleID: preparedScheduleInfo.scheduleID
            )
        }
        
        guard isReady != false else {
            AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) InAppMessageDisplayDelegate not ready")
            return .notReady
        }

        return .ready
    }

    /// Displays a message directly for view-testing, bypassing the automation pipeline.
    /// Reuses the same scene plumbing as the normal execute path and the AI manager
    /// injected at module load, so nothing is resolved from the shared `Airship` instance.
    ///
    /// - Parameters:
    ///   - imageProviderOverride: consulted for any image URL the message's own (empty, for
    ///     view-testing) assets don't already have an answer for. A host can use this to fake
    ///     image loads deterministically, without it ever reaching real assets.
    ///   - animationsEnabled: whether the message's presentation transitions animate. A host
    ///     sets this to `false` to make a screenshot flow deterministic without waiting out a
    ///     real fade.
    ///   - randomSeed: seeds every `randomize_children` order, so a screenshot flow gets the same
    ///     orders on every run and every platform. `nil` draws one per display.
    @MainActor
    func displayTest(
        message: InAppMessage,
        imageProviderOverride: (@Sendable (URL) -> AirshipImageData?)? = nil,
        animationsEnabled: Bool = true,
        randomSeed: String? = nil
    ) async throws {
        let adapter = try AirshipLayoutDisplayAdapter(
            message: message,
            priority: 0,
            assets: EmptyAirshipCachedAssets(),
            aiManager: self.aiManager,
            imageProviderOverride: imageProviderOverride,
            animationsEnabled: animationsEnabled,
            randomSeed: randomSeed
        )

#if os(macOS)
        let displayTarget = AirshipDisplayTarget()
#else
        let displayTarget = AirshipDisplayTarget {
            try self.sceneManager.scene(forMessage: message).scene
        }
#endif

        _ = try await adapter.display(
            displayTarget: displayTarget,
            analytics: LoggingInAppMessageAnalytics()
        )
    }

    @MainActor
    func execute(
        data: PreparedInAppMessageData,
        preparedScheduleInfo: PreparedScheduleInfo
    ) async throws -> ScheduleExecuteResult {
        guard preparedScheduleInfo.additionalAudienceCheckResult else {
            AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) missed additional audience check")
            data.analytics.recordEvent(
                ThomasLayoutResolutionEvent.audienceExcluded(),
                layoutContext: nil
            )
            // Spends the schedule's limit, same as a penalized audience miss.
            await self.recordLedgerExecution(preparedScheduleInfo, result: .audienceMiss)
            return .finished
        }

#if os(macOS)
        let displayTarget = AirshipDisplayTarget()
#else
        let displayTarget = AirshipDisplayTarget {
            try self.sceneManager.scene(forMessage: data.message).scene
        }
#endif


        // Display
        self.delegates.displayDelegate?.messageWillDisplay(
             data.message,
             scheduleID: preparedScheduleInfo.scheduleID
        )
        if !preparedScheduleInfo.resolvedToVariantNoMessage {
            data.displayCoordinator.messageWillDisplay(data.message)
        }

        var result: ScheduleExecuteResult = .finished
        
        let experimentResult = preparedScheduleInfo.experimentResult
        if let experimentResult = experimentResult, experimentResult.isMatch {
            AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) part of experiment")
            data.analytics.recordEvent(
                ThomasLayoutResolutionEvent.control(experimentResult: experimentResult),
                layoutContext: nil
            )
            await self.recordLedgerExecution(preparedScheduleInfo, result: .holdout)
        } else if let variantResult = preparedScheduleInfo.variantAudienceResult, variantResult.outcome.isDisplaySkipped {
            switch variantResult.outcome {
            case .holdout:
                AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) resolved to variant holdout")
                data.analytics.recordEvent(
                    ThomasLayoutResolutionEvent.variantControl(),
                    layoutContext: nil
                )
                await self.recordLedgerExecution(preparedScheduleInfo, result: .variantControl)
            case .variantMiss:
                AirshipLogger.info("Schedule \(preparedScheduleInfo.scheduleID) resolved to a sibling variant")
                data.analytics.recordEvent(
                    ThomasLayoutResolutionEvent.variantMiss(),
                    layoutContext: nil
                )
                await self.recordLedgerExecution(preparedScheduleInfo, result: .variantMiss)
            case .matched:
                break // Unreachable: filtered by `isDisplaySkipped` above.
            }
        } else {
            do {
                AirshipLogger.info("Displaying message \(preparedScheduleInfo.scheduleID)")

                let displayResult = try await data.displayAdapter.display(displayTarget: displayTarget, analytics: data.analytics)
                switch (displayResult) {
                case .cancel, .dropped(cancel: true):
                    result = .cancel
                case .finished, .dropped(cancel: false):
                    result = .finished
                }

                // Nobody saw a dropped message, so it spends no limit and runs no actions.
                if case .dropped = displayResult {
                    AirshipLogger.info("Display dropped \(preparedScheduleInfo.scheduleID)")
                } else {
                    await self.recordLedgerExecution(preparedScheduleInfo, result: .succeeded)

                    if let actions = data.message.actions  {
                        data.actionRunner.runAsync(actions: actions)
                    }
                }
            } catch {
                data.displayCoordinator.messageFinishedDisplaying(data.message)
                AirshipLogger.error("Failed to display message \(error)")
                // Non-remote-data schedules come from push payloads that won't change — cancel.
                result = data.message.source != .remoteData ? .cancel : .retry
            }
        }

        // Finished
        if !preparedScheduleInfo.resolvedToVariantNoMessage {
            data.displayCoordinator.messageFinishedDisplaying(data.message)
        }
        self.delegates.displayDelegate?.messageFinishedDisplaying(
            data.message,
            scheduleID: preparedScheduleInfo.scheduleID
       )

        // Clean up assets
        if (result != .retry) {
            await self.assetManager.clearCache(identifier: preparedScheduleInfo.scheduleID)
        }

        return result
    }

    func interrupted(schedule: AutomationSchedule, preparedScheduleInfo: PreparedScheduleInfo) async -> InterruptedBehavior {
        guard case .inAppMessage(let message) = schedule.data else {
            return .finish
        }

        // Push-action embedded content has no end date and can't be cancelled
        // remotely, so retrying it would keep it around forever.
        guard !message.isEmbedded || message.source == .pushAction else {
            return .retry
        }

        let analytics = await self.analyticsFactory.makeAnalytics(
            preparedScheduleInfo: preparedScheduleInfo,
            message: message
        )

        analytics.recordEvent(
            ThomasLayoutResolutionEvent.interrupted(),
            layoutContext: nil
        )

        // `.finish` means this attempt is over for good - the display never
        // resolved (the app died mid-display), so nothing else will ever record
        // its outcome. Without this, the ledger has no record of the attempt and
        // the schedule's limit is never considered reached.
        await self.recordLedgerExecution(preparedScheduleInfo, result: .interrupted)

        await self.assetManager.clearCache(identifier: preparedScheduleInfo.scheduleID)
        return .finish
    }

    private func recordLedgerExecution(
        _ info: PreparedScheduleInfo,
        result: LedgerExecutionResult
    ) async {
        await self.ledger.recordExecution(
            scheduleID: info.scheduleID,
            sharedIDs: info.ledgerSharedIDs,
            triggerID: info.triggerID,
            variantAudienceID: info.variantAudienceID,
            result: result,
            cancel: false
        )
    }

    @MainActor
    func notifyDisplayConditionsChanged() {
        self.scheduleConditionsChangedNotifier.notify()
    }

    /// Delegates holder so I can keep the executor sendable
    private final class Delegates: Sendable {
        @MainActor
        fileprivate weak var displayDelegate: (any InAppMessageDisplayDelegate)?
        
        @MainActor
        fileprivate var onIsReadyToDisplay: (@MainActor @Sendable (InAppMessage, String) -> Bool)?
    }
}


