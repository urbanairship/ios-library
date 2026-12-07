/* Copyright Airship and Contributors */

import Foundation

#if canImport(AirshipCore)
@_spi(AirshipInternal) import AirshipCore
#endif

// This is only called from an actor `AutomationTriggerProcessor`
final class PreparedTrigger {
    struct EventProcessResult {
        var triggerData: TriggerData
        var triggerResult: TriggerResult?
        var priority: Int
    }

    let date: any AirshipDateProtocol
    let scheduleID: String
    let executionType: TriggerExecutionType

    private(set) var triggerData: TriggerData
    private(set) var trigger: AutomationTrigger
    private(set) var isActive: Bool = false
    private(set) var startDate: Date?
    private(set) var endDate: Date?
    private(set) var priority: Int

    init(
        scheduleID: String,
        trigger: AutomationTrigger,
        type: TriggerExecutionType,
        startDate: Date?,
        endDate: Date?,
        triggerData: TriggerData?,
        priority: Int,
        date: any AirshipDateProtocol = AirshipDate.shared
    ) {
        self.scheduleID = scheduleID
        self.executionType = type
        self.date = date
        self.trigger = trigger
        self.startDate = startDate
        self.endDate = endDate

        self.triggerData = triggerData ?? TriggerData(
            scheduleID: scheduleID,
            triggerID: trigger.id
        )

        self.priority = priority
        self.trigger.removeStaleChildData(data: &self.triggerData)
    }

    func process(event: AutomationEvent) -> EventProcessResult? {
        guard self.isActive else {
            AirshipLogger.trace("Trigger skipped (inactive): schedule \(scheduleID) trigger \(trigger.id) type \(trigger.type) executionType \(executionType)")
            return nil
        }

        guard self.isWithingDateRange() else {
            AirshipLogger.trace("Trigger skipped (out of date range): schedule \(scheduleID) trigger \(trigger.id) type \(trigger.type)")
            return nil
        }

        var currentData = self.triggerData
        let match = self.trigger.matchEvent(event, data: &currentData, resetOnTrigger: true)

        guard currentData != self.triggerData || match?.isTriggered == true else {
            return nil
        }

        self.triggerData = currentData

        if match?.isTriggered == true {
            AirshipLogger.debug("Trigger fired: schedule \(scheduleID) trigger \(trigger.id) type \(trigger.type)")
        } else {
            AirshipLogger.trace("Trigger updated: schedule \(scheduleID) trigger \(trigger.id) type \(trigger.type) count \(currentData.count)/\(trigger.goal)")
        }

        return EventProcessResult(
            triggerData: triggerData,
            triggerResult: match?.isTriggered == true ? generateTriggerResult(eventData: event.eventData ?? .null) : nil,
            priority: self.priority
        )
    }

    func update(
        trigger: AutomationTrigger,
        startDate: Date?,
        endDate: Date?,
        priority: Int
    ) {
        self.trigger = trigger
        self.startDate = startDate
        self.endDate = endDate
        self.priority = priority
        self.trigger.removeStaleChildData(data: &triggerData)
    }

    func activate() {
        guard !self.isActive else { return }

        AirshipLogger.debug(
            "Trigger activated: schedule \(scheduleID) trigger \(trigger.id) type \(trigger.type) executionType \(executionType) count \(triggerData.count)/\(trigger.goal)"
        )

        self.isActive = true

        if self.executionType == .delayCancellation {
            self.triggerData.resetCount()
        }
    }

    func disable() {
        guard self.isActive else { return }
        AirshipLogger.debug(
            "Trigger disabled: schedule \(scheduleID) trigger \(trigger.id) type \(trigger.type) executionType \(executionType)"
        )
        self.isActive = false
    }

    private func generateTriggerResult(eventData: AirshipJSON) -> TriggerResult {
        return TriggerResult(
            scheduleID: self.scheduleID,
            triggerExecutionType: self.executionType,
            triggerInfo: TriggeringInfo(
                context: AirshipTriggerContext(
                    type: trigger.type,
                    goal: trigger.goal,
                    event: eventData),
                date: self.date.now,
                triggerID: self.trigger.id
            )
        )
    }

    private func isWithingDateRange() -> Bool {
        let now = self.date.now
        if let start = self.startDate, start > now {
            return false
        }

        if let end = self.endDate, end < now {
            return false
        }

        return true
    }
}

extension TriggerData {
    func childData(triggerID: String) -> TriggerData {
        guard let data = self.children[triggerID] else {
            return TriggerData(scheduleID: self.scheduleID, triggerID: triggerID, count: 0)
        }
        return data
    }
}

extension EventAutomationTrigger {
    fileprivate func matchEvent(_ event: AutomationEvent, data: inout TriggerData) -> MatchResult? {
        switch event {
        case .stateChanged(let state):
            return stateTriggerMatch(state: state, data: &data)
        case .event(let type, let eventData, let value):
            guard self.type == type else {
                return nil
            }
            guard isPredicateMatching(value: eventData) else {
                AirshipLogger.trace("Event trigger predicate no-match: trigger \(self.id) type \(self.type)")
                return nil
            }

            return evaluateResults(data: &data, increment: value)
        case .manualTriggerIncrement:
            return nil
        }
    }

    private func stateTriggerMatch(state: TriggerableState, data: inout TriggerData) -> MatchResult? {
        switch self.type {
        case .version:
            guard
                let versionUpdated = state.versionUpdated,
                versionUpdated != data.lastTriggerableState?.versionUpdated
            else {
                return nil
            }

            let versionObject = AirshipUtils.createVersionObject(
                versionName: versionUpdated,
                buildVersion: state.buildVersion,
                fromBuildVersion: state.fromBuildVersion,
                fromVersionName: state.fromVersionName
            )
            guard isPredicateMatching(value: versionObject) else {
                return nil
            }

            data.lastTriggerableState = state
            return evaluateResults(data: &data, increment: 1)
        case .activeSession:
            guard
                let appSessionID = state.appSessionID,
                    appSessionID != data.lastTriggerableState?.appSessionID
            else {
                return nil
            }

            data.lastTriggerableState = state
            return evaluateResults(data: &data, increment: 1)
        default:
           return nil
        }
    }

    private func isPredicateMatching(value: AirshipJSON?) -> Bool {
        guard let predicate = self.predicate else { return true }
        return predicate.evaluate(json: value ?? .null)
    }

    private func evaluateResults(
        data: inout TriggerData,
        increment: Double
    ) -> MatchResult {
        data.incrementCount(increment)
        return MatchResult(
            triggerID: self.id,
            isTriggered: data.count >= self.goal
        )
    }
}

extension ManualAutomationTrigger {
    fileprivate func matchEvent(_ event: AutomationEvent, data: inout TriggerData) -> MatchResult? {
        guard
            case .manualTriggerIncrement(let name, let value) = event,
            name == self.name
        else {
            return nil
        }

        data.incrementCount(value)
        return MatchResult(triggerID: self.id, isTriggered: data.count >= self.goal)
    }
}

extension CompoundAutomationTrigger {
    fileprivate func matchEvent(_ event: AutomationEvent, data: inout TriggerData) -> MatchResult? {

        let triggeredChildren = triggeredChildrenCount(data: data)

        var childResults = self.matchChildren(event: event, data: &data)

        // Resend state event if children is triggered for chain triggers
        if
            self.type == .chain,
            let state = data.lastTriggerableState,
            !event.isStateEvent,
            triggeredChildren != triggeredChildrenCount(data: data)  {

            childResults = self.matchChildren(event: .stateChanged(state: state), data: &data)
        } else if case .stateChanged(let state) = event {
            // Remember state on compound trigger level in order to be able to re-send it
            data.lastTriggerableState = state
        }

        switch self.type {
        case .and, .chain:
            let shouldIncrement = childResults.allSatisfy { result in
                result.isTriggered
            }

            if (shouldIncrement) {
                self.children.forEach { child in
                    // Only reset the child if its not sticky
                    if child.isSticky != true {
                        var childData = data.childData(triggerID: child.trigger.id)
                        childData.resetCount()
                        data.children[child.trigger.id] = childData
                    }
                }
                data.incrementCount(1.0)
            }

        case .or:
            let shouldIncrement = childResults.contains(
                where: { result in result.isTriggered }
            )

            if (shouldIncrement) {
                self.children.forEach { child in
                    var childData = data.childData(triggerID: child.trigger.id)

                    // Reset the child if it reached the goal or if we are resetting it
                    // on increment
                    if (childData.count >= child.trigger.goal || child.resetOnIncrement == true) {
                        childData.resetCount()
                    }

                    data.children[child.trigger.id] = childData
                }
                data.incrementCount(1.0)
            }
        }

        let result = MatchResult(triggerID: self.id, isTriggered: data.count >= self.goal)
        AirshipLogger.trace(
            "Compound trigger[\(self.type)] id \(self.id) count \(data.count)/\(self.goal) triggered \(result.isTriggered) childResults \(childResults.map { "\($0.triggerID.prefix(8)):\($0.isTriggered)" })"
        )
        return result
    }

    private func matchChildren(
        event: AutomationEvent,
        data: inout TriggerData
    ) -> [MatchResult] {
        var evaluateRemaining = true
        return children.enumerated().map { index, child in
            var childData = data.childData(triggerID: child.trigger.id)

            var matchResult: MatchResult?
            if evaluateRemaining {
                // Match the child without resetting it on trigger. We will process resets
                // after we get all the child results
                matchResult = child.trigger.matchEvent(event, data: &childData, resetOnTrigger: false)
            }

            let result = matchResult ?? MatchResult(
                triggerID: child.trigger.id,
                isTriggered: child.trigger.isTriggered(data: childData)
            )

            AirshipLogger.trace(
                "Compound child[\(index)] id \(child.trigger.id) type \(child.trigger.type) count \(childData.count)/\(child.trigger.goal) triggered \(result.isTriggered) evaluated \(evaluateRemaining)"
            )

            if self.type == .chain, evaluateRemaining, !result.isTriggered {
                AirshipLogger.debug("Chain stopped at child[\(index)] id \(child.trigger.id) type \(child.trigger.type) count \(childData.count)/\(child.trigger.goal)")
                evaluateRemaining = false
            }

            data.children[child.trigger.id] = childData
            return result
        }
    }

    func removeStaleChildData(data: inout TriggerData) {
        guard data.children.isEmpty else { return }

        var updatedData: [String: TriggerData] = [:]

        self.children.forEach { child in
            var childData = data.childData(triggerID: child.trigger.id)
            child.trigger.removeStaleChildData(data: &childData)
            updatedData[child.trigger.id] = childData
        }

        data.children = updatedData
    }

    private func triggeredChildrenCount(data: TriggerData) -> Int {
        return children
            .filter { child in
                guard let state = data.children[child.trigger.id] else { return false }
                return state.count >= child.trigger.goal
            }.count
    }
}

extension AutomationTrigger {

    fileprivate func matchEvent(
        _ event: AutomationEvent,
        data: inout TriggerData,
        resetOnTrigger: Bool
    ) -> MatchResult? {

        let result: MatchResult? = switch self {
        case .compound(let compoundTrigger):
            compoundTrigger.matchEvent(event, data: &data)
        case .event(let eventTrigger):
            eventTrigger.matchEvent(event, data: &data)
        case .manual(let manualTrigger):
            manualTrigger.matchEvent(event, data: &data)
        }

        if resetOnTrigger, result?.isTriggered == true {
            data.resetCount()
        }

        return result
    }

    func isTriggered(data: TriggerData) -> Bool {
        return data.count >= self.goal
    }


    func removeStaleChildData(data: inout TriggerData) {
        guard case .compound(let compoundTrigger) = self else {
            return
        }

        compoundTrigger.removeStaleChildData(data: &data)
    }
}

fileprivate struct MatchResult {
   fileprivate var triggerID: String
   fileprivate var isTriggered: Bool
}

fileprivate extension AutomationEvent {
    var isStateEvent: Bool {
        switch self {
        case .stateChanged: return true
        default: return false
        }
    }
}
