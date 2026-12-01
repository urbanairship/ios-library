/* Copyright Airship and Contributors */

import Testing
@_spi(AirshipInternal) import AirshipBasement
import Foundation
@testable @_spi(AirshipInternal) import AirshipAutomation
@_spi(AirshipInternal) import AirshipCore
@_spi(AirshipInternal) import AirshipScenes
import UIKit

@MainActor
struct InAppMessageAutomationExecutorTest {

    private let sceneManager: TestSceneManager = TestSceneManager()
    private let assetManager: TestAssetManager = TestAssetManager()
    private let analyticsFactory: TestAnalyticsFactory = TestAnalyticsFactory()
    private let conditionsChangedNotifier: ScheduleConditionsChangedNotifier
    private let analytics: TestInAppMessageAnalytics = TestInAppMessageAnalytics()
    private let actionRunner: TestInAppActionRunner = TestInAppActionRunner()
    private let ledger: TestAutomationLedger = TestAutomationLedger()
    private let displayAdapter: TestDisplayAdapter
    private let appStateTracker: TestAppStateTracker


    private let preparedInfo: PreparedScheduleInfo = PreparedScheduleInfo(
        scheduleID: UUID().uuidString,
        productID: UUID().uuidString,
        campaigns: .string(UUID().uuidString),
        contactID: UUID().uuidString,
        reportingContext: .string(UUID().uuidString),
        triggerSessionID: UUID().uuidString,
        priority: 0
    )

    private let displayCoordinator: TestDisplayCoordinator
    private let preparedData: PreparedInAppMessageData!
    private let executor: InAppMessageAutomationExecutor

    init() async throws {
        self.displayAdapter = TestDisplayAdapter()
        self.conditionsChangedNotifier = ScheduleConditionsChangedNotifier()
        self.displayCoordinator = TestDisplayCoordinator()
        let appStateTracker = TestAppStateTracker()
        appStateTracker.currentState = .active
        self.appStateTracker = appStateTracker
        self.preparedData = PreparedInAppMessageData(
            message: InAppMessage(
                name: "",
                displayContent: .custom(.string("")),
                actions: "actions payload"
            ),
            displayAdapter: self.displayAdapter,
            displayCoordinator: self.displayCoordinator,
            analytics: analytics,
            actionRunner: actionRunner
        )

        self.executor = InAppMessageAutomationExecutor(
            sceneManager: sceneManager,
            assetManager: assetManager,
            analyticsFactory: analyticsFactory,
            scheduleConditionsChangedNotifier: conditionsChangedNotifier,
            ledger: ledger,
            appStateTracker: appStateTracker
        )

        let analytics = self.analytics
        self.analyticsFactory.setOnMake { _, _ in
            analytics
        }
    }

    @Test
    func testIsReady() {
        self.displayAdapter.isReady = true
        self.displayCoordinator.isReady = true
        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .ready
        )
    }

    @Test
    func testNotReadyAdapter() {
        self.displayAdapter.isReady = false
        self.displayCoordinator.isReady = true
        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .notReady
        )
    }

    @Test
    func testNotReadyCoordinator() {
        self.displayAdapter.isReady = true
        self.displayCoordinator.isReady = false
        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .notReady
        )
    }

    @Test(arguments: [VariantAudience.Outcome.holdout, .variantMiss])
    func testReadyIgnoresCoordinatorForVariantNoMessage(outcome: VariantAudience.Outcome) {
        self.displayAdapter.isReady = true
        self.displayCoordinator.isReady = false

        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: outcome)

        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .ready
        )
    }

    @Test(arguments: [VariantAudience.Outcome.holdout, .variantMiss])
    func testVariantNoMessageWaitsForActiveApp(outcome: VariantAudience.Outcome) {
        self.displayAdapter.isReady = true
        self.displayCoordinator.isReady = true
        self.appStateTracker.currentState = .background

        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: outcome)

        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .notReady
        )
    }

    @Test
    func testVariantNoMessageNotifiesWhenAppActivatesBeforeTheWaitStarts() async throws {
        self.displayAdapter.isReady = true
        self.appStateTracker.currentState = .background

        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: .holdout)

        let notifier = self.conditionsChangedNotifier
        var notified = false
        Task { @MainActor in
            await notifier.wait()
            notified = true
        }
        await Task.yield()

        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .notReady
        )
        self.appStateTracker.currentState = .active

        for _ in 0..<50 where !notified {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(notified)
    }

    @Test
    func testIsReadyDelegate() {
        self.displayAdapter.isReady = true
        self.displayCoordinator.isReady = true

        let delegate = TestDisplayDelegate()
        delegate.onIsReady = { [preparedData, preparedInfo] message, scheduleID in
            #expect(message == preparedData!.message)
            #expect(scheduleID == preparedInfo.scheduleID)
            return true
        }
        self.executor.displayDelegate = delegate

        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .ready
        )

        delegate.onIsReady = { [preparedData, preparedInfo] message, scheduleID in
            #expect(message == preparedData!.message)
            #expect(scheduleID == preparedInfo.scheduleID)
            return false
        }

        #expect(
            self.executor.isReady(data: preparedData, preparedScheduleInfo: preparedInfo) == .notReady
        )
    }

    @Test
    func testInterrupted() async throws {
        let schedule = AutomationSchedule(
            identifier: preparedInfo.scheduleID,
            triggers: [],
            data: .inAppMessage(preparedData.message)
        )

        let behavior = await self.executor.interrupted(schedule: schedule, preparedScheduleInfo: preparedInfo)
        #expect(behavior == .finish)

        let cleared = await self.assetManager.cleared
        #expect([self.preparedInfo.scheduleID] == cleared)
        #expect(analytics.events.first!.0.name == ThomasLayoutResolutionEvent.interrupted().name)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .interrupted,
                cancel: false
            )
        ])
    }

    @Test
    func testInterruptedEmbedded() async throws {
        let airshipLayout = """
        {
          "version":1,
          "presentation":{
             "type":"embedded",
             "embedded_id":"home_banner",
             "default_placement":{
                "size":{
                   "width":"50%",
                   "height":"50%"
                }
             }
          },
          "view":{
             "type":"container",
             "items":[]
          }
        }
        """

        let embeddedMessage = InAppMessage(
            name: "embedded",
            displayContent: .airshipLayout(
                try JSONDecoder().decode(AirshipLayout.self, from: airshipLayout.data(using: .utf8)!)
            )
        )
        let schedule = AutomationSchedule(
            identifier: preparedInfo.scheduleID,
            triggers: [],
            data: .inAppMessage(embeddedMessage)
        )

        let behavior = await self.executor.interrupted(schedule: schedule, preparedScheduleInfo: preparedInfo)
        #expect(behavior == .retry)

        // A retry may still resolve later, so nothing is spent yet.
        #expect(await self.ledger.recorded.isEmpty)
    }

    @Test
    func testInterruptedEmbeddedPushAction() async throws {
        let airshipLayout = """
        {
          "version":1,
          "presentation":{
             "type":"embedded",
             "embedded_id":"home_banner",
             "default_placement":{
                "size":{
                   "width":"50%",
                   "height":"50%"
                }
             }
          },
          "view":{
             "type":"container",
             "items":[]
          }
        }
        """

        let embeddedMessage = InAppMessage(
            name: "embedded",
            displayContent: .airshipLayout(
                try JSONDecoder().decode(AirshipLayout.self, from: airshipLayout.data(using: .utf8)!)
            ),
            source: .pushAction
        )
        let schedule = AutomationSchedule(
            identifier: preparedInfo.scheduleID,
            triggers: [],
            data: .inAppMessage(embeddedMessage)
        )

        let behavior = await self.executor.interrupted(schedule: schedule, preparedScheduleInfo: preparedInfo)
        #expect(behavior == .finish)
        #expect(await self.assetManager.cleared == [self.preparedInfo.scheduleID])
    }

    @Test
    func testExecute() async throws  {
        self.displayAdapter.onDisplay = { [preparedData] displayTarget, incomingAnalytics in
            #expect(preparedData!.analytics === incomingAnalytics)
            return .finished
        }

        let result =  try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)
        #expect(self.displayAdapter.displayed)
        #expect(result == .finished)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .succeeded,
                cancel: false
            )
        ])
    }

    @Test(arguments: [true, false])
    func testExecuteDroppedRecordsNothing(cancel: Bool) async throws  {
        self.displayAdapter.onDisplay = { _, _ in
            return .dropped(cancel: cancel)
        }

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)
        #expect(self.displayAdapter.displayed)
        #expect(result == (cancel ? .cancel : .finished))
        #expect(self.actionRunner.actionPayloads.isEmpty)
        #expect(await self.ledger.recorded.isEmpty)
    }

    @Test
    func testExecuteInControlGroup() async throws  {
        let scene = TestScene()
        self.sceneManager.onScene = { [preparedData] message in
            #expect(message == preparedData!.message)
            return scene
        }

        let experimentResult = ExperimentResult(
            channelID: "some channel",
            contactID: "some contact",
            isMatch: true,
            reportingMetadata: []
        )
        var preparedInfo = preparedInfo
        preparedInfo.experimentResult = experimentResult

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        #expect(analytics.events.first!.0.name == ThomasLayoutResolutionEvent.control(experimentResult: experimentResult).name)
        #expect(!(self.displayAdapter.displayed))
        #expect(result == .finished)
        #expect(self.actionRunner.actionPayloads.isEmpty)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .holdout,
                cancel: false
            )
        ])
    }

    @Test
    func testExecuteVariantControlRecordsVariantAudienceID() async throws {
        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: .holdout)
        preparedInfo.variantAudienceID = "iteration-1"

        _ = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: "iteration-1",
                result: .variantControl,
                cancel: false
            )
        ])
    }

    @Test
    func testExecuteVariantControl() async throws {
        let scene = TestScene()
        self.sceneManager.onScene = { [preparedData] message in
            #expect(message == preparedData!.message)
            return scene
        }

        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: .holdout)

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        let expected = ThomasLayoutResolutionEvent.variantControl()
        #expect(analytics.events.first!.0.name == expected.name)
        #expect(try AirshipJSON.wrap(analytics.events.first!.0.data) == AirshipJSON.wrap(expected.data))
        #expect(!(self.displayAdapter.displayed))
        #expect(result == .finished)
        #expect(self.actionRunner.actionPayloads.isEmpty)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .variantControl,
                cancel: false
            )
        ])
    }

    @Test
    func testExecuteVariantMiss() async throws {
        let scene = TestScene()
        self.sceneManager.onScene = { [preparedData] message in
            #expect(message == preparedData!.message)
            return scene
        }

        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: .variantMiss)

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        let expected = ThomasLayoutResolutionEvent.variantMiss()
        #expect(analytics.events.first!.0.name == expected.name)
        #expect(try AirshipJSON.wrap(analytics.events.first!.0.data) == AirshipJSON.wrap(expected.data))
        #expect(!(self.displayAdapter.displayed))
        #expect(result == .finished)
        #expect(self.actionRunner.actionPayloads.isEmpty)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .variantMiss,
                cancel: false
            )
        ])
    }

    @Test(arguments: [VariantAudience.Outcome.holdout, .variantMiss])
    func testExecuteVariantNoMessageSkipsDisplayLock(outcome: VariantAudience.Outcome) async throws {
        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: outcome)

        _ = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        #expect(self.displayCoordinator.willDisplayCount == 0)
        #expect(self.displayCoordinator.finishedDisplayingCount == 0)
    }

    @Test
    func testExecuteTakesDisplayLock() async throws {
        self.displayAdapter.onDisplay = { _, _ in .finished }

        _ = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        #expect(self.displayCoordinator.willDisplayCount == 1)
        #expect(self.displayCoordinator.finishedDisplayingCount == 1)
    }

    @Test
    func testExecuteVariantMatchedDisplaysNormally() async throws {
        self.displayAdapter.onDisplay = { [preparedData] displayTarget, incomingAnalytics in
            #expect(preparedData!.analytics === incomingAnalytics)
            return .finished
        }

        var preparedInfo = preparedInfo
        preparedInfo.variantAudienceResult = VariantAudienceResult(outcome: .matched)

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)
        #expect(self.displayAdapter.displayed)
        #expect(result == .finished)

        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .succeeded,
                cancel: false
            )
        ])
    }

    @Test
    func testExecuteDisplayAdapter() async throws  {
        let delegate = TestDisplayDelegate()
        self.executor.displayDelegate = delegate

        delegate.onWillDisplay = { [preparedData, preparedInfo] message, scheduleID in
            #expect(message == preparedData!.message)
            #expect(scheduleID == preparedInfo.scheduleID)
        }

        delegate.onFinishedDisplaying = { [preparedData, preparedInfo] message, scheduleID in
            #expect(message == preparedData!.message)
            #expect(scheduleID == preparedInfo.scheduleID)
        }

        self.sceneManager.onScene = { _ in
            return TestScene()
        }

        self.displayAdapter.onDisplay = { _, _ in
            #expect(delegate.onWillDisplayCalled)
            #expect(!(delegate.onFinishedDisplayingCalled))
            return .finished
        }

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)
        #expect(delegate.onWillDisplayCalled)
        #expect(delegate.onWillDisplayCalled)
        #expect(self.displayAdapter.displayed)
        #expect(result == .finished)
    }

    @Test
    func testExecuteDisplayException() async throws  {
        let scene = TestScene()
        self.sceneManager.onScene = { [preparedData] message in
            #expect(message == preparedData!.message)
            return scene
        }

        let analytics = TestInAppMessageAnalytics()
        self.analyticsFactory.onMake = { [preparedData, preparedInfo] incomingInfo, incomingMessage in
            #expect(incomingInfo == preparedInfo)
            #expect(incomingMessage == preparedData!.message)
            return analytics
        }


        self.displayAdapter.onDisplay = { incomingScene, incomingAnalytics in
            throw AirshipErrors.error("Failed")
        }

        let result =  try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        #expect(self.displayAdapter.displayed)
        #expect(result == .cancel)
        #expect(self.actionRunner.actionPayloads.isEmpty)
        #expect(await self.ledger.recorded.isEmpty)
    }

    @Test
    func testAdditionalAudienceCheckMiss() async throws  {
        self.displayAdapter.onDisplay = { incomingScene, incomingAnalytics in
            throw AirshipErrors.error("Failed")
        }
        var preparedInfo = preparedInfo
        preparedInfo.additionalAudienceCheckResult = false

        let result =  try await self.executor.execute(
            data: preparedData,
            preparedScheduleInfo: preparedInfo
        )

        #expect(analytics.events.first!.0.name == ThomasLayoutResolutionEvent.audienceExcluded().name)
        #expect(!(self.displayAdapter.displayed))
        #expect(result == .finished)
        #expect(self.actionRunner.actionPayloads.isEmpty)
        #expect(await self.ledger.recorded == [
            .execution(
                scheduleID: preparedInfo.scheduleID,
                sharedIDs: [],
                triggerID: nil,
                variantAudienceID: nil,
                result: .audienceMiss,
                cancel: false
            )
        ])
    }

    @Test
    func testDisplayTargetNoScene() async throws  {
        self.sceneManager.onScene = { _ in
            throw AirshipErrors.error("Fail")
        }

        self.displayAdapter.onDisplay = { displayTarget, _ in
            _ = try displayTarget.sceneProvider()
            return .cancel
        }

        let result = try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)
        #expect(result == .cancel)
    }

    @Test
    func testExecuteCancel() async throws  {

        self.displayAdapter.onDisplay = { [preparedData] displayTarget, incomingAnalytics in
            #expect(preparedData!.analytics === incomingAnalytics)
            return .cancel
        }

        let result =  try await self.executor.execute(data: preparedData, preparedScheduleInfo: preparedInfo)

        #expect(self.displayAdapter.displayed)
        #expect(result == .cancel)
        #expect(self.actionRunner.actionPayloads.first!.0 == self.preparedData.message.actions)
    }
}


fileprivate final class TestDisplayDelegate: InAppMessageDisplayDelegate, @unchecked Sendable {
    @MainActor
    init() {}

    @MainActor
    var onIsReady: ((InAppMessage, String) -> Bool)?

    @MainActor
    var onWillDisplay: ((InAppMessage, String) -> Void)?

    @MainActor
    var onWillDisplayCalled: Bool = false

    @MainActor
    var onFinishedDisplaying: ((InAppMessage, String) -> Void)?

    @MainActor
    var onFinishedDisplayingCalled: Bool = false

    @MainActor
    func isMessageReadyToDisplay(_ message: InAppMessage, scheduleID: String) -> Bool {
        return self.onIsReady!(message, scheduleID)
    }
    
    @MainActor
    func messageWillDisplay(_ message: InAppMessage, scheduleID: String) {
        self.onWillDisplay!(message, scheduleID)
        self.onWillDisplayCalled = true
    }
    
    @MainActor
    func messageFinishedDisplaying(_ message: InAppMessage, scheduleID: String) {
        self.onFinishedDisplaying!(message, scheduleID)
        self.onFinishedDisplayingCalled = true
    }
}

fileprivate final class TestScene: WindowSceneHolder {
    var scene: UIWindowScene {
        fatalError("not able to create a window scene")
    }
}

fileprivate final class TestSceneManager: InAppMessageSceneManagerProtocol, @unchecked Sendable {
    @MainActor
    init() {}

    var delegate: InAppMessageSceneDelegate?
    
    @MainActor
    var onScene: ((InAppMessage) throws -> TestScene)?

    func scene(forMessage: InAppMessage) throws -> WindowSceneHolder {
        return try self.onScene!(forMessage)
    }
}


final class TestAnalyticsFactory: InAppMessageAnalyticsFactoryProtocol, @unchecked Sendable {
    @MainActor
    init() {}

    func makeAnalytics(preparedScheduleInfo: PreparedScheduleInfo, message: InAppMessage) async -> any InAppMessageAnalyticsProtocol {
        return await self.onMake!(preparedScheduleInfo, message)
    }

    @MainActor
    var onMake: (@Sendable (PreparedScheduleInfo, InAppMessage) async -> any InAppMessageAnalyticsProtocol)?


    @MainActor
    func setOnMake(onMake: @escaping @Sendable (PreparedScheduleInfo, InAppMessage) -> InAppMessageAnalyticsProtocol) {
        self.onMake = onMake
    }
}
