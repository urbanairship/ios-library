/* Copyright Airship and Contributors */

import Foundation
import Testing

@testable import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

/// Counts calls to `onStateChange`.
final class StateChangeCounter: @unchecked Sendable {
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

@Suite("Thomas state subscriptions", .timeLimit(.minutes(1)))
@MainActor
struct ThomasStateSubscriptionsTest {

    private let snapshot = SubscriptionsSnapshot(
        channel: .loaded(["promos", "alerts"]),
        contact: .loaded(["news": ["sms", "app"]])
    )

    private let loadedState: AirshipJSON = ["$subscriptions": ["current": [
        "status": "loaded",
        "channel": ["status": "loaded", "subscriptions": ["alerts", "promos"]],
        "contact": ["status": "loaded", "subscriptions": ["news": ["app", "sms"]]]
    ]]]

    private func makeState(
        _ subscriptions: SubscriptionsState,
        counter: StateChangeCounter = StateChangeCounter()
    ) -> ThomasState {
        ThomasState(subscriptionsState: subscriptions, onStateChange: { _ in counter.increment() })
    }

    @Test
    func noSubscriptionsKeyWithoutAState() {
        let state = ThomasState(onStateChange: { _ in })
        #expect(state.state == [:])
    }

    @Test
    func loadingPublishesOnlyTheStatus() {
        let provider = TestSubscriptionsProvider()
        let state = makeState(SubscriptionsState(provider: provider))
        #expect(state.state == ["$subscriptions": ["current": ["status": "loading"]]])
    }

    @Test
    func loadedPublishesEachTypeWithSortedLists() async {
        let provider = TestSubscriptionsProvider()
        let subscriptions = SubscriptionsState(provider: provider)
        let state = makeState(subscriptions)

        subscriptions.load()
        await provider.waitForStream(number: 1)
        provider.yield(snapshot)
        _ = await eventually { subscriptions.status == .loaded(snapshot) }

        #expect(state.state == loadedState)
    }

    @Test
    func errorPublishesTheErrorTypeAndNoTypes() async {
        for (error, name) in [(SubscriptionsError.unavailable, "unavailable"), (.failed, "failed")] {
            let provider = TestSubscriptionsProvider()
            let subscriptions = SubscriptionsState(provider: provider)
            let state = makeState(subscriptions)

            subscriptions.load()
            await provider.waitForStream(number: 1)
            provider.fail(error)
            _ = await eventually { subscriptions.status == .error(error) }

            #expect(state.state == [
                "$subscriptions": ["current": ["status": "error", "error": ["type": .string(name)]]]
            ])
        }
    }

    @Test
    func anUnchangedSnapshotDoesNotPublishAgain() async {
        let provider = TestSubscriptionsProvider()
        let counter = StateChangeCounter()
        let subscriptions = SubscriptionsState(provider: provider)
        _ = makeState(subscriptions, counter: counter)

        subscriptions.load()
        await provider.waitForStream(number: 1)
        provider.yield(snapshot)
        _ = await eventually { subscriptions.status == .loaded(snapshot) }
        let afterFirst = counter.count

        provider.yield(snapshot)
        for _ in 0..<50 { await Task.yield() }

        #expect(counter.count == afterFirst)
    }

    @Test
    func aMutableStateKeyCannotShadowThePlatformValue() {
        let provider = TestSubscriptionsProvider()
        let subscriptions = SubscriptionsState(provider: provider)
        let state = ThomasState(
            mutableState: ThomasState.MutableState(initialState: ["$subscriptions": "mine"]),
            subscriptionsState: subscriptions,
            onStateChange: { _ in }
        )

        #expect(state.state == ["$subscriptions": ["current": ["status": "loading"]]])
    }

    @Test
    func withReturnsTheSameStateWhenNothingChanged() {
        let provider = TestSubscriptionsProvider()
        let subscriptions = SubscriptionsState(provider: provider)
        let parent = ThomasState(onStateChange: { _ in })

        #expect(parent.with(subscriptionsState: nil) === parent)

        let child = parent.with(subscriptionsState: subscriptions)
        #expect(child !== parent)
        #expect(child.with(subscriptionsState: subscriptions) === child)
        #expect(parent.state == [:])
    }

    @Test
    func aNestedControllerShadowsTheOuterOne() async {
        let provider = TestSubscriptionsProvider()
        let outer = SubscriptionsState(provider: provider)
        let inner = SubscriptionsState(provider: TestSubscriptionsProvider())
        let outerState = makeState(outer)
        let innerState = outerState.with(subscriptionsState: inner)

        outer.load()
        await provider.waitForStream(number: 1)
        provider.yield(snapshot)
        _ = await eventually { outer.status == .loaded(snapshot) }

        #expect(outerState.state == loadedState)
        #expect(innerState.state == ["$subscriptions": ["current": ["status": "loading"]]])
    }

    @Test
    func aScopeBuiltInsideAControllerKeepsItsSubscriptions() {
        let subscriptions = SubscriptionsState(provider: TestSubscriptionsProvider())
        let outer = makeState(subscriptions)

        // Async view content and other nested scopes are built with `with(...)` from the enclosing state.
        let nested = outer.with(mutableState: ThomasState.MutableState(initialState: [:]))

        #expect(nested !== outer)
        #expect(nested.state == ["$subscriptions": ["current": ["status": "loading"]]])
    }

    @Test
    func outcomesReachTheStateOfTheScope() async {
        let provider = TestSubscriptionsProvider()
        let subscriptions = SubscriptionsState(provider: provider)
        let state = makeState(subscriptions)
        subscriptions.load()
        await provider.waitForStream(number: 1)
        provider.yield(snapshot)
        _ = await eventually { subscriptions.status == .loaded(snapshot) }

        let outcome = ThomasOutcome.SubscriptionsOutcome(
            identifier: "test-outcome",
            command: .toggle(info: .channel(subscriptionID: "alerts"))
        )
        await state.process(outcomes: [.subscriptions(outcome)])

        #expect(provider.applied == [.channel(listID: "alerts", subscribe: false)])
    }

    @Test
    func anOutcomeWithNoSubscriptionsStateInScopeIsANoOp() async {
        let state = ThomasState(onStateChange: { _ in })
        let outcome = ThomasOutcome.SubscriptionsOutcome(
            identifier: "test-outcome",
            command: .subscribe(info: .channel(subscriptionID: "alerts"))
        )

        await state.process(outcomes: [.subscriptions(outcome)])

        #expect(state.state == [:])
    }
}
