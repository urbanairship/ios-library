/* Copyright Airship and Contributors */

import Foundation
import Testing

@testable import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

/// Counts how many streams were terminated.
final class StreamTerminations: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func increment() {
        lock.lock()
        value += 1
        lock.unlock()
    }
}

/// Provider whose streams the test drives by hand.
@MainActor
final class TestSubscriptionsProvider: SubscriptionsProvider {
    typealias Continuation = AsyncThrowingStream<SubscriptionsSnapshot, any Error>.Continuation

    private(set) var updatesCount = 0
    private(set) var applied: [SubscriptionsEdit] = []
    /// What each `refresh` call asked for, across every stream.
    private(set) var refreshed: [Set<SubscriptionsListType>] = []
    let terminations = StreamTerminations()
    private var continuations: [Continuation] = []

    func updates() -> SubscriptionsUpdates {
        updatesCount += 1
        var captured: Continuation?
        let stream = AsyncThrowingStream<SubscriptionsSnapshot, any Error> { captured = $0 }
        let continuation = captured!
        let terminations = self.terminations
        continuation.onTermination = { _ in terminations.increment() }
        continuations.append(continuation)
        return SubscriptionsUpdates(snapshots: stream) { [weak self] types in
            self?.refreshed.append(types)
        }
    }

    func apply(_ edit: SubscriptionsEdit) {
        applied.append(edit)
    }

    func yield(_ snapshot: SubscriptionsSnapshot) {
        continuations.last?.yield(snapshot)
    }

    func fail(_ error: any Error) {
        continuations.last?.finish(throwing: error)
    }

    func finish() {
        continuations.last?.finish()
    }

    /// Waits until `load()` has opened the given stream (1-based).
    func waitForStream(number: Int) async {
        _ = await eventually { updatesCount == number }
    }
}

/// Lets the main actor run until `condition` holds, without sleeping.
@MainActor
func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

@Suite("Subscriptions state", .timeLimit(.minutes(1)))
@MainActor
struct SubscriptionsStateTest {

    private let snapshot = SubscriptionsSnapshot(
        channel: .loaded(["alerts"]),
        contact: .loaded(["news": ["app", "sms"]])
    )

    private struct SomeError: Error {}

    private func makeLoaded(
        provider: TestSubscriptionsProvider = TestSubscriptionsProvider()
    ) async -> (SubscriptionsState, TestSubscriptionsProvider) {
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        provider.yield(snapshot)
        _ = await eventually { state.status == .loaded(snapshot) }
        return (state, provider)
    }

    // MARK: - Lifecycle

    @Test
    func startsLoadingWithoutCallingTheProvider() {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        #expect(state.status == .loading)
        #expect(provider.updatesCount == 0)
    }

    @Test
    func loadStartsOneStreamEvenWhileTheFirstLoadIsInFlight() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        state.load()
        #expect(provider.updatesCount == 1)
        #expect(state.status == .loading)
    }

    @Test
    func snapshotsBecomeLoadedAndReplaceEachOther() async {
        let (state, provider) = await makeLoaded()
        #expect(state.status == .loaded(snapshot))

        let next = SubscriptionsSnapshot(channel: .loaded(["alerts", "promos"]), contact: .loaded([:]))
        provider.yield(next)
        #expect(await eventually { state.status == .loaded(next) })
        #expect(provider.updatesCount == 1)
    }

    @Test
    func loadWhileLoadedDoesNothing() async {
        let (state, provider) = await makeLoaded()
        state.load()
        #expect(provider.updatesCount == 1)
        #expect(state.status == .loaded(snapshot))
    }

    @Test
    func providerErrorsMapToStatusErrors() async {
        for (thrown, expected) in [
            (SubscriptionsError.unavailable, SubscriptionsError.unavailable),
            (SubscriptionsError.failed, SubscriptionsError.failed)
        ] {
            let provider = TestSubscriptionsProvider()
            let state = SubscriptionsState(provider: provider)
            state.load()
            await provider.waitForStream(number: 1)
            provider.fail(thrown)
            #expect(await eventually { state.status == .error(expected) })
        }
    }

    @Test
    func unknownErrorIsFailed() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        provider.fail(SomeError())
        #expect(await eventually { state.status == .error(.failed) })
    }

    @Test
    func errorAfterASnapshotDropsTheData() async {
        let (state, provider) = await makeLoaded()
        provider.fail(SubscriptionsError.failed)
        #expect(await eventually { state.status == .error(.failed) })
    }

    @Test
    func loadAfterAnErrorStartsANewStream() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        provider.fail(SubscriptionsError.failed)
        #expect(await eventually { state.status == .error(.failed) })

        state.load()
        await provider.waitForStream(number: 2)
        #expect(provider.updatesCount == 2)
        #expect(state.status == .loading)

        provider.yield(snapshot)
        #expect(await eventually { state.status == .loaded(snapshot) })
    }

    @Test
    func streamThatFinishesWithoutThrowingIsFailedAndRestartable() async {
        let (state, provider) = await makeLoaded()
        provider.finish()
        #expect(await eventually { state.status == .error(.failed) })

        state.load()
        await provider.waitForStream(number: 2)
        #expect(provider.updatesCount == 2)
    }

    @Test
    func releasingTheStateCancelsItsStream() async {
        let provider = TestSubscriptionsProvider()
        var state: SubscriptionsState? = SubscriptionsState(provider: provider)
        state?.load()
        await provider.waitForStream(number: 1)
        #expect(provider.terminations.count == 0)

        state = nil
        #expect(await eventually { provider.terminations.count == 1 })
    }

    // MARK: - Outcomes

    private func outcome(_ command: ThomasOutcome.SubscriptionsOutcome.Command) -> ThomasOutcome.SubscriptionsOutcome {
        ThomasOutcome.SubscriptionsOutcome(identifier: "test-outcome", command: command)
    }

    @Test
    func outcomesAreAppliedWhenLoaded() async {
        let (state, provider) = await makeLoaded()

        state.perform(outcome(.subscribe(info: .channel(subscriptionID: "promos"))))
        state.perform(outcome(.toggle(info: .channel(subscriptionID: "alerts"))))
        state.perform(outcome(.unsubscribe(info: .contact(subscriptionID: "news", scopes: ["sms"]))))

        #expect(provider.applied == [
            .channel(listID: "promos", subscribe: true),
            .channel(listID: "alerts", subscribe: false),
            .contact(listID: "news", scopes: ["sms"], subscribe: false)
        ])
    }

    @Test
    func outcomesForATypeThatIsNotLoadedAreIgnored() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        let channelOnly = SubscriptionsSnapshot(
            channel: .loaded(["alerts"]),
            contact: .error(.failed)
        )
        provider.yield(channelOnly)
        _ = await eventually { state.status == .loaded(channelOnly) }

        state.perform(outcome(.subscribe(info: .contact(subscriptionID: "news", scopes: ["sms"]))))
        state.perform(outcome(.toggle(info: .channel(subscriptionID: "alerts"))))

        #expect(provider.applied == [.channel(listID: "alerts", subscribe: false)])
    }

    @Test
    func outcomesAreIgnoredWhileATypeIsLoadingOrPrivacyDisabled() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        let snapshot = SubscriptionsSnapshot(
            channel: .loading,
            contact: .error(.privacyDisabled)
        )
        provider.yield(snapshot)
        _ = await eventually { state.status == .loaded(snapshot) }

        state.perform(outcome(.subscribe(info: .channel(subscriptionID: "alerts"))))
        state.perform(outcome(.subscribe(info: .contact(subscriptionID: "news", scopes: ["app"]))))

        #expect(provider.applied.isEmpty)
    }

    @Test
    func loadedStatusPublishesEachTypeSorted() {
        let status = SubscriptionsState.Status.loaded(SubscriptionsSnapshot(
            channel: .loaded(["promos", "alerts"]),
            contact: .loaded(["news": ["sms", "app"]])
        ))

        #expect(status.json == [
            "status": "loaded",
            "channel": ["status": "loaded", "subscriptions": ["alerts", "promos"]],
            "contact": ["status": "loaded", "subscriptions": ["news": ["app", "sms"]]]
        ])
    }

    @Test
    func loadedTypesWithNoListsPublishEmptyCollections() {
        let status = SubscriptionsState.Status.loaded(SubscriptionsSnapshot(
            channel: .loaded([]),
            contact: .loaded([:])
        ))

        #expect(status.json == [
            "status": "loaded",
            "channel": ["status": "loaded", "subscriptions": []],
            "contact": ["status": "loaded", "subscriptions": [:]]
        ])
    }

    @Test
    func typesThatAreNotLoadedPublishNoSubscriptions() {
        let status = SubscriptionsState.Status.loaded(SubscriptionsSnapshot(
            channel: .loading,
            contact: .error(.privacyDisabled)
        ))
        let failed = SubscriptionsState.Status.loaded(SubscriptionsSnapshot(
            channel: .error(.failed),
            contact: .loading
        ))

        #expect(status.json == [
            "status": "loaded",
            "channel": ["status": "loading"],
            "contact": ["status": "error", "error": ["type": "privacy_disabled"]]
        ])
        #expect(failed.json == [
            "status": "loaded",
            "channel": ["status": "error", "error": ["type": "failed"]],
            "contact": ["status": "loading"]
        ])
    }

    @Test
    func rootStatusesPublishNoTypes() {
        #expect(SubscriptionsState.Status.loading.json == ["status": "loading"])
        #expect(SubscriptionsState.Status.error(.unavailable).json == [
            "status": "error",
            "error": ["type": "unavailable"]
        ])
        #expect(SubscriptionsState.Status.error(.failed).json == [
            "status": "error",
            "error": ["type": "failed"]
        ])
    }

    @Test
    func outcomesAreIgnoredUnlessLoaded() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        let subscribe = outcome(.subscribe(info: .channel(subscriptionID: "promos")))

        state.perform(subscribe)
        state.load()
        await provider.waitForStream(number: 1)
        state.perform(subscribe)
        provider.fail(SubscriptionsError.failed)
        _ = await eventually { state.status == .error(.failed) }
        state.perform(subscribe)

        #expect(provider.applied.isEmpty)
    }

    @Test
    func malformedOutcomesAreIgnored() async {
        let (state, provider) = await makeLoaded()

        state.perform(outcome(.subscribe(info: .channel(subscriptionID: ""))))
        state.perform(outcome(.subscribe(info: .contact(subscriptionID: "news", scopes: []))))

        #expect(provider.applied.isEmpty)
    }

    @Test
    func scopesAreHandedToTheProviderAsTheyAre() async {
        let (state, provider) = await makeLoaded()

        state.perform(outcome(.subscribe(info: .contact(subscriptionID: "news", scopes: ["fax"]))))

        #expect(provider.applied == [.contact(listID: "news", scopes: ["fax"], subscribe: true)])
    }

    @Test
    func refreshOutcomeRestartsAFailedLoadWhateverTheTypes() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        provider.fail(SubscriptionsError.failed)
        _ = await eventually { state.status == .error(.failed) }

        state.perform(outcome(.refresh(types: [.contact])))
        await provider.waitForStream(number: 2)
        #expect(provider.updatesCount == 2)
        #expect(state.status == .loading)
        #expect(provider.refreshed.isEmpty)
    }

    @Test
    func refreshOutcomeWhileLoadingDoesNothing() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)

        state.perform(outcome(.refresh(types: nil)))

        #expect(provider.updatesCount == 1)
        #expect(provider.refreshed.isEmpty)
        #expect(state.status == .loading)
    }

    @Test
    func refreshOutcomeWhileLoadedAsksTheProviderForEveryTypeWhenNoneAreGiven() async {
        let (state, provider) = await makeLoaded()

        state.perform(outcome(.refresh(types: nil)))

        #expect(provider.refreshed == [[.channel, .contact]])
        #expect(provider.updatesCount == 1)
        #expect(state.status == .loaded(snapshot))
    }

    @Test
    func refreshOutcomeWhileLoadedAsksOnlyForTheGivenTypes() async {
        let (state, provider) = await makeLoaded()

        state.perform(outcome(.refresh(types: [.contact])))
        state.perform(outcome(.refresh(types: [.channel, .channel])))

        #expect(provider.refreshed == [[.contact], [.channel]])
    }

    @Test
    func refreshOutcomeWithNoTypesDoesNothing() async {
        let (state, provider) = await makeLoaded()

        state.perform(outcome(.refresh(types: [])))

        #expect(provider.refreshed.isEmpty)
        #expect(provider.updatesCount == 1)
    }

    @Test
    func refreshOutcomeAfterTheStreamRestartsReachesTheNewStream() async {
        let provider = TestSubscriptionsProvider()
        let state = SubscriptionsState(provider: provider)
        state.load()
        await provider.waitForStream(number: 1)
        provider.fail(SubscriptionsError.failed)
        _ = await eventually { state.status == .error(.failed) }
        state.perform(outcome(.refresh(types: nil)))
        await provider.waitForStream(number: 2)
        provider.yield(snapshot)
        _ = await eventually { state.status == .loaded(snapshot) }

        state.perform(outcome(.refresh(types: [.channel])))

        #expect(provider.refreshed == [[.channel]])
    }
}
