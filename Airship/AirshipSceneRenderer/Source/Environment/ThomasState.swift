/* Copyright Airship and Contributors */

import Foundation
import Combine
@_spi(AirshipInternal) import AirshipBasement

@MainActor
final class ThomasState: ObservableObject {
    @Published private(set) var state: AirshipJSON = [:]

    private var subscriptions: Set<AnyCancellable> = []

    // Child State Objects
    private let formState: ThomasFormState?
    private let pagerState: PagerState?
    private let videoState: VideoState?
    private let mutableState: MutableState?
    private let asyncViewState: ThomasAsyncViewState?
    private let environmentState: ThomasEnvironmentState?
    private let gridState: ThomasGridState?
    private let subscriptionsState: SubscriptionsState?

    // On-device AI status source. Not a state object — its value is streamed from
    // the executor and bridged onto a publisher below.
    private let sceneAIExecutor: (any SceneAIExecutor)?
    private let aiStatusSubject = PassthroughSubject<SceneAIStatus, Never>()
    private var aiAvailabilityTask: Task<Void, Never>?

    private let onStateChange: @Sendable @MainActor (AirshipJSON) -> Void
    private let outcomesProcessor: any ThomasOutcomeProcessor

    // Internal state snapshot that tracks current values
    @MainActor
    private struct StateSnapshot {
        fileprivate var formStatus: ThomasFormState.Status?
        fileprivate var formActiveFields: [String: ThomasFormField] = [:]
        fileprivate var formType: ThomasFormState.FormType?
        fileprivate var pagerInProgress: Bool?
        fileprivate var videoPlaying: Bool?
        fileprivate var videoMuted: Bool?
        fileprivate var mutableStateValue: AirshipJSON?
        fileprivate var asyncViewStatus: ThomasAsyncViewState.Status?
        fileprivate var aiStatus: SceneAIStatus?
        fileprivate var environment: ThomasEnvironmentState.Values?
        fileprivate var grid: AirshipJSON?
        fileprivate var subscriptionsStatus: SubscriptionsState.Status?

        /// Generates the final AirshipJSON based strictly on this snapshot data
        func toAirshipJSON() -> AirshipJSON {
            // Start with the base mutable state object
            var result: [String: AirshipJSON] = mutableStateValue?.object ?? [:]

            // Add $forms
            if let formStatus, let formType {
                result["$forms"] = [
                    "current": ThomasFormPayloadGenerator.makeFormStatePayload(
                        status: formStatus,
                        fields: formActiveFields.map { $0.value },
                        formType: formType
                    )
                ]
            }

            // Add $pagers
            if let pagerInProgress {
                result["$pagers"] = [
                    "current": [
                        "paused": .bool(!pagerInProgress)
                    ]
                ]
            }

            if let videoPlaying, let videoMuted {
                result["$video"] = [
                    "current": [
                        "playing": .bool(videoPlaying),
                        "muted": .bool(videoMuted)
                    ]
                ]
            }

            // Add $asyncView
            if let asyncViewStatus {
                do {
                    result["$asyncView"] = .object([
                        "current": try AirshipJSON.wrap(asyncViewStatus)
                    ])
                } catch {
                    AirshipLogger.error("Failed to encode asyncViewStatus: \(error)")
                }
            }

            // Add $ai — on-device model availability, so predicates and pager branching
            // can gate on whether AI can run. Present only when an executor is wired.
            // Wrapped under `current` to match $forms/$pagers/$video (and web-thomas #348).
            if let aiStatus, let encoded = try? AirshipJSON.wrap(aiStatus) {
                result["$ai"] = .object(["current": encoded])
            }

            if let subscriptionsStatus {
                result["$subscriptions"] = ["current": subscriptionsStatus.json]
            }

            if let grid {
                result[ThomasGridState.stateKey] = grid
            }

            // Last, so a `$environment` key in the mutable state can't shadow the platform's values.
            if let environment {
                result[ThomasEnvironmentState.stateKey] = environment.json
            }

            return .object(result)
        }
    }

    private var stateSnapshot: StateSnapshot = StateSnapshot()
    private var lastOutput: AirshipJSON = [:]

    init(
        formState: ThomasFormState? = nil,
        pagerState: PagerState? = nil,
        videoState: VideoState? = nil,
        mutableState: MutableState? = nil,
        asyncViewState: ThomasAsyncViewState? = nil,
        environmentState: ThomasEnvironmentState? = nil,
        gridState: ThomasGridState? = nil,
        subscriptionsState: SubscriptionsState? = nil,
        sceneAIExecutor: (any SceneAIExecutor)? = nil,
        onStateChange: @escaping @Sendable @MainActor (AirshipJSON) -> Void
    ) {
        self.formState = formState
        self.pagerState = pagerState
        self.videoState = videoState
        self.mutableState = mutableState
        self.asyncViewState = asyncViewState
        self.environmentState = environmentState
        self.gridState = gridState
        self.subscriptionsState = subscriptionsState
        self.sceneAIExecutor = sceneAIExecutor
        self.onStateChange = onStateChange
        
        self.outcomesProcessor = DefaultThomasOutcomeProcessor(
            pagerState: pagerState,
            videoState: videoState,
            asyncViewState: asyncViewState,
            subscriptionsState: subscriptionsState,
            onStateAction: { @MainActor [weak mutableState] action, formFieldValue in
                action.performOn(mutableState, fieldValue: formFieldValue)
            }
        )

        setupSubscriptions()
        startAIAvailabilityBridge()

        // Initialize snapshot with current values from the passed objects
        self.updateSnapshot(
            formStatus: formState?.status,
            formActiveFields: formState?.activeFields,
            formType: formState?.formType,
            pagerInProgress: pagerState?.inProgress,
            videoPlaying: videoState?.isPlaying,
            videoMuted: videoState?.isMuted,
            mutableStateValue: mutableState?.state,
            asyncViewStatus: asyncViewState?.status,
            environment: environmentState?.values,
            grid: gridState.map { ThomasGridState.json(conditions: $0.chosen) },
            subscriptionsStatus: subscriptionsState?.status
        )
    }

    private func setupSubscriptions() {
        formState?.$status.sink { [weak self] in self?.updateSnapshot(formStatus: $0) }.store(in: &subscriptions)
        formState?.$activeFields.sink { [weak self] in self?.updateSnapshot(formActiveFields: $0) }.store(in: &subscriptions)
        pagerState?.$inProgress.sink { [weak self] in self?.updateSnapshot(pagerInProgress: $0) }.store(in: &subscriptions)
        videoState?.isPlayingPublisher.sink { [weak self] in self?.updateSnapshot(videoPlaying: $0) }.store(in: &subscriptions)
        videoState?.isMutedPublisher.sink { [weak self] in self?.updateSnapshot(videoMuted: $0) }.store(in: &subscriptions)
        mutableState?.$state.sink { [weak self] in self?.updateSnapshot(mutableStateValue: $0) }.store(in: &subscriptions)
        asyncViewState?.$status.sink { [weak self] in self?.updateSnapshot(asyncViewStatus: $0) }.store(in: &subscriptions)
        aiStatusSubject.sink { [weak self] in self?.updateSnapshot(aiStatus: $0) }.store(in: &subscriptions)
        environmentState?.$values.sink { [weak self] in self?.updateSnapshot(environment: $0) }.store(in: &subscriptions)
        gridState?.$chosen.sink { [weak self] in self?.updateSnapshot(grid: ThomasGridState.json(conditions: $0)) }.store(in: &subscriptions)
        subscriptionsState?.$status.sink { [weak self] in self?.updateSnapshot(subscriptionsStatus: $0) }.store(in: &subscriptions)
    }

    /// Bridges the executor's `statusUpdates` async stream onto `aiStatusSubject`
    /// so `$ai.current.available` tracks the on-device model over the scene's lifetime (e.g. the
    /// model finishing a download). No executor → no stream → `$ai` never appears.
    private func startAIAvailabilityBridge() {
        guard let executor = sceneAIExecutor else { return }
        let stream = executor.statusUpdates
        aiAvailabilityTask = Task { @MainActor [weak self] in
            for await status in stream {
                self?.aiStatusSubject.send(status)
            }
        }
    }

    private func updateSnapshot(
        formStatus: ThomasFormState.Status? = nil,
        formActiveFields: [String: ThomasFormField]? = nil,
        formType: ThomasFormState.FormType? = nil,
        pagerInProgress: Bool? = nil,
        videoPlaying: Bool? = nil,
        videoMuted: Bool? = nil,
        mutableStateValue: AirshipJSON? = nil,
        asyncViewStatus: ThomasAsyncViewState.Status? = nil,
        aiStatus: SceneAIStatus? = nil,
        environment: ThomasEnvironmentState.Values? = nil,
        grid: AirshipJSON? = nil,
        subscriptionsStatus: SubscriptionsState.Status? = nil
    ) {
        // Update the snapshot with provided values
        if let val = formStatus { stateSnapshot.formStatus = val }
        if let val = formActiveFields { stateSnapshot.formActiveFields = val }
        if let val = formType { stateSnapshot.formType = val }
        if let val = pagerInProgress { stateSnapshot.pagerInProgress = val }
        if let val = videoPlaying { stateSnapshot.videoPlaying = val }
        if let val = videoMuted { stateSnapshot.videoMuted = val }
        if let val = mutableStateValue { stateSnapshot.mutableStateValue = val }
        if let val = asyncViewStatus { stateSnapshot.asyncViewStatus = val }
        if let val = aiStatus { stateSnapshot.aiStatus = val }
        if let val = environment { stateSnapshot.environment = val }
        if let val = grid { stateSnapshot.grid = val }
        if let val = subscriptionsStatus { stateSnapshot.subscriptionsStatus = val }

        // Compute new output directly from the snapshot
        let newOutput = stateSnapshot.toAirshipJSON()

        // Only update if output actually changed
        if newOutput != lastOutput {
            AirshipLogger.trace("State updated: \(newOutput.prettyJSONString) old: \(lastOutput.prettyJSONString)")
            self.state = newOutput
            self.lastOutput = newOutput
            self.onStateChange(newOutput)
        }
    }

    deinit {
        aiAvailabilityTask?.cancel()
    }

    func with(
        formState: ThomasFormState? = nil,
        pagerState: PagerState? = nil,
        videoState: VideoState? = nil,
        mutableState: MutableState? = nil,
        asyncViewState: ThomasAsyncViewState? = nil,
        gridState: ThomasGridState? = nil,
        subscriptionsState: SubscriptionsState? = nil
    ) -> ThomasState {
        let newFormState = formState ?? self.formState
        let newPagerState = pagerState ?? self.pagerState
        let newVideoState = videoState ?? self.videoState
        let newMutableState = mutableState ?? self.mutableState
        let newAsyncViewState = asyncViewState ?? self.asyncViewState
        let newGridState = gridState ?? self.gridState
        let newSubscriptionsState = subscriptionsState ?? self.subscriptionsState

        // Return self if nothing changed to avoid redundant copies
        if newFormState === self.formState,
           newPagerState === self.pagerState,
           newVideoState === self.videoState,
           newMutableState === self.mutableState,
           newAsyncViewState === self.asyncViewState,
           newGridState === self.gridState,
           newSubscriptionsState === self.subscriptionsState {
            return self
        }

        return .init(
            formState: newFormState,
            pagerState: newPagerState,
            videoState: newVideoState,
            mutableState: newMutableState,
            asyncViewState: newAsyncViewState,
            environmentState: self.environmentState,
            gridState: newGridState,
            subscriptionsState: newSubscriptionsState,
            sceneAIExecutor: self.sceneAIExecutor,
            onStateChange: self.onStateChange
        )
    }
    
    func process(
        outcomes: [ThomasOutcome],
        formFieldValue: ThomasFormField.Value? = nil,
        actionsDelegate: @Sendable @escaping @MainActor (DelegatedOutcome) -> Void = { _ in }
    ) async {
        await outcomesProcessor.process(
            outcomes: outcomes,
            formFieldValue: formFieldValue,
            delegated: actionsDelegate)
    }
    
    func processSync(
        outcomes: [ThomasOutcome],
        formFieldValue: ThomasFormField.Value? = nil,
        actionsDelegate: @Sendable @escaping @MainActor (DelegatedOutcome) -> Void = { _ in }
    ) {
        outcomesProcessor.processSync(
            outcomes: outcomes,
            formFieldValue: formFieldValue,
            delegated: actionsDelegate)
    }

    /// Processes a button's outcomes, submitting the form before anything else runs.
    ///
    /// Events from the other outcomes report whether the form was submitted, so they must run
    /// after `submit` returns, whatever order the outcomes are listed in. If the submit fails,
    /// none of them run, so `[form_submit, dismiss]` leaves the scene open.
    ///
    /// - Parameters:
    ///   - outcomes: The button's outcomes. Form validation is the caller's job and is ignored here.
    ///   - submit: Submits the form and returns whether it succeeded.
    ///   - dismiss: Dismisses the scene.
    ///   - runActions: Runs Airship actions.
    func processButtonOutcomes(
        _ outcomes: [ThomasOutcome],
        submit: @Sendable @MainActor () async -> Bool,
        dismiss: @escaping @Sendable @MainActor (ThomasOutcome.DismissOutcome) -> Void,
        runActions: @escaping @Sendable @MainActor (ThomasOutcome.AirshipActionOutcome) -> Void
    ) async {
        let submits = outcomes.contains {
            if case .form(let form) = $0 { return form.command == .submit }
            return false
        }

        if submits {
            guard await submit() else { return }
        }

        let remaining = outcomes.filter {
            if case .form = $0 { return false }
            return true
        }

        await process(outcomes: remaining) { delegated in
            switch(delegated) {
            case .dismiss(let outcome):
                dismiss(outcome)
            case .runAction(let outcome):
                runActions(outcome)
            case .formAction:
                break
            }
        }
    }

    @MainActor
    final class MutableState: ObservableObject {
        @Published private(set) var state: AirshipJSON
        private var appliedState: [String: AirshipJSON] = [:]
        private var tempMutations: [String: TempMutation] = [:]
        private let taskSleeper: any AirshipTaskSleeper

        init(
            initialState: AirshipJSON? = nil,
            taskSleeper: any AirshipTaskSleeper = DefaultAirshipTaskSleeper.shared
        ) {
            var appliedState = initialState?.object ?? [:]
            appliedState[ThomasEnvironmentState.stateKey] = nil
            self.appliedState = appliedState
            self.state = .object(appliedState)
            self.taskSleeper = taskSleeper
        }

        fileprivate func clearState() {
            tempMutations.removeAll()
            appliedState.removeAll()
            updateState()
        }

        private func updateState() {
            var state = self.appliedState
            tempMutations.forEach { key, mutation in
                state[key] = mutation.value
            }
            self.state = .object(state)
        }

        private func removeTempMutation(_ mutation: TempMutation) {
            guard tempMutations[mutation.key] == mutation else { return }
            tempMutations[mutation.key] = nil
            self.updateState()
        }

        fileprivate func set(key: String, value: AirshipJSON?, ttl: TimeInterval? = nil) {
            guard key != ThomasEnvironmentState.stateKey else { return }

            if let ttl = ttl {
                let mutation = TempMutation(id: UUID().uuidString, key: key, value: value)
                tempMutations[key] = mutation
                appliedState[key] = nil
                updateState()

                Task { [weak self] in
                    try? await self?.taskSleeper.sleep(timeInterval: ttl)
                    self?.removeTempMutation(mutation)
                }
            } else {
                tempMutations[key] = nil
                appliedState[key] = value
                updateState()
            }
        }
    }

    fileprivate struct TempMutation: Sendable, Equatable, Hashable {
        let id: String
        let key: String
        let value: AirshipJSON?
    }
}

fileprivate extension ThomasFormField.Value {
    var stateFormValue: AirshipJSON? {
        switch(self) {
        case .toggle(let value): return .bool(value)
        case .multipleCheckbox(let value): return .array(Array(value))
        case .radio(let value): return value
        case .sms(let value, _, _),
            .email(let value, _),
            .text(let value, _, _):
            guard let value else { return nil }
            return .string(value)
        case .score(let value): return value
        case .form, .npsForm: return nil
        }
    }
}

fileprivate extension ThomasStateAction {
    @MainActor
    func performOn(
        _ state: ThomasState.MutableState?,
        fieldValue: ThomasFormField.Value?
    ) {
        guard let state else { return }
        
        switch self {
        case .setState(let details):
            state.set(key: details.key, value: details.value, ttl: details.ttl)
        case .clearState:
            state.clearState()
        case .formValue(let details):
            state.set(key: details.key, value: fieldValue?.stateFormValue)
        }
    }
}

fileprivate extension AirshipJSON {
    var prettyJSONString: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        return (try? self.toString(encoder: encoder)) ?? "Invalid JSON"
    }
}

@MainActor
final class ScopedStateCache: ObservableObject {
    private var cachedState: ThomasState?
    
    private let updateSubject: PassthroughSubject<any Codable, Never> = PassthroughSubject<any Codable, Never>()
    private var subscription: AnyCancellable?
    private var pendingUpdate: SnapshotType? = nil

    func getOrCreate(_ createState: () -> ThomasState) -> ThomasState {
        if let cached = cachedState { return cached }
        let scoped = createState()
        
        if let pendingUpdate {
            scoped.restorePersistentState(pendingUpdate)
            self.pendingUpdate = nil
        }
        
        cachedState = scoped
        rebroadcastUpdates(scoped)
        return scoped
    }

    func invalidate() {
        cachedState = nil
        rebroadcastUpdates(nil)
        pendingUpdate = nil
    }
    
    private func rebroadcastUpdates(_ state: ThomasState?) {
        guard let state else {
            subscription?.cancel()
            subscription = nil
            updateSubject.send(ThomasState.PersistentState(
                formState: nil,
                pagerState: nil,
                mutableState: nil)
            )
            return
        }
        
        subscription = state.updates
            .sink { [weak self] update in
                self?.updateSubject.send(update)
            }
    }
}

//MARK: - ThomasStateProvider
extension ThomasState.MutableState: ThomasStateProvider {
    typealias StateSnapshot = [String: AirshipJSON]
    
    var updates: AnyPublisher<any Codable, Never> {
        return $state.removeDuplicates().map(\.self).eraseToAnyPublisher()
    }
    
    func persistentStateSnapshot() -> StateSnapshot {
        return self.appliedState
    }
    
    func restorePersistentState(_ state: [String: AirshipJSON]) {
        self.appliedState = state
        DispatchQueue.main.async { self.updateState() }
    }
}

extension ThomasState: ThomasStateProvider {
    typealias SnapshotType = PersistentState
    
    struct PersistentState: Codable {
        fileprivate let formState: ThomasFormState.SnapshotType?
        fileprivate let pagerState: PagerState.SnapshotType?
        fileprivate let mutableState: MutableState.SnapshotType?
    }
    
    var updates: AnyPublisher<any Codable, Never> {
        return $state.removeDuplicates().map(\.self).eraseToAnyPublisher()
    }
    
    func persistentStateSnapshot() -> PersistentState {
        return PersistentState(
            formState: formState?.persistentStateSnapshot(),
            pagerState: pagerState?.persistentStateSnapshot(),
            mutableState: mutableState?.persistentStateSnapshot()
        )
    }
    
    func restorePersistentState(_ state: PersistentState) {
        if let form = state.formState {
            self.formState?.restorePersistentState(form)
        }
        
        if let pager = state.pagerState {
            self.pagerState?.restorePersistentState(pager)
        }
        
        if let mutable = state.mutableState {
            self.mutableState?.restorePersistentState(mutable)
        }
    }
}

extension ScopedStateCache: ThomasStateProvider {
    typealias SnapshotType = ThomasState.PersistentState
    
    var updates: AnyPublisher<any Codable, Never> {
        return updateSubject
            .compactMap({ [weak self] _ in self?.makeSnapshot(self?.cachedState) })
            .eraseToAnyPublisher()
    }
    
    func persistentStateSnapshot() -> SnapshotType {
        return makeSnapshot(cachedState)
    }
    
    func restorePersistentState(_ state: SnapshotType) {
        if let thomasState = cachedState {
            thomasState.restorePersistentState(state)
        } else {
            pendingUpdate = state
        }
    }
    
    private func makeSnapshot(_ state: ThomasState?) -> ThomasState.PersistentState {
        return state?.persistentStateSnapshot() ?? ThomasState.PersistentState(
            formState: nil,
            pagerState: nil,
            mutableState: nil
        )
    }
}
