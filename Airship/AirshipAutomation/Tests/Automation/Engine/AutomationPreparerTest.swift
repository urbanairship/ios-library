/* Copyright Airship and Contributors */

import Testing
@_spi(AirshipInternal) import AirshipBasement
import Foundation

@testable @_spi(AirshipInternal)
import AirshipAutomation
@_spi(AirshipInternal) import AirshipCore

@MainActor
struct AutomationPreparerTest {

    private let actionPreparer: TestPreparerDelegate<AirshipJSON, AirshipJSON> = TestPreparerDelegate()
    private let messagePreparer: TestPreparerDelegate<InAppMessage, PreparedInAppMessageData> = TestPreparerDelegate()
    private let remoteDataAccess: TestRemoteDataAccess = TestRemoteDataAccess()
    private let deferredResolver: TestDeferredResolver = TestDeferredResolver()
    private let experiments: TestExperimentDataProvider = TestExperimentDataProvider()
    private let frequencyLimits: TestFrequencyLimitManager = TestFrequencyLimitManager()
    private let audienceChecker: TestAudienceChecker = TestAudienceChecker()
    private let ledger: TestAutomationLedger = TestAutomationLedger()
    private let preparer: AutomationPreparer!
    private let deviceInfoProvider = TestDeviceInfoProvider()
    private let audienceAdditionalResolver = TestAdditionalAudienceResolver()

    private let triggerContext = AirshipTriggerContext(type: "some type", goal: 10, event: .null)

    private let preparedMessageData: PreparedInAppMessageData!
    private let runtimeConfig: RuntimeConfig = .testConfig()
    init() async throws {
        self.preparedMessageData = PreparedInAppMessageData(
            message: InAppMessage(
                name: "some name",
                displayContent: .custom(.string("custom"))
            ),
            displayAdapter: TestDisplayAdapter(),
            displayCoordinator: TestDisplayCoordinator(),
            analytics: TestInAppMessageAnalytics(),
            actionRunner: TestInAppActionRunner()
        )

        self.preparer = AutomationPreparer(
            actionPreparer: actionPreparer,
            messagePreparer: messagePreparer,
            deferredResolver: deferredResolver,
            frequencyLimits: frequencyLimits,
            audienceChecker: audienceChecker,
            experiments: experiments,
            remoteDataAccess: remoteDataAccess,
            config: self.runtimeConfig,
            deviceInfoProviderFactory: { [provider = self.deviceInfoProvider] contactID in
                provider.stableContactInfo = StableContactInfo(contactID: contactID ?? UUID().uuidString)
                return provider
            },
            additionalAudienceResolver: audienceAdditionalResolver,
            ledger: ledger
        )
    
    }

    @Test
    func testRequiresUpdate() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            )
        )

        self.remoteDataAccess.requiresUpdateBlock = { schedule in
            #expect(automationSchedule == schedule)
            return true
        }

        self.remoteDataAccess.waitFullRefreshBlock = { schedule in
            #expect(automationSchedule == schedule)
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )
        
        #expect(prepareResult.isInvalidate)
    }

    @Test
    func testBestEfforRefreshNotCurrent() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            )
        )

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { schedule in
            #expect(automationSchedule == schedule)
            return false
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(prepareResult.isInvalidate)
    }

    @Test
    func testAudienceMismatchSkip() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .skip
            ),
            compoundAudience: .init(
                selector: .atomic(.init(newUser: true)),
                missBehavior: .cancel)
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return nil
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { audience, created, _ in
            #expect(
                audience ==
                CompoundDeviceAudienceSelector.combine(
                    compoundSelector: automationSchedule.compoundAudience!.selector,
                    deviceSelector: automationSchedule.audience!.audienceSelector
                )
            )
            #expect(created == automationSchedule.created)
            return .miss
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        /// Uses compound selector if available
        #expect(prepareResult.isCancelled)
    }
    
    @Test
    func testAudienceMismatchPenalize() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return nil
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { audience, created, _ in
            #expect(audience == .atomic(automationSchedule.audience!.audienceSelector))
            #expect(created == automationSchedule.created)
            return .miss
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString,
            triggerID: "trigger-1"
        )

        #expect(prepareResult.isPenalize)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: automationSchedule.identifier,
                sharedIDs: [],
                triggerID: "trigger-1",
                variantAudienceID: nil,
                result: .audienceMiss,
                cancel: false
            )
        ])
    }

    @Test
    func testAudienceMissSkipRecordsNothing() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .skip
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in return nil }
        self.remoteDataAccess.requiresUpdateBlock = { _ in return false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in return true }
        self.audienceChecker.onEvaluate = { _, _, _ in return .miss }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(prepareResult.isSkipped)
        #expect(await self.ledger.recorded.isEmpty)
    }

    @Test
    func testAudienceCheckFirst() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .skip
            ),
            compoundAudience: .init(
                selector: .atomic(.init(newUser: true)),
                missBehavior: .cancel
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return nil
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { audience, created, _ in
            #expect(
                audience ==
                CompoundDeviceAudienceSelector.combine(
                    compoundSelector: automationSchedule.compoundAudience!.selector,
                    deviceSelector: automationSchedule.audience!.audienceSelector
                )
            )
            #expect(created == automationSchedule.created)
            return .miss
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(prepareResult.isCancelled)
    }
    
    @Test
    func testCompoundAudienceCheck() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: nil,
            compoundAudience: .init(
                selector: .atomic(.init(newUser: true)),
                missBehavior: .cancel)
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return nil
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { audience, created, provider in
            #expect(audience == automationSchedule.compoundAudience?.selector)
            #expect(created == automationSchedule.created)
            return .miss
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(prepareResult.isCancelled)
    }


    @Test
    func testAudienceMismatchCancel() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .cancel
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return nil
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { audience, created, _ in
            #expect(audience == .atomic(automationSchedule.audience!.audienceSelector))
            #expect(created == automationSchedule.created)
            return .miss
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(prepareResult.isCancelled)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: automationSchedule.identifier,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .audienceMiss,
                cancel: true
            )
        ])
    }

    @Test
    func testContactIDAudienceChecks() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, provider in
            let contactID = await provider.stableContactInfo.contactID
            #expect("contact ID" == contactID)
            return .miss
        }

        let _ = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )
    }

    @Test
    func testPrepareMessage() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _,  _, _ in
            return .match
        }

        let checker = TestFrequencyChecker()
        await self.frequencyLimits.setCheckerBlock { _ in
            return checker
        }

        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(.inAppMessage(message) == automationSchedule.data)
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(automationSchedule.campaigns == info.campaigns)
            #expect("contact ID" == info.contactID)

            return preparedData
        }

        let triggerSessionID = UUID().uuidString

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: triggerSessionID
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(automationSchedule.identifier == prepared.info.scheduleID)
        #expect(automationSchedule.campaigns == prepared.info.campaigns)
        #expect(prepared.data == .inAppMessage(preparedData))
        #expect(triggerSessionID == prepared.info.triggerSessionID)

        #expect(prepared.frequencyChecker != nil)
    }
    
    @Test
    func testPrepareMessageCheckerError() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        await self.frequencyLimits.setCheckerBlock { _ in
            throw AirshipErrors.error("Failed")
        }

        let triggerSessionID = UUID().uuidString

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: triggerSessionID
        )

        #expect(result.isSkipped)
    }

    @Test
    func testAdditionalAudienceMiss() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .skip
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return nil
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        await self.audienceAdditionalResolver.setResult(false)

        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(!(info.additionalAudienceCheckResult))
            return preparedData
        }

        let prepareResult = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = prepareResult else {
            Issue.record()
            return
        }
        #expect(!(prepared.info.additionalAudienceCheckResult))
    }

    @Test
    func testPrepareInvalidMessage() async throws {
        let invalidBanner = InAppMessageDisplayContent.Banner(
            heading: nil,
            body: nil,
            media: nil,
            buttons: nil,
            buttonLayoutType: .stacked,
            template: .mediaLeft,
            backgroundColor: InAppMessageColor(hexColorString: ""),
            dismissButtonColor:  InAppMessageColor(hexColorString: ""),
            borderRadius: 5,
            duration: 100.0,
            placement: .top
        )

        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .banner(invalidBanner))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let checker = TestFrequencyChecker()
        await self.frequencyLimits.setCheckerBlock { _ in
            return checker
        }

        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(.inAppMessage(message) == automationSchedule.data)
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(automationSchedule.campaigns == info.campaigns)
            #expect("contact ID" == info.contactID)

            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(result.isSkipped)
    }

    @Test(arguments: [false, true], DelegateOutcome.allCases)
    func testDelegateOutcomeLedgerRecording(isMessage: Bool, outcome: DelegateOutcome) async throws {
        let automationSchedule = AutomationSchedule(
            identifier: "suppressed",
            data: isMessage
                ? .inAppMessage(InAppMessage(name: "name", displayContent: .custom(.null)))
                : .actions(AirshipJSON.string("actions payload")),
            triggers: [],
            created: Date(),
            lastUpdated: Date()
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contact ID" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }
        self.actionPreparer.outcome = outcome.delegateResult()
        self.messagePreparer.outcome = outcome.delegateResult()

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString,
            triggerID: "trigger-1"
        )

        #expect(result.isCancelled == outcome.expectsCancelled)

        let expected: [TestAutomationLedger.Recorded] = outcome.recordedCancel.map { cancel in
            [
                .execution(
                    scheduleID: "suppressed",
                    sharedIDs: [],
                    triggerID: "trigger-1",
                    variantAudienceID: nil,
                    result: .audienceMiss,
                    cancel: cancel
                )
            ]
        } ?? []
        #expect(await self.ledger.recorded == expected)
    }

    @Test
    func testPrepareActions() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .actions(
                AirshipJSON.string("actions payload")
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let checker = TestFrequencyChecker()
        await self.frequencyLimits.setCheckerBlock { _ in
            return checker
        }


        self.actionPreparer.prepareBlock = { actions, info in
            #expect(.actions(actions) == automationSchedule.data)
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(automationSchedule.campaigns == info.campaigns)
            #expect("contact ID" == info.contactID)
            return actions
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(automationSchedule.identifier == prepared.info.scheduleID)
        #expect(automationSchedule.campaigns == prepared.info.campaigns)
        #expect(prepared.data == .actions(AirshipJSON.string("actions payload")))
        #expect(prepared.frequencyChecker != nil)
    }

    @Test
    func testPrepareDeferredActions() async throws {
        let actions = try! AirshipJSON.wrap(["some": "action"])
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .deferred(
                DeferredAutomationData(
                    url: URL(string: "example://")!,
                    retryOnTimeOut: false,
                    type: .actions
                )
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let checker = TestFrequencyChecker()
        await self.frequencyLimits.setCheckerBlock { _ in
            return checker
        }

        await self.deferredResolver.onData { request in
            let data = try! AirshipJSON.wrap([
                "audience_match": true,
                "actions": actions
            ]).toData()
            return .success(data)
        }
        
        self.actionPreparer.prepareBlock = { actionsPayload, info in
            #expect(actionsPayload == actions)
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(automationSchedule.campaigns == info.campaigns)
            #expect("contact ID" == info.contactID)
            return actions
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(automationSchedule.identifier == prepared.info.scheduleID)
        #expect(automationSchedule.campaigns == prepared.info.campaigns)
        #expect(prepared.data == .actions(actions))
        #expect(prepared.frequencyChecker != nil)
    }

    @Test
    func testPrepareDeferredMessage() async throws {

        let message = InAppMessage(
            name: "some name",
            displayContent: .custom(.string("custom")),
            source: .remoteData
        )

        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .deferred(
                DeferredAutomationData(
                    url: URL(string: "example://")!,
                    retryOnTimeOut: false,
                    type: .inAppMessage
                )
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return self.deviceInfoProvider.stableContactInfo.contactID
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let checker = TestFrequencyChecker()
        await self.frequencyLimits.setCheckerBlock { _ in
            return checker
        }

        let expectedRequest = DeferredRequest(
            url: URL(string: "example://")!,
            channelID: self.deviceInfoProvider.channelID,
            contactID: self.deviceInfoProvider.stableContactInfo.contactID,
            triggerContext: triggerContext,
            locale: deviceInfoProvider.locale,
            notificationOptIn: deviceInfoProvider.isUserOptedInPushNotifications
        )

        await self.deferredResolver.onData { request in
            #expect(request == expectedRequest)
            let data = try! AirshipJSON.wrap([
                "audience_match": true,
                "message": message
            ]).toData()
            return .success(data)
        }

        let preparedData = self.preparedMessageData!
        let contactID = self.deviceInfoProvider.stableContactInfo.contactID
        self.messagePreparer.prepareBlock = { inAppMessage, info in
            #expect(inAppMessage == message)
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(automationSchedule.campaigns == info.campaigns)
            #expect(contactID == info.contactID)
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(automationSchedule.identifier == prepared.info.scheduleID)
        #expect(automationSchedule.campaigns == prepared.info.campaigns)
        #expect(prepared.frequencyChecker != nil)
    }

    @Test
    func testPrepareDeferredAudienceMismatchResult() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .deferred(
                DeferredAutomationData(
                    url: URL(string: "example://")!,
                    retryOnTimeOut: false,
                    type: .inAppMessage
                )
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .skip
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        await self.deferredResolver.onData { request in
            let data = try! AirshipJSON.wrap([
                "audience_match": false
            ]).toData()
            return .success(data)
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        #expect(result.isSkipped)
    }

    @Test
    func testPrepareDeferredMissBehaviorOverridesSchedule() async throws {
        let result = try await prepareDeferredAudienceMiss(
            scheduleMissBehavior: .skip,
            deferredMissBehavior: .cancel
        )

        #expect(result.isCancelled)
        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: "deferred-miss",
                sharedIDs: [],
                triggerID: "trigger-1",
                variantAudienceID: nil,
                result: .audienceMiss,
                cancel: true
            )
        ])
    }

    @Test
    func testPrepareDeferredMissBehaviorSkipRecordsNothing() async throws {
        let result = try await prepareDeferredAudienceMiss(
            scheduleMissBehavior: .penalize,
            deferredMissBehavior: .skip
        )

        /// The ledger has to follow the behavior that was applied, not the schedule's.
        #expect(result.isSkipped)
        #expect(await self.ledger.recorded.isEmpty)
    }

    @Test
    func testPrepareDeferredWithoutMissBehaviorKeepsScheduleBehavior() async throws {
        let result = try await prepareDeferredAudienceMiss(
            scheduleMissBehavior: .penalize,
            deferredMissBehavior: nil
        )

        #expect(result.isPenalize)
        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: "deferred-miss",
                sharedIDs: [],
                triggerID: "trigger-1",
                variantAudienceID: nil,
                result: .audienceMiss,
                cancel: false
            )
        ])
    }

    @Test
    func testPrepareDeferredTimeoutWithoutRetryRecordsAudienceMiss() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: "deferred-timeout",
            data: .deferred(
                DeferredAutomationData(
                    url: URL(string: "example://")!,
                    retryOnTimeOut: false,
                    type: .inAppMessage
                )
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date()
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contact ID" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }
        await self.deferredResolver.onData { _ in .timedOut }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString,
            triggerID: "trigger-1"
        )

        #expect(result.isPenalize)
        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: "deferred-timeout",
                sharedIDs: [],
                triggerID: "trigger-1",
                variantAudienceID: nil,
                result: .audienceMiss,
                cancel: false
            )
        ])
    }

    /// Prepares a deferred schedule whose local audience matches but whose deferred
    /// response reports an audience miss, carrying `deferredMissBehavior` when one is
    /// provided.
    private func prepareDeferredAudienceMiss(
        scheduleMissBehavior: AutomationAudience.MissBehavior,
        deferredMissBehavior: AutomationAudience.MissBehavior?
    ) async throws -> SchedulePrepareResult {
        let automationSchedule = AutomationSchedule(
            identifier: "deferred-miss",
            data: .deferred(
                DeferredAutomationData(
                    url: URL(string: "example://")!,
                    retryOnTimeOut: false,
                    type: .inAppMessage
                )
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: scheduleMissBehavior
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contact ID" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }
        self.audienceChecker.onEvaluate = { _, _, _ in .match }

        await self.deferredResolver.onData { _ in
            var body: [String: Any] = ["audience_match": false]
            if let deferredMissBehavior {
                body["miss_behavior"] = deferredMissBehavior.rawValue
            }
            return .success(try! AirshipJSON.wrap(body).toData())
        }

        return await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString,
            triggerID: "trigger-1"
        )
    }

    @Test
    func testPrepareDeferredAISuppressionOverridesSchedule() async throws {
        let scheduleSuppression = AutomationAISuppression(
            condition: "from the schedule",
            subjectHints: nil,
            missBehavior: .skip
        )

        let deferredSuppression = AutomationAISuppression(
            condition: "from the deferred response",
            subjectHints: ["tier": "gold"],
            missBehavior: .penalize
        )

        let prepared = try await prepareDeferredMessage(
            scheduleAISuppression: scheduleSuppression,
            deferredAISuppression: deferredSuppression
        )

        #expect(prepared.info.aiSuppression == deferredSuppression)
    }

    @Test
    func testPrepareDeferredAISuppressionWithoutScheduleConfig() async throws {
        let deferredSuppression = AutomationAISuppression(
            condition: "from the deferred response",
            subjectHints: nil,
            missBehavior: nil
        )

        let prepared = try await prepareDeferredMessage(
            scheduleAISuppression: nil,
            deferredAISuppression: deferredSuppression
        )

        #expect(prepared.info.aiSuppression == deferredSuppression)
    }

    @Test
    func testPrepareDeferredWithoutAISuppressionKeepsScheduleConfig() async throws {
        let scheduleSuppression = AutomationAISuppression(
            condition: "from the schedule",
            subjectHints: nil,
            missBehavior: .skip
        )

        let prepared = try await prepareDeferredMessage(
            scheduleAISuppression: scheduleSuppression,
            deferredAISuppression: nil
        )

        #expect(prepared.info.aiSuppression == scheduleSuppression)
    }

    /// Prepares a deferred in-app message schedule, resolving the deferred with a
    /// response that carries `deferredAISuppression` when one is provided.
    private func prepareDeferredMessage(
        scheduleAISuppression: AutomationAISuppression?,
        deferredAISuppression: AutomationAISuppression?
    ) async throws -> PreparedSchedule {
        let message = InAppMessage(
            name: "some name",
            displayContent: .custom(.string("custom")),
            source: .remoteData
        )

        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .deferred(
                DeferredAutomationData(
                    url: URL(string: "example://")!,
                    retryOnTimeOut: false,
                    type: .inAppMessage
                )
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            aiSuppression: scheduleAISuppression
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return self.deviceInfoProvider.stableContactInfo.contactID
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }
        self.audienceChecker.onEvaluate = { _, _, _ in .match }

        await self.deferredResolver.onData { _ in
            var body: [String: Any] = [
                "audience_match": true,
                "message": message
            ]
            if let deferredAISuppression {
                body["ai_suppression"] = deferredAISuppression
            }
            return .success(try! AirshipJSON.wrap(body).toData())
        }

        let preparedData = self.preparedMessageData!
        self.messagePreparer.prepareBlock = { _, _ in preparedData }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record("Expected the schedule to prepare, got \(result)")
            throw AirshipErrors.error("not prepared")
        }

        return prepared
    }

    @Test
    func testExperiements() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            frequencyConstraintIDs: ["constraint"]
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let checker = TestFrequencyChecker()
        await self.frequencyLimits.setCheckerBlock { _ in
            return checker
        }

        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(.inAppMessage(message) == automationSchedule.data)
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(automationSchedule.campaigns == info.campaigns)
            #expect("contact ID" == info.contactID)

            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(automationSchedule.identifier == prepared.info.scheduleID)
        #expect(automationSchedule.campaigns == prepared.info.campaigns)
        #expect(prepared.data == .inAppMessage(preparedData))
        #expect(prepared.frequencyChecker != nil)
    }

    @Test
    func testExperiments() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns",
            messageType: "some message type"
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let experimentResult = ExperimentResult(
            channelID: "some channel",
            contactID: "contact ID",
            isMatch: true,
            reportingMetadata: [AirshipJSON.string("reporting")]
        )

        self.experiments.onEvaluate = { info, provider in
            let contactID = await provider.stableContactInfo.contactID
            #expect(
                info ==
                MessageInfo(
                    messageType: automationSchedule.messageType!,
                    campaigns: automationSchedule.campaigns
                )
            )
            #expect(contactID == "contact ID")
            return experimentResult
        }
        
        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(experimentResult == info.experimentResult)
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(experimentResult == prepared.info.experimentResult)
    }

    @Test
    func testExperimentsDefaultMessageType() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            campaigns: "campaigns"
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        let experimentResult = ExperimentResult(
            channelID: "some channel",
            contactID: "contact ID",
            isMatch: true,
            reportingMetadata: [AirshipJSON.string("reporting")]
        )

        self.experiments.onEvaluate = { info, provider in
            let contactID = await provider.stableContactInfo.contactID
            #expect(
                info ==
                MessageInfo(
                    messageType: "transactional",
                    campaigns: automationSchedule.campaigns
                )
            )
            #expect(contactID == "contact ID")
            return experimentResult
        }

        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(automationSchedule.identifier == info.scheduleID)
            #expect(experimentResult == info.experimentResult)
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(experimentResult == prepared.info.experimentResult)
    }

    @Test
    func testByPassExperiments() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            bypassHoldoutGroups: true,
            campaigns: "campaigns",
            messageType: "some message type"
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        self.experiments.onEvaluate = { info, provider in
            Issue.record()
            return nil
        }

        let preparedData = self.preparedMessageData!

        self.messagePreparer.prepareBlock = { message, info in
            #expect(info.experimentResult == nil)
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(prepared.info.experimentResult == nil)
    }

    @Test
    func testByPassExperimentsActions() async throws {
        let automationSchedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .actions(
                AirshipJSON.string("payload")
            ),
            triggers: [],
            created: Date(),
            lastUpdated: Date(),
            audience: AutomationAudience(
                audienceSelector: DeviceAudienceSelector(),
                missBehavior: .penalize
            ),
            bypassHoldoutGroups: false, // even if false
            campaigns: "campaigns",
            messageType: "some message type"
        )

        self.remoteDataAccess.contactIDBlock = { _ in
            return "contact ID"
        }

        self.remoteDataAccess.requiresUpdateBlock = { _ in
            return false
        }

        self.remoteDataAccess.bestEffortRefreshBlock = { _ in
            return true
        }

        self.audienceChecker.onEvaluate = { _, _, _ in
            return .match
        }

        self.experiments.onEvaluate = { info, provider in
            Issue.record()
            return nil
        }

        self.actionPreparer.prepareBlock = { actions, info in
            #expect(info.experimentResult == nil)
            return actions
        }

        let result = await self.preparer.prepare(
            schedule: automationSchedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }

        #expect(prepared.info.experimentResult == nil)
    }

    /// Same fixture as AudienceHashSelectorTest.testBoundaries: this hash prefix and
    /// contactID resolve to bucket 9908 of 16384 via farm hash.
    private func makeVariantAudienceJSON(
        audienceSubset: (min: UInt64, max: UInt64),
        holdoutSubset: (min: UInt64, max: UInt64)? = nil,
        reportingContext: String? = nil,
        id: String = "iteration-1"
    ) -> String {
        let holdoutJSON: String = if let holdoutSubset {
            """
            , "holdout_subset": { "min_hash_bucket": \(holdoutSubset.min), "max_hash_bucket": \(holdoutSubset.max) }
            """
        } else {
            ""
        }

        let reportingContextJSON: String = if let reportingContext {
            """
            , "reporting_context": \(reportingContext)
            """
        } else {
            ""
        }

        return """
        {
            "id": "\(id)",
            "audience_hash": {
                "hash_prefix": "686f2c15-cf8c-47a6-ae9f-e749fc792a9d:",
                "num_hash_buckets": 16384,
                "hash_identifier": "contact",
                "hash_algorithm": "farm_hash"
            },
            "audience_subset": { "min_hash_bucket": \(audienceSubset.min), "max_hash_bucket": \(audienceSubset.max) }
            \(holdoutJSON)
            \(reportingContextJSON)
        }
        """
    }

    private func variantAudienceSchedule(json: String) throws -> AutomationSchedule {
        var schedule = AutomationSchedule(
            identifier: UUID().uuidString,
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            ),
            triggers: []
        )
        schedule.variantAudience = try JSONDecoder().decode(VariantAudience.self, from: Data(json.utf8))
        return schedule
    }

    @Test
    func testVariantAudienceMatched() async throws {
        let schedule = try variantAudienceSchedule(
            json: makeVariantAudienceJSON(audienceSubset: (9908, 9908))
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contactId" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }

        let preparedData = self.preparedMessageData!
        self.messagePreparer.prepareBlock = { message, info in
            #expect(info.variantAudienceResult == VariantAudienceResult(outcome: .matched))
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: schedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(prepared.info.variantAudienceResult == VariantAudienceResult(outcome: .matched))
        #expect(prepared.info.variantAudienceID == "iteration-1")
    }

    @Test
    func testNoVariantAudienceStampsNoVariantAudienceID() async throws {
        let schedule = AutomationSchedule(
            identifier: UUID().uuidString,
            triggers: [],
            data: .inAppMessage(
                InAppMessage(name: "name", displayContent: .custom(.null))
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in nil }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }

        let preparedData = self.preparedMessageData!
        self.messagePreparer.prepareBlock = { _, _ in preparedData }

        let result = await self.preparer.prepare(
            schedule: schedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(prepared.info.variantAudienceID == nil)
    }

    @Test
    func testAudienceMissRecordsVariantAudienceID() async throws {
        var schedule = try variantAudienceSchedule(
            json: makeVariantAudienceJSON(audienceSubset: (9908, 9908), id: "iteration-3")
        )
        schedule.audience = AutomationAudience(
            audienceSelector: DeviceAudienceSelector(),
            missBehavior: .penalize
        )

        self.remoteDataAccess.contactIDBlock = { _ in nil }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }
        self.audienceChecker.onEvaluate = { _, _, _ in .miss }

        let result = await self.preparer.prepare(
            schedule: schedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString,
            triggerID: "trigger-1"
        )

        #expect(result.isPenalize)
        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: schedule.identifier,
                sharedIDs: [],
                triggerID: "trigger-1",
                variantAudienceID: "iteration-3",
                result: .audienceMiss,
                cancel: false
            )
        ])
    }

    @Test
    func testVariantAudienceHoldout() async throws {
        let schedule = try variantAudienceSchedule(
            json: makeVariantAudienceJSON(audienceSubset: (0, 0), holdoutSubset: (9908, 9908))
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contactId" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }

        let preparedData = self.preparedMessageData!
        self.messagePreparer.prepareBlock = { _, _ in
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: schedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(prepared.info.variantAudienceResult == VariantAudienceResult(outcome: .holdout))
    }

    @Test
    func testVariantAudienceMiss() async throws {
        let schedule = try variantAudienceSchedule(
            json: makeVariantAudienceJSON(audienceSubset: (0, 0))
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contactId" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }

        let preparedData = self.preparedMessageData!
        self.messagePreparer.prepareBlock = { _, _ in
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: schedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(prepared.info.variantAudienceResult == VariantAudienceResult(outcome: .variantMiss))
    }

    @Test
    func testVariantAudienceCarriesReportingContext() async throws {
        let schedule = try variantAudienceSchedule(
            json: makeVariantAudienceJSON(
                audienceSubset: (9908, 9908),
                reportingContext: #"{"foo": "bar"}"#
            )
        )

        self.remoteDataAccess.contactIDBlock = { _ in "contactId" }
        self.remoteDataAccess.requiresUpdateBlock = { _ in false }
        self.remoteDataAccess.bestEffortRefreshBlock = { _ in true }

        let preparedData = self.preparedMessageData!
        self.messagePreparer.prepareBlock = { _, _ in
            return preparedData
        }

        let result = await self.preparer.prepare(
            schedule: schedule,
            triggerContext: triggerContext,
            triggerSessionID: UUID().uuidString
        )

        guard case .prepared(let prepared) = result else {
            Issue.record()
            return
        }
        #expect(
            prepared.info.variantAudienceResult == VariantAudienceResult(
                outcome: .matched,
                reportingContext: try AirshipJSON.wrap(["foo": "bar"])
            )
        )
    }
}


/// A delegate outcome, independent of the delegate's data type, for parameterized tests.
enum DelegateOutcome: CaseIterable, Sendable {
    case suppressedCancel
    case suppressedPenalize
    case suppressedSkip
    /// A plain cancel, e.g. a layout that fails to parse.
    case cancel
    case penalize

    func delegateResult<T: Sendable>() -> DelegatePreparerResult<T> {
        return switch self {
        case .suppressedCancel: .suppressed(.cancel)
        case .suppressedPenalize: .suppressed(.penalize)
        case .suppressedSkip: .suppressed(.skip)
        case .cancel: .cancel
        case .penalize: .penalize
        }
    }

    /// The `cancel` flag of the recorded `audience_miss`, or nil when nothing is recorded.
    var recordedCancel: Bool? {
        return switch self {
        case .suppressedCancel: true
        case .suppressedPenalize: false
        case .suppressedSkip, .cancel, .penalize: nil
        }
    }

    var expectsCancelled: Bool {
        return self == .suppressedCancel || self == .cancel
    }
}

final class TestPreparerDelegate<In: Sendable, Out: Sendable>: AutomationPreparerDelegate, @unchecked Sendable {
    typealias PrepareDataIn = In
    typealias PrepareDataOut = Out

    var cancelledCalled: Bool = false
    var cancelledBlock: (@Sendable (String) async -> Void)?

    func cancelled(scheduleID: String) async {
        cancelledCalled = true
        await cancelledBlock!(scheduleID)
    }

    var prepareCalled: Bool = false
    var prepareBlock: (@Sendable (In, PreparedScheduleInfo) async -> Out)?

    /// Returned instead of calling `prepareBlock` when set.
    var outcome: DelegatePreparerResult<Out>?

    func prepare(data: In, preparedScheduleInfo: PreparedScheduleInfo) async throws -> DelegatePreparerResult<Out> {
        prepareCalled = true
        if let outcome { return outcome }
        return .prepared(await prepareBlock!(data, preparedScheduleInfo))
    }
}




extension SchedulePrepareResult {
    var isInvalidate: Bool {
        switch (self) {
        case .invalidate: return true
        default: return false
        }
    }

    var isPrepared: Bool {
        switch (self) {
        case .prepared(_): return true
        default: return false
        }
    }

    var isCancelled: Bool {
        switch (self) {
        case .cancel: return true
        default: return false
        }
    }

    var isSkipped: Bool {
        switch (self) {
        case .skip: return true
        default: return false
        }
    }

    var isPenalize: Bool {
        switch (self) {
        case .penalize: return true
        default: return false
        }
    }
}


final class TestDeviceInfoProvider: AudienceDeviceInfoProvider, @unchecked Sendable {
    var sdkVersion: String = "1.0.0"


    var isAirshipReady: Bool = false

    var tags: Set<String> = Set()

    var isChannelCreated: Bool = true

    var channelID: String = UUID().uuidString

    var locale: Locale = Locale.current

    var appVersion: String?
    var appBuildVersion: String?

    var permissions: [AirshipCore.AirshipPermission : AirshipCore.AirshipPermissionStatus] = [:]

    var isUserOptedInPushNotifications: Bool = false

    var analyticsEnabled: Bool = false

    var installDate: Date = Date()

    var stableContactInfo: StableContactInfo

    init(contactID: String = UUID().uuidString) {
        self.stableContactInfo = StableContactInfo(contactID: contactID)
    }

}
