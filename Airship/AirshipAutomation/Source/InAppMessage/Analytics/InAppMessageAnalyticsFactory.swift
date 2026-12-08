/* Copyright Airship and Contributors */

import Foundation

@_spi(AirshipInternal) import AirshipCore
@_spi(AirshipInternal) import AirshipScenes

protocol InAppMessageAnalyticsFactoryProtocol: Sendable {
    func makeAnalytics(
        preparedScheduleInfo: PreparedScheduleInfo,
        message: InAppMessage
    ) async -> any InAppMessageAnalyticsProtocol
}

struct InAppMessageAnalyticsFactory: InAppMessageAnalyticsFactoryProtocol {
    private let eventRecorder: ThomasLayoutEventRecorder
    private let displayHistoryStore: any MessageDisplayHistoryStoreProtocol
    private let displayImpressionRuleProvider: any InAppDisplayImpressionRuleProvider
    private let displayedEvents: AirshipAsyncChannel<InAppMessageDisplayedEvent>

    init(
        eventRecorder: ThomasLayoutEventRecorder,
        displayHistoryStore: any MessageDisplayHistoryStoreProtocol,
        displayImpressionRuleProvider: any InAppDisplayImpressionRuleProvider,
        displayedEvents: AirshipAsyncChannel<InAppMessageDisplayedEvent>
    ) {
        self.eventRecorder = eventRecorder
        self.displayHistoryStore = displayHistoryStore
        self.displayImpressionRuleProvider = displayImpressionRuleProvider
        self.displayedEvents = displayedEvents
    }

    func makeAnalytics(
        preparedScheduleInfo: PreparedScheduleInfo,
        message: InAppMessage
    ) async -> any InAppMessageAnalyticsProtocol {
        return InAppMessageAnalytics(
            preparedScheduleInfo: preparedScheduleInfo,
            message: message,
            displayImpressionRule: displayImpressionRuleProvider.impressionRules(
                for: message
            ),
            eventRecorder: eventRecorder,
            historyStore: displayHistoryStore,
            displayHistory: await self.displayHistoryStore.get(
                scheduleID: preparedScheduleInfo.scheduleID
            ),
            displayedEvents: displayedEvents
        )
    }
}
