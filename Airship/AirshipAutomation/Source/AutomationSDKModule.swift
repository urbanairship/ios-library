/* Copyright Airship and Contributors */

@_spi(AirshipInternal) public import AirshipCore
@_spi(AirshipInternal) import AirshipBasement
@_spi(AirshipInternal) import AirshipScenes

public import Foundation

/// - Note: For internal use only. :nodoc:
@objc(UAAutomationSDKModule)
@_spi(AirshipInternal)
public final class AutomationSDKModule: NSObject, AirshipSDKModule {
    public let components: [any AirshipComponent]
    public let actionsManifest: (any ActionsManifest)? = AutomationActionManifest()
    
    init(components: [any AirshipComponent]) {
        self.components = components
    }
    
    public static func load(_ args: AirshipModuleLoaderArgs) -> (any AirshipSDKModule)? {
#if !os(macOS) && !os(watchOS)
        // From takeOff, so a banner's first display knows about a keyboard raised before it.
        ThomasKeyboardTracker.shared.start()
#endif

        /// Utils
        let remoteDataAccess = AutomationRemoteDataAccess(remoteData: args.remoteData)
        let assetManager = AssetCacheManager()
        let displayCoordinatorManager = DisplayCoordinatorManager(dataStore: args.dataStore)
        let frequencyLimits = FrequencyLimitManager(config: args.config)
        let scheduleConditionsChangedNotifier = ScheduleConditionsChangedNotifier()
        let eventRecorder = ThomasLayoutEventRecorder(airshipAnalytics: args.analytics, meteredUsage: args.meteredUsage)
        let metrics = ApplicationMetrics(dataStore: args.dataStore, privacyManager: args.privacyManager)
        
        let ledgerStore = LedgerStore(config: args.config)
        let automationStore = AutomationStore(config: args.config, ledgerStore: ledgerStore, dataStore: args.dataStore)
        let history = DefaultAutomationEventsHistory()
        let ledger = AutomationLedger(store: ledgerStore)
        let limitEvaluator = LedgerLimitEvaluator(store: ledgerStore)
        
        let displayedEvents = AirshipAsyncChannel<InAppMessageDisplayedEvent>()
        let analyticsFactory = InAppMessageAnalyticsFactory(
            eventRecorder: eventRecorder,
            displayHistoryStore: MessageDisplayHistoryStore(
                storageGetter: { scheduleID in
                    try await automationStore.getAssociatedData(scheduleID: scheduleID)
                },
                storageSetter: { scheduleID, history in
                    try await automationStore.updateSchedule(scheduleID: scheduleID) { data in
                        data.associatedData = try JSONEncoder().encode(history)
                    }
                }
            ),
            displayImpressionRuleProvider: DefaultInAppDisplayImpressionRuleProvider(),
            displayedEvents: displayedEvents
        )
        
        /// Preperation
        let actionPreparer = ActionAutomationPreparer()
        let messagePreparer = InAppMessageAutomationPreparer(
            assetManager: assetManager,
            displayCoordinatorManager: displayCoordinatorManager,
            analyticsFactory: analyticsFactory,
            aiManager: args.aiManager
        )
        let automationPreparer = AutomationPreparer(
            actionPreparer: actionPreparer,
            messagePreparer: messagePreparer,
            deferredResolver: args.deferredResolver,
            frequencyLimits: frequencyLimits,
            audienceChecker: args.audienceChecker,
            experiments: args.experimentsManager,
            remoteDataAccess: remoteDataAccess,
            config: args.config,
            additionalAudienceResolver: AdditionalAudienceCheckerResolver(
                config: args.config,
                cache: args.cache
            ),
            ledger: ledger
        )
        
        
        // Execution
        let actionExecutor = ActionAutomationExecutor(ledger: ledger)
        
#if os(macOS)
        let messageExecutor = InAppMessageAutomationExecutor(
            assetManager: assetManager,
            analyticsFactory: analyticsFactory,
            scheduleConditionsChangedNotifier: scheduleConditionsChangedNotifier,
            aiManager: args.aiManager,
            ledger: ledger
        )
#else
        let messageSceneManager = InAppMessageSceneManager(sceneManger: AirshipSceneManager.shared)
        let messageExecutor = InAppMessageAutomationExecutor(
            sceneManager: messageSceneManager,
            assetManager: assetManager,
            analyticsFactory: analyticsFactory,
            scheduleConditionsChangedNotifier: scheduleConditionsChangedNotifier,
            aiManager: args.aiManager,
            ledger: ledger
        )
#endif
        
        let automationExecutor = AutomationExecutor(
            actionExecutor: actionExecutor,
            messageExecutor: messageExecutor,
            remoteDataAccess: remoteDataAccess
        )
        
        let feed = AutomationEventFeed(
            applicationMetrics: metrics,
            applicationStateTracker: AppStateTracker.shared,
            analyticsFeed: args.analytics.eventFeed
        )
        feed.attach()
        
        // Engine
        let engine = AutomationEngine(
            store: automationStore,
            executor: automationExecutor,
            preparer: automationPreparer,
            scheduleConditionsChangedNotifier: scheduleConditionsChangedNotifier,
            eventFeed: feed,
            triggersProcessor: AutomationTriggerProcessor(
                store: automationStore,
                history: history
            ),
            delayProcessor: AutomationDelayProcessor(analytics: args.analytics),
            eventsHistory: history,
            ledger: ledger,
            limitEvaluator: limitEvaluator
        )
        
        let remoteDataSubscriber = AutomationRemoteDataSubscriber(
            dataStore: args.dataStore,
            remoteDataAccess: remoteDataAccess,
            engine: engine,
            frequencyLimitManager: frequencyLimits
        )
        
        let inAppMessaging = DefaultInAppMessaging(
            executor: messageExecutor,
            preparer: messagePreparer,
            displayedEvents: displayedEvents
        )
        
        let legacyInAppMessaging = DefaultLegacyInAppMessaging(
            analytics: LegacyInAppAnalytics(recorder: eventRecorder),
            dataStore: args.dataStore,
            automationEngine: engine
        )
        
        let inAppAutomation = DefaultInAppAutomation(
            engine: engine,
            inAppMessaging: inAppMessaging,
            legacyInAppMessaging: legacyInAppMessaging,
            remoteData: args.remoteData,
            remoteDataSubscriber: remoteDataSubscriber,
            dataStore: args.dataStore,
            privacyManager: args.privacyManager,
            config: args.config,
            viewTester: InAppMessageViewTester(executor: messageExecutor)
        )
        
        AirshipEmbeddedViewManager.shared.embeddedAISelector = DefaultEmbeddedAISelector(
            aiManager: args.aiManager
        )

        return AutomationSDKModule(
            components: [
                InAppAutomationComponent(inAppAutomation: inAppAutomation)
            ]
        )
    }
}

fileprivate struct AutomationActionManifest : ActionsManifest {
    var manifest: [[String] : () -> ActionEntry] = [
        LandingPageAction.defaultNames: {
            return ActionEntry(
                action: LandingPageAction(),
                predicate: LandingPageAction.defaultPredicate
            )
        },

        SceneAction.defaultNames: {
            return ActionEntry(
                action: SceneAction(),
                predicate: SceneAction.defaultPredicate
            )
        }
    ]
}
