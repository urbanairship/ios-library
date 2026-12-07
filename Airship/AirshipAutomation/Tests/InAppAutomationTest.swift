/* Copyright Airship and Contributors */

import Testing
import Foundation

@testable @_spi(AirshipInternal)
import AirshipAutomation
@_spi(AirshipInternal) import AirshipCore

struct InAppAutomationTest {
    private let engine = TestAutomationEngine()
    private let privacyManager: TestPrivacyManager
    private let automation: DefaultInAppAutomation

    init() async {
        let dataStore = PreferenceDataStore(appKey: UUID().uuidString)
        let config = RuntimeConfig.testConfig()
        let privacyManager = TestPrivacyManager(
            dataStore: dataStore,
            config: config,
            defaultEnabledFeatures: .all
        )
        self.privacyManager = privacyManager
        self.automation = await DefaultInAppAutomation(
            engine: engine,
            inAppMessaging: TestInAppMessaging(),
            legacyInAppMessaging: TestLegacyInAppMessaging(),
            remoteData: TestRemoteData(),
            remoteDataSubscriber: TestRemoteDataSubscriber(),
            dataStore: dataStore,
            privacyManager: privacyManager,
            config: config
        )
    }

    @Test
    func testIncrementManualTrigger() {
        automation.incrementManualTrigger(name: "level-up")
        automation.incrementManualTrigger(name: "level-up", value: 2.5)

        #expect(engine.manualTriggerIncrements.value == [
            .init(name: "level-up", value: 1),
            .init(name: "level-up", value: 2.5)
        ])
    }

    @Test
    func testIncrementManualTriggerIgnoresInvalidValues() {
        automation.incrementManualTrigger(name: "level-up", value: 0)
        automation.incrementManualTrigger(name: "level-up", value: -1)
        automation.incrementManualTrigger(name: "level-up", value: .nan)
        automation.incrementManualTrigger(name: "level-up", value: .infinity)

        #expect(engine.manualTriggerIncrements.value.isEmpty)
    }

    @Test
    func testIncrementManualTriggerIgnoredWhenInAppAutomationDisabled() {
        privacyManager.disableFeatures(.inAppAutomation)
        automation.incrementManualTrigger(name: "level-up")

        #expect(engine.manualTriggerIncrements.value.isEmpty)
    }
}
