/* Copyright Airship and Contributors */

import Foundation
@_spi(AirshipInternal) import AirshipBasement

@_spi(AirshipInternal) import AirshipCore

fileprivate protocol AutomationPreparerProtocol: Sendable {
    func prepare(
        schedule: AutomationSchedule,
        triggerContext: AirshipTriggerContext?,
        triggerSessionID: String,
        triggerID: String?
    ) async -> SchedulePrepareResult

    func cancelled(schedule: AutomationSchedule) async
}

enum DelegatePreparerResult<T: Sendable>: Sendable {
    case prepared(T)
    case cancel
    case skip
    case penalize
    /// App or AI suppression turned the attempt away. Unlike a plain `cancel` or `penalize`,
    /// this spends the limit as an `audience_miss` when the behavior does.
    case suppressed(AutomationAudience.MissBehavior)
}

protocol AutomationPreparerDelegate<PrepareDataIn, PrepareDataOut>: Sendable {
    associatedtype PrepareDataIn: Sendable
    associatedtype PrepareDataOut: Sendable

    func prepare(
        data: PrepareDataIn,
        preparedScheduleInfo: PreparedScheduleInfo
    ) async throws -> DelegatePreparerResult<PrepareDataOut>

    func cancelled(scheduleID: String) async
}

struct AutomationPreparer: AutomationPreparerProtocol {
    private let actionPreparer: any AutomationPreparerDelegate<AirshipJSON, AirshipJSON>
    private let messagePreparer: any AutomationPreparerDelegate<InAppMessage, PreparedInAppMessageData>

    private let deferredResolver: any AirshipDeferredResolverProtocol
    private let frequencyLimits: any FrequencyLimitManagerProtocol
    private let audienceChecker: any DeviceAudienceChecker
    private let experiments: any ExperimentDataProvider
    private let remoteDataAccess: any AutomationRemoteDataAccessProtocol
    private let queues: Queues
    private let config: RuntimeConfig
    private let additionalAudienceResolver: any AdditionalAudienceCheckerResolverProtocol
    private let ledger: any AutomationLedgerProtocol

    private static let deferredResultKey: String = "AirshipAutomation#deferredResult"
    private static let defaultMessageType: String = "transactional"
    private let deviceInfoProviderFactory: @Sendable (String?) -> any AudienceDeviceInfoProvider

    @MainActor
    init(
        actionPreparer: any AutomationPreparerDelegate<AirshipJSON, AirshipJSON>,
        messagePreparer: any AutomationPreparerDelegate<InAppMessage, PreparedInAppMessageData>,
        deferredResolver: any AirshipDeferredResolverProtocol,
        frequencyLimits: any FrequencyLimitManagerProtocol,
        audienceChecker: any DeviceAudienceChecker,
        experiments: any ExperimentDataProvider,
        remoteDataAccess: any AutomationRemoteDataAccessProtocol,
        config: RuntimeConfig,
        deviceInfoProviderFactory: @escaping @Sendable (String?) -> any AudienceDeviceInfoProvider = { contactID in
            CachingAudienceDeviceInfoProvider(contactID: contactID)
        },
        additionalAudienceResolver: any AdditionalAudienceCheckerResolverProtocol,
        ledger: any AutomationLedgerProtocol
    ) {
        self.actionPreparer = actionPreparer
        self.messagePreparer = messagePreparer
        self.deferredResolver = deferredResolver
        self.frequencyLimits = frequencyLimits
        self.audienceChecker = audienceChecker
        self.experiments = experiments
        self.remoteDataAccess = remoteDataAccess
        self.deviceInfoProviderFactory = deviceInfoProviderFactory
        self.config = config
        self.queues = Queues(config: config)
        self.additionalAudienceResolver = additionalAudienceResolver
        self.ledger = ledger
    }

    func cancelled(schedule: AutomationSchedule) async {
        if schedule.isInAppMessageType {
            await self.messagePreparer.cancelled(scheduleID: schedule.identifier)
        } else {
            await self.actionPreparer.cancelled(scheduleID: schedule.identifier)
        }
    }

    func prepare(
        schedule: AutomationSchedule,
        triggerContext: AirshipTriggerContext?,
        triggerSessionID: String,
        triggerID: String? = nil
    ) async -> SchedulePrepareResult {
        AirshipLogger.trace("Preparing \(schedule.identifier)")

        let queue = await self.queues.queue(id: schedule.queue)
        
        return await queue.run(name: "schedule: \(schedule.identifier)") { retryState in
            guard await !self.remoteDataAccess.requiresUpdate(schedule: schedule) else {
                AirshipLogger.trace("Schedule out of date \(schedule.identifier)")
                await self.remoteDataAccess.waitFullRefresh(schedule: schedule)
                return .success(result: .invalidate)
            }

            guard await self.remoteDataAccess.bestEffortRefresh(schedule: schedule) else {
                AirshipLogger.trace("Schedule out of date \(schedule.identifier)")
                return .success(result: .invalidate)
            }

            var frequencyChecker: (any FrequencyCheckerProtocol)!
            do {
                frequencyChecker = try await self.frequencyLimits.getFrequencyChecker(
                    constraintIDs: schedule.frequencyConstraintIDs
                )
            } catch {
                AirshipLogger.error("Failed to fetch frequency checker for schedule \(schedule.identifier) error: \(error)")
                return .success(result: .skip)
            }

            let deviceInfoProvider = self.deviceInfoProviderFactory(
                self.remoteDataAccess.contactID(forSchedule: schedule)
            )

            let audience = CompoundDeviceAudienceSelector.combine(
                compoundSelector: schedule.compoundAudience?.selector,
                deviceSelector: schedule.audience?.audienceSelector
            )

            if let audience {
                let match = try await self.audienceChecker.evaluate(
                    audienceSelector: audience,
                    newUserEvaluationDate: schedule.created ?? .distantPast,
                    deviceInfoProvider: deviceInfoProvider
                )

                if (!match.isMatch) {
                    AirshipLogger.trace("Local audience miss \(schedule.identifier)")
                    let behavior = schedule.effectiveAudienceMissBehavior
                    await self.recordAudienceMiss(
                        schedule: schedule,
                        triggerID: triggerID,
                        behavior: behavior
                    )
                    return .success(
                        result: behavior.schedulePrepareResult,
                        ignoreReturnOrder: true
                    )
                }
            }


            let experimentResult: ExperimentResult? = if schedule.evaluateExperiments {
                try await self.experiments.evaluateExperiments(
                    info: MessageInfo(
                        messageType: schedule.messageType ?? Self.defaultMessageType,
                        campaigns: schedule.campaigns
                    ),
                    deviceInfoProvider: deviceInfoProvider
                )
            } else {
                nil
            }

            let variantAudienceResult: VariantAudienceResult? = if let variantAudience = schedule.variantAudience,
               schedule.isInAppMessageType {
                VariantAudienceResult(
                    outcome: variantAudience.resolve(
                        channelID: try await deviceInfoProvider.channelID,
                        contactID: await deviceInfoProvider.stableContactInfo.contactID
                    ),
                    reportingContext: variantAudience.reportingContext
                )
            } else {
                nil
            }

            AirshipLogger.trace("Preparing data \(schedule.identifier)")

            return try await self.prepareData(
                data: schedule.data,
                schedule: schedule,
                aiSuppression: schedule.aiSuppression,
                triggerID: triggerID,
                retryState: retryState,
                deferredRequest: { url in
                    DeferredRequest(
                        url: url,
                        channelID: try await deviceInfoProvider.channelID,
                        contactID: await deviceInfoProvider.stableContactInfo.contactID,
                        triggerContext: triggerContext,
                        locale: deviceInfoProvider.locale,
                        notificationOptIn: await deviceInfoProvider.isUserOptedInPushNotifications
                    )
                },
                prepareScheduleInfo: { aiSuppression in
                    let result = try await additionalAudienceResolver.resolve(
                        deviceInfoProvider: deviceInfoProvider,
                        additionalAudienceCheckOverrides: schedule.additionalAudienceCheckOverrides
                    )

                    return PreparedScheduleInfo(
                        scheduleID: schedule.identifier,
                        productID: schedule.productID,
                        campaigns: schedule.campaigns,
                        contactID: await deviceInfoProvider.stableContactInfo.contactID,
                        experimentResult: experimentResult,
                        variantAudienceResult: variantAudienceResult,
                        reportingContext: schedule.reportingContext,
                        triggerSessionID: triggerSessionID,
                        additionalAudienceCheckResult: result,
                        priority: schedule.priority ?? 0,
                        sendMetadata: schedule.sendMetadata,
                        aiSuppression: aiSuppression,
                        ledgerSharedIDs: schedule.ledgerSharedIDs,
                        triggerID: triggerID,
                        variantAudienceID: schedule.variantAudience?.id
                    )
                },
                prepareSchedule: { [frequencyChecker] scheduleInfo, data in
                    return PreparedSchedule(
                        info: scheduleInfo,
                        data: data,
                        frequencyChecker: frequencyChecker
                    )
                }
            )
        }
    }

    private func prepareData(
        data: AutomationSchedule.ScheduleData,
        schedule: AutomationSchedule,
        aiSuppression: AutomationAISuppression?,
        triggerID: String?,
        retryState: RetryingQueue<SchedulePrepareResult>.State,
        deferredRequest:  @escaping @Sendable (URL) async throws -> DeferredRequest,
        prepareScheduleInfo:  @escaping @Sendable (AutomationAISuppression?) async throws -> PreparedScheduleInfo,
        prepareSchedule:  @escaping @Sendable (PreparedScheduleInfo, PreparedScheduleData) -> PreparedSchedule
    ) async throws -> RetryingQueue<SchedulePrepareResult>.Result {
        switch (data) {
        case .actions(let data):
            let preparedInfo = try await prepareScheduleInfo(aiSuppression)
            switch try await self.actionPreparer.prepare(data: data, preparedScheduleInfo: preparedInfo) {
            case .prepared(let result):
                return .success(result: .prepared(prepareSchedule(preparedInfo, .actions(result))))
            case .cancel:
                return .success(result: .cancel)
            case .skip:
                return .success(result: .skip)
            case .penalize:
                return .success(result: .penalize)
            case .suppressed(let behavior):
                await self.recordAudienceMiss(schedule: schedule, triggerID: triggerID, behavior: behavior)
                return .success(result: behavior.schedulePrepareResult)
            }

        case .inAppMessage(let data):
            guard data.displayContent.validate() else {
                AirshipLogger.debug("⚠️ Message did not pass validation: \(data.name) - skipping.")
                return .success(result: .skip)
            }

            let preparedInfo = try await prepareScheduleInfo(aiSuppression)
            switch try await self.messagePreparer.prepare(data: data, preparedScheduleInfo: preparedInfo) {
            case .prepared(let result):
                return .success(result: .prepared(prepareSchedule(preparedInfo, .inAppMessage(result))))
            case .cancel:
                return .success(result: .cancel)
            case .skip:
                return .success(result: .skip)
            case .penalize:
                return .success(result: .penalize)
            case .suppressed(let behavior):
                await self.recordAudienceMiss(schedule: schedule, triggerID: triggerID, behavior: behavior)
                return .success(result: behavior.schedulePrepareResult)
            }

        case .deferred(let deferred):
            return try await self.prepareDeferred(
                deferred: deferred,
                schedule: schedule,
                triggerID: triggerID,
                retryState: retryState,
                deferredRequest: deferredRequest
            ) { data, deferredAISuppression in
                try await self.prepareData(
                    data: data,
                    schedule: schedule,
                    // The deferred response wins when it provides its own config.
                    aiSuppression: deferredAISuppression ?? aiSuppression,
                    triggerID: triggerID,
                    retryState: retryState,
                    deferredRequest: deferredRequest,
                    prepareScheduleInfo: prepareScheduleInfo,
                    prepareSchedule: prepareSchedule
                )
            }
        }
    }


    private func prepareDeferred(
        deferred: DeferredAutomationData,
        schedule: AutomationSchedule,
        triggerID: String?,
        retryState: RetryingQueue<SchedulePrepareResult>.State,
        deferredRequest:  @escaping @Sendable (URL) async throws -> DeferredRequest,
        onResult: @escaping @Sendable (AutomationSchedule.ScheduleData, AutomationAISuppression?) async throws -> RetryingQueue<SchedulePrepareResult>.Result
    ) async throws -> RetryingQueue<SchedulePrepareResult>.Result {

        AirshipLogger.trace("Resolving deferred \(schedule.identifier)")

        let request = try await deferredRequest(deferred.url)

        if let cached: CachedDeferredResult = await retryState.value(key: Self.deferredResultKey) {
            AirshipLogger.trace("Deferred resolved from cache \(schedule.identifier)")
            return try await onResult(cached.data, cached.aiSuppression)
        }

        let result: AirshipDeferredResult<DeferredScheduleResult> = await deferredResolver.resolve(request: request) { data in
            return try JSONDecoder().decode(DeferredScheduleResult.self, from: data)
        }

        AirshipLogger.trace("Deferred result \(schedule.identifier) \(result)")

        switch (result) {
        case .success(let result):
            if (result.isAudienceMatch) {
                switch (deferred.type) {
                case .actions:
                    guard let actions = result.actions else {
                        AirshipLogger.error("Failed to get result for deferred.")
                        return .retry
                    }
                    return try await onResult(.actions(actions), result.aiSuppression)
                case .inAppMessage:
                    guard var message = result.message else {
                        AirshipLogger.error("Failed to get result for deferred.")
                        return .retry
                    }
                    message.source = .remoteData
                    return try await onResult(.inAppMessage(message), result.aiSuppression)
                }
            } else {
                // The deferred response wins when it provides its own behavior.
                let behavior = result.missBehavior ?? schedule.effectiveAudienceMissBehavior
                await self.recordAudienceMiss(
                    schedule: schedule,
                    triggerID: triggerID,
                    behavior: behavior
                )
                return .success(
                    result: behavior.schedulePrepareResult,
                    ignoreReturnOrder: true
                )
            }
        case .timedOut:
            if (deferred.retryOnTimeOut != false) {
                return .retry
            }
            // No result of its own; a give-up timeout shares the `audience_miss` bucket.
            await self.recordAudienceMiss(
                schedule: schedule,
                triggerID: triggerID,
                behavior: .penalize
            )
            return .success(result: .penalize, ignoreReturnOrder: true)
        case .outOfDate:
            await self.remoteDataAccess.notifyOutdated(schedule: schedule)
            return .success(result: .invalidate)
        case .notFound:
            await self.remoteDataAccess.notifyOutdated(schedule: schedule)
            return .success(result: .invalidate)
        case .retriableError(retryAfter: let retryAfter, statusCode: _):
            if let retryAfter {
                return .retryAfter(retryAfter)
            } else {
                return .retry
            }
        @unknown default:
            // Not possible
            return .retry
        }
    }
}

/// A resolved deferred response held across retries: the schedule data plus any
/// AI suppression config the response carried.
fileprivate struct CachedDeferredResult: Sendable {
    let data: AutomationSchedule.ScheduleData
    let aiSuppression: AutomationAISuppression?
}

extension AutomationPreparer {
    /// Records the audience-miss outcome when the miss behavior consumes budget.
    /// `penalize` records `audience_miss`; `cancel` records `audience_miss` with
    /// `cancel: true`; `skip` records nothing.
    ///
    /// - Parameters:
    ///   - schedule: The schedule that missed.
    ///   - triggerID: The trigger that produced the miss, if any.
    ///   - behavior: The behavior actually applied, which a deferred response may
    ///     have overridden. Passed in rather than read off the schedule so the
    ///     ledger entry and the prepare result cannot disagree.
    fileprivate func recordAudienceMiss(
        schedule: AutomationSchedule,
        triggerID: String?,
        behavior: AutomationAudience.MissBehavior
    ) async {
        switch behavior {
        case .skip:
            return
        case .penalize, .cancel:
            await self.ledger.recordExecution(
                scheduleID: schedule.identifier,
                sharedIDs: schedule.ledgerSharedIDs,
                triggerID: triggerID,
                variantAudienceID: schedule.variantAudience?.id,
                result: .audienceMiss,
                cancel: behavior == .cancel
            )
        }
    }
}

fileprivate extension AutomationSchedule {
    /// The effective miss behavior after combining compound and device
    /// audiences, defaulting to `penalize` when no behavior is configured.
    var effectiveAudienceMissBehavior: AutomationAudience.MissBehavior {
        if let compoundAudience {
            return compoundAudience.missBehavior
        } else if let audienceMiss = audience?.missBehavior {
            return audienceMiss
        } else {
            return .penalize
        }
    }

    var evaluateExperiments: Bool {
        return self.isInAppMessageType && self.bypassHoldoutGroups != true
    }
}

fileprivate actor Queues {
    private var queues: [String: RetryingQueue<SchedulePrepareResult>] = [:]
    private lazy var defaultQueue: RetryingQueue<SchedulePrepareResult>  = {
        return RetryingQueue(
            id: "default",
            config: config.remoteConfig.iaaConfig?.retryingQueue
        )
    }()
    private let config: RuntimeConfig

    @MainActor
    init(config: RuntimeConfig) {
        self.config = config
    }
    
    func queue(id: String?) -> RetryingQueue<SchedulePrepareResult> {
        guard let id, !id.isEmpty else {
            return defaultQueue
        }

        if let queue = queues[id] {
            return queue
        }

        let queue: RetryingQueue<SchedulePrepareResult> = RetryingQueue(
            id: id,
            config: config.remoteConfig.iaaConfig?.retryingQueue
        )
        queues[id] = queue
        return queue
    }
}

