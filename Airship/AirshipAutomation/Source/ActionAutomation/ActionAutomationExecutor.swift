/* Copyright Airship and Contributors */

import Foundation

import AirshipCore

struct ActionAutomationExecutor: AutomationExecutorDelegate {
    typealias PrepareDataIn = AirshipJSON
    typealias PrepareDataOut = AirshipJSON
    typealias ExecutionData = AirshipJSON

    private let actionRunner: any AutomationActionRunnerProtocol
    private let ledger: any AutomationLedgerProtocol

    init(
        actionRunner: any AutomationActionRunnerProtocol = AutomationActionRunner(),
        ledger: any AutomationLedgerProtocol
    ) {
        self.actionRunner = actionRunner
        self.ledger = ledger
    }

    func isReady(data: AirshipJSON, preparedScheduleInfo: PreparedScheduleInfo) -> ScheduleReadyResult {
        return .ready
    }

    func execute(data: AirshipJSON, preparedScheduleInfo: PreparedScheduleInfo) async -> ScheduleExecuteResult {
        guard preparedScheduleInfo.additionalAudienceCheckResult else {
            // Spends the schedule's limit, same as a penalized audience miss.
            await self.recordExecution(preparedScheduleInfo, result: .audienceMiss)
            return .finished
        }

        await actionRunner.runActions(data, situation: .automation, metadata: [:])
        await self.recordExecution(preparedScheduleInfo, result: .succeeded)
        return .finished
    }

    private func recordExecution(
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

    func interrupted(schedule: AutomationSchedule, preparedScheduleInfo: PreparedScheduleInfo) async -> InterruptedBehavior {
        return .retry
    }
}
