/* Copyright Airship and Contributors */

import Combine
import Foundation
import Testing

@testable @_spi(AirshipInternal) import AirshipScenes
@_spi(AirshipInternal) import AirshipSceneRenderer
@_spi(AirshipInternal) import AirshipCore

/// Holds a fetch open until the test releases it.
private actor FetchGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private final class Counter: @unchecked Sendable {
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

private struct FetchError: Error {}

/// A fetch the test controls. What a call returns, throws and waits for is decided when the call
/// starts, so a later change does not affect a call in flight.
private final class Fetcher<Lists: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Lists
    private var error: (any Error)?
    private var gate: FetchGate?
    private var calls = 0

    init(_ result: Lists) {
        self.result = result
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func set(_ result: Lists) {
        lock.lock()
        self.result = result
        self.error = nil
        lock.unlock()
    }

    func fail() {
        lock.lock()
        error = FetchError()
        lock.unlock()
    }

    /// The calls from now on wait for the returned gate.
    func hold() -> FetchGate {
        let gate = FetchGate()
        lock.lock()
        self.gate = gate
        lock.unlock()
        return gate
    }

    private func begin() -> (Lists, (any Error)?, FetchGate?) {
        lock.lock()
        defer { lock.unlock() }
        calls += 1
        return (result, error, gate)
    }

    func fetch() async throws -> Lists {
        let (result, error, gate) = begin()

        await gate?.wait()
        if let error { throw error }
        return result
    }
}

/// Collects what a session's stream produces, and refreshes it.
@MainActor
private final class Collector {
    private(set) var snapshots: [SubscriptionsSnapshot] = []
    private(set) var error: (any Error)?
    private var task: Task<Void, Never>?
    private var updates: SubscriptionsUpdates?

    var last: SubscriptionsSnapshot? { snapshots.last }

    func start(_ updates: SubscriptionsUpdates) {
        self.updates = updates
        task = Task { @MainActor in
            do {
                for try await snapshot in updates.snapshots {
                    snapshots.append(snapshot)
                }
            } catch {
                self.error = error
            }
        }
    }

    func refresh(_ types: Set<SubscriptionsListType>) {
        updates?.refresh(types)
    }

    func cancel() {
        task?.cancel()
    }
}

/// Waits until `condition` holds. A fetch hops to another executor and back, so this is bounded by
/// time, not by the number of yields: it spins briefly for the fast path, then polls until `seconds`.
@MainActor
private func eventually(seconds: TimeInterval = 5, _ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<100 {
        if condition() { return true }
        await Task.yield()
    }

    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    return condition()
}

/// Gives what is already in flight time to land, before a test asserts that nothing happened.
@MainActor
private func settle() async {
    for _ in 0..<100 { await Task.yield() }
    try? await Task.sleep(nanoseconds: 20_000_000)
}

/// The privacy features. Every stream starts with the current features, as the real one does.
private final class PrivacySource: @unchecked Sendable {
    private let lock = NSLock()
    private var current: AirshipFeature
    private var continuations: [AsyncStream<AirshipFeature>.Continuation] = []

    init(_ current: AirshipFeature) {
        self.current = current
    }

    func subscribe() -> AsyncStream<AirshipFeature> {
        AsyncStream<AirshipFeature> { continuation in
            lock.lock()
            continuation.yield(current)
            continuations.append(continuation)
            lock.unlock()
        }
    }

    func send(_ features: AirshipFeature) {
        lock.lock()
        current = features
        let continuations = self.continuations
        lock.unlock()
        continuations.forEach { $0.yield(features) }
    }
}

@Suite("Default subscriptions provider", .timeLimit(.minutes(1)))
@MainActor
struct DefaultSubscriptionsProviderTest {

    private static let channelLists: Set<String> = ["alerts"]
    private static let contactLists: [String: Set<String>] = ["news": ["app", "sms"]]

    private let channelEdits = PassthroughSubject<SubscriptionsEdit, Never>()
    private let contactEdits = PassthroughSubject<SubscriptionsEdit, Never>()
    /// Replays its current token on subscribing, as the named user publisher does.
    private let identity = CurrentValueSubject<String?, Never>("user-1")
    private let channelFetcher = Fetcher<Set<String>>(channelLists)
    private let contactFetcher = Fetcher<[String: Set<String>]>(contactLists)
    private let editCancels = Counter()
    private let privacy = PrivacySource([.tagsAndAttributes, .contacts])

    private let everythingLoaded = SubscriptionsSnapshot(
        channel: .loaded(channelLists),
        contact: .loaded(contactLists)
    )

    private func makeProvider(
        features: AirshipFeature = [.tagsAndAttributes, .contacts],
        loadTimeout: TimeInterval = 30,
        apply: @escaping @MainActor @Sendable (SubscriptionsEdit) -> Void = { _ in }
    ) -> DefaultSubscriptionsProvider {
        let channelEdits = self.channelEdits
        let contactEdits = self.contactEdits
        let identity = self.identity
        let channelFetcher = self.channelFetcher
        let contactFetcher = self.contactFetcher
        let editCancels = self.editCancels
        let privacy = self.privacy
        privacy.send(features)

        // Combine calls this from whichever thread terminates the stream, so it must not be
        // inferred as main-actor isolated.
        let onCancel: @Sendable () -> Void = { editCancels.increment() }

        return DefaultSubscriptionsProvider(
            privacy: { privacy.subscribe() },
            channel: .init(
                fetch: { try await channelFetcher.fetch() },
                isAllowed: { DefaultSubscriptionsProvider.allowsChannel($0) },
                edits: { channelEdits.handleEvents(receiveCancel: onCancel).eraseToAnyPublisher() },
                fold: { lists, edit in edit.applying(to: lists) }
            ),
            contact: .init(
                fetch: { try await contactFetcher.fetch() },
                isAllowed: { DefaultSubscriptionsProvider.allowsContact($0) },
                edits: { contactEdits.handleEvents(receiveCancel: onCancel).eraseToAnyPublisher() },
                fold: { lists, edit in edit.applying(to: lists) },
                identity: { identity.eraseToAnyPublisher() }
            ),
            loadTimeout: loadTimeout,
            apply: apply
        )
    }

    /// Starts a session and waits until both kinds of list are loaded.
    private func started(
        _ provider: DefaultSubscriptionsProvider? = nil
    ) async -> Collector {
        let collector = Collector()
        collector.start((provider ?? makeProvider()).updates())
        _ = await eventually { collector.last == everythingLoaded }
        return collector
    }

    // MARK: - Loading

    @Test
    func theFirstSnapshotHasEveryKindLoading() async {
        let channelGate = channelFetcher.hold()
        let contactGate = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())

        #expect(await eventually { !collector.snapshots.isEmpty })
        #expect(collector.snapshots.first == SubscriptionsSnapshot(channel: .loading, contact: .loading))
        await channelGate.release()
        await contactGate.release()
    }

    @Test
    func eachKindLoadsOnItsOwn() async {
        let channelGate = channelFetcher.hold()
        let contactGate = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())

        await channelGate.release()
        #expect(await eventually { collector.last?.channel == .loaded(Self.channelLists) })
        #expect(collector.last?.contact == .loading)

        await contactGate.release()
        #expect(await eventually { collector.last == everythingLoaded })
    }

    // MARK: - Failures

    @Test
    func aFailedChannelFetchIsAnErrorOfTheChannelOnly() async {
        channelFetcher.fail()
        let collector = Collector()
        collector.start(makeProvider().updates())

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(channel: .error(.failed), contact: .loaded(Self.contactLists))
        })
        #expect(collector.error == nil)
    }

    @Test
    func aFailedContactFetchIsAnErrorOfTheContactOnly() async {
        contactFetcher.fail()
        let collector = Collector()
        collector.start(makeProvider().updates())

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(channel: .loaded(Self.channelLists), contact: .error(.failed))
        })
        #expect(collector.error == nil)
    }

    @Test
    func bothFetchesFailingKeepsTheStreamUp() async {
        channelFetcher.fail()
        contactFetcher.fail()
        let collector = Collector()
        collector.start(makeProvider().updates())

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(channel: .error(.failed), contact: .error(.failed))
        })
        #expect(collector.error == nil)
    }

    @Test
    func aChannelFetchThatTakesTooLongIsGivenUpOn() async {
        let hang = channelFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider(loadTimeout: 0.05).updates())

        #expect(await eventually(seconds: 5) {
            collector.last == SubscriptionsSnapshot(channel: .error(.failed), contact: .loaded(Self.contactLists))
        })
        await hang.release()
    }

    @Test
    func aContactFetchThatTakesTooLongIsGivenUpOn() async {
        let hang = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider(loadTimeout: 0.05).updates())

        #expect(await eventually(seconds: 5) {
            collector.last == SubscriptionsSnapshot(channel: .loaded(Self.channelLists), contact: .error(.failed))
        })
        await hang.release()
    }

    @Test
    func cancellingTheConsumerDuringAHungFetchEndsTheLoad() async {
        let hang = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())
        _ = await eventually { collector.last?.channel == .loaded(Self.channelLists) }
        let before = collector.snapshots.count

        collector.cancel()
        await settle()
        await hang.release()
        await settle()

        #expect(collector.snapshots.count == before)
        #expect(collector.error == nil)
    }

    // MARK: - Edits

    @Test
    func laterEditsYieldNewSnapshots() async {
        let collector = await started()

        channelEdits.send(.channel(listID: "promos", subscribe: true))
        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .loaded(["alerts", "promos"]),
                contact: .loaded(Self.contactLists)
            )
        })

        contactEdits.send(.contact(listID: "news", scopes: ["web"], subscribe: true))
        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .loaded(["alerts", "promos"]),
                contact: .loaded(["news": ["app", "sms", "web"]])
            )
        })
    }

    @Test
    func theLastEditWins() async {
        let collector = await started()

        channelEdits.send(.channel(listID: "promos", subscribe: true))
        channelEdits.send(.channel(listID: "promos", subscribe: false))

        #expect(await eventually { collector.last?.channel == .loaded(Self.channelLists) })
    }

    @Test
    func anEditThatChangesNothingYieldsNoSnapshot() async {
        let collector = await started()
        let count = collector.snapshots.count

        channelEdits.send(.channel(listID: "alerts", subscribe: true))
        contactEdits.send(.contact(listID: "news", scopes: ["app"], subscribe: true))
        await settle()

        #expect(collector.snapshots.count == count)
    }

    @Test
    func anEditMadeWhileAKindIsLoadingIsDropped() async {
        let gate = channelFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())
        _ = await eventually { channelFetcher.count == 1 }

        channelEdits.send(.channel(listID: "promos", subscribe: true))
        await gate.release()

        #expect(await eventually { collector.last?.channel == .loaded(Self.channelLists) })
        await settle()
        #expect(collector.last?.channel == .loaded(Self.channelLists))
        #expect(!collector.snapshots.contains { $0.channel == .loaded(["alerts", "promos"]) })
    }

    @Test
    func anEditMadeWhileAKindIsInErrorIsDropped() async {
        channelFetcher.fail()
        let collector = Collector()
        collector.start(makeProvider().updates())
        // The contact lists are read too, and settling them is a snapshot of its own.
        let settled = SubscriptionsSnapshot(channel: .error(.failed), contact: .loaded(Self.contactLists))
        #expect(await eventually { collector.last == settled })
        let count = collector.snapshots.count

        channelEdits.send(.channel(listID: "promos", subscribe: true))
        await settle()

        #expect(collector.snapshots.count == count)
        #expect(collector.last?.channel == .error(.failed))
    }

    @Test
    func cancellingTheConsumerStopsListeningToEdits() async {
        let collector = await started()

        collector.cancel()

        #expect(await eventually { editCancels.count == 2 })
        let count = collector.snapshots.count
        channelEdits.send(.channel(listID: "promos", subscribe: true))
        await settle()
        #expect(collector.snapshots.count == count)
    }

    // MARK: - Privacy

    @Test
    func theRulesForWhatPrivacyAllows() {
        let allows = [
            (features: AirshipFeature([]), channel: false, contact: false),
            (features: AirshipFeature.contacts, channel: false, contact: false),
            (features: AirshipFeature.tagsAndAttributes, channel: true, contact: false),
            (features: AirshipFeature([.tagsAndAttributes, .contacts]), channel: true, contact: true),
            (features: AirshipFeature([.tagsAndAttributes, .contacts, .push]), channel: true, contact: true)
        ]

        for rule in allows {
            #expect(DefaultSubscriptionsProvider.allowsChannel(rule.features) == rule.channel)
            #expect(DefaultSubscriptionsProvider.allowsContact(rule.features) == rule.contact)
        }
    }

    @Test
    func withoutTagsAndAttributesNothingIsReadAndBothKindsAreDisabled() async {
        let collector = Collector()
        collector.start(makeProvider(features: []).updates())

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .error(.privacyDisabled),
                contact: .error(.privacyDisabled)
            )
        })
        #expect(channelFetcher.count == 0)
        #expect(contactFetcher.count == 0)
        #expect(collector.error == nil)
    }

    @Test
    func withoutContactsOnlyTheContactListsAreDisabled() async {
        let collector = Collector()
        collector.start(makeProvider(features: [.tagsAndAttributes]).updates())

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .loaded(Self.channelLists),
                contact: .error(.privacyDisabled)
            )
        })
        #expect(contactFetcher.count == 0)
    }

    @Test
    func disablingContactsDisablesOnlyTheContactListsAndLeavesTheChannelAlone() async {
        let collector = await started()
        let count = collector.snapshots.count

        privacy.send([.tagsAndAttributes])

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .loaded(Self.channelLists),
                contact: .error(.privacyDisabled)
            )
        })
        #expect(collector.snapshots.count == count + 1)
        #expect(channelFetcher.count == 1)
    }

    @Test
    func enablingContactsAgainReadsTheContactListsAgain() async {
        let collector = Collector()
        collector.start(makeProvider(features: [.tagsAndAttributes]).updates())
        _ = await eventually { collector.last?.contact == .error(.privacyDisabled) }
        let gate = contactFetcher.hold()

        privacy.send([.tagsAndAttributes, .contacts])

        #expect(await eventually { collector.last?.contact == .loading })
        await gate.release()
        #expect(await eventually { collector.last == everythingLoaded })
        #expect(channelFetcher.count == 1)
    }

    @Test
    func enablingContactsWhenTheReadFailsIsAnErrorOfTheContactLists() async {
        let collector = Collector()
        collector.start(makeProvider(features: [.tagsAndAttributes]).updates())
        _ = await eventually { collector.last?.contact == .error(.privacyDisabled) }
        contactFetcher.fail()

        privacy.send([.tagsAndAttributes, .contacts])

        #expect(await eventually { collector.last?.contact == .error(.failed) })
        #expect(collector.error == nil)
    }

    @Test
    func enablingTagsAndAttributesReadsEveryKindThatIsNowAllowed() async {
        let collector = Collector()
        collector.start(makeProvider(features: []).updates())
        _ = await eventually { collector.last?.channel == .error(.privacyDisabled) }

        privacy.send([.tagsAndAttributes, .contacts])

        #expect(await eventually { collector.last == everythingLoaded })
    }

    @Test
    func aPrivacyChangeThatChangesNothingYieldsNoSnapshot() async {
        let collector = await started()
        let count = collector.snapshots.count

        privacy.send([.tagsAndAttributes, .contacts, .push])
        await settle()

        #expect(collector.snapshots.count == count)
        #expect(channelFetcher.count == 1)
        #expect(contactFetcher.count == 1)
    }

    @Test
    func aPrivacyChangeKeepsAFailedKindFailed() async {
        contactFetcher.fail()
        let collector = await startedWithContactFailed()

        privacy.send([.tagsAndAttributes, .contacts, .push])
        await settle()

        #expect(collector.last?.contact == .error(.failed))
        #expect(contactFetcher.count == 1)
    }

    @Test
    func disablingAKindWhileItIsLoadingDropsWhatItReads() async {
        let gate = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())
        _ = await eventually { contactFetcher.count == 1 }

        privacy.send([.tagsAndAttributes])
        #expect(await eventually { collector.last?.contact == .error(.privacyDisabled) })
        await gate.release()
        await settle()

        #expect(collector.last?.contact == .error(.privacyDisabled))
    }

    private func startedWithContactFailed() async -> Collector {
        let collector = Collector()
        collector.start(makeProvider().updates())
        _ = await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .loaded(Self.channelLists),
                contact: .error(.failed)
            )
        }
        return collector
    }

    // MARK: - Refreshing

    @Test
    func refreshingOneKindReadsOnlyThatKind() async {
        let collector = await started()
        contactFetcher.set(["offers": ["email"]])
        let gate = contactFetcher.hold()

        collector.refresh([.contact])

        #expect(await eventually { collector.last?.contact == .loading })
        #expect(collector.last?.channel == .loaded(Self.channelLists))
        await gate.release()
        #expect(await eventually { collector.last?.contact == .loaded(["offers": ["email"]]) })
        #expect(channelFetcher.count == 1)
        #expect(contactFetcher.count == 2)
    }

    @Test
    func refreshingEveryKindReadsEveryKind() async {
        let collector = await started()
        channelFetcher.set(["promos"])
        contactFetcher.set([:])

        collector.refresh([.channel, .contact])

        #expect(await eventually {
            collector.last == SubscriptionsSnapshot(channel: .loaded(["promos"]), contact: .loaded([:]))
        })
        #expect(channelFetcher.count == 2)
        #expect(contactFetcher.count == 2)
    }

    @Test
    func refreshingAKindThatIsLoadingDoesNotReadAgain() async {
        let gate = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())
        _ = await eventually { contactFetcher.count == 1 }

        collector.refresh([.contact])
        collector.refresh([.contact])
        await settle()

        #expect(contactFetcher.count == 1)
        await gate.release()
        #expect(await eventually { collector.last == everythingLoaded })
    }

    @Test
    func refreshingRetriesAFailedKind() async {
        contactFetcher.fail()
        let collector = await startedWithContactFailed()
        contactFetcher.set(Self.contactLists)

        collector.refresh([.contact])

        #expect(await eventually { collector.last == everythingLoaded })
    }

    @Test
    func refreshingAKindThatFailsAgainIsAnError() async {
        contactFetcher.fail()
        let collector = await startedWithContactFailed()

        collector.refresh([.contact])
        await settle()

        #expect(collector.last?.contact == .error(.failed))
        #expect(contactFetcher.count == 2)
    }

    @Test
    func refreshingAKindThePrivacySettingsDisableDoesNothing() async {
        let collector = Collector()
        collector.start(makeProvider(features: [.tagsAndAttributes]).updates())
        _ = await eventually {
            collector.last == SubscriptionsSnapshot(
                channel: .loaded(Self.channelLists),
                contact: .error(.privacyDisabled)
            )
        }

        collector.refresh([.channel, .contact])
        await settle()

        #expect(contactFetcher.count == 0)
        #expect(collector.last?.contact == .error(.privacyDisabled))
        // The channel lists are allowed, so they are read again.
        #expect(channelFetcher.count == 2)
    }

    @Test
    func refreshingBeforeThePrivacySettingsAreKnownDoesNothing() async {
        let collector = Collector()
        let updates = makeProvider().updates()
        collector.start(updates)

        updates.refresh([.channel, .contact])
        _ = await eventually { collector.last == everythingLoaded }

        #expect(channelFetcher.count == 1)
        #expect(contactFetcher.count == 1)
    }

    @Test
    func refreshingASessionLeavesOtherSessionsAlone() async {
        let provider = makeProvider()
        let first = Collector()
        let second = Collector()
        first.start(provider.updates())
        second.start(provider.updates())
        _ = await eventually { first.last == everythingLoaded && second.last == everythingLoaded }
        let secondCount = second.snapshots.count

        first.refresh([.channel])
        _ = await eventually { channelFetcher.count == 3 }
        await settle()

        // Two sessions read the channel lists once each, and the refresh of the first one read them again.
        #expect(channelFetcher.count == 3)
        #expect(second.snapshots.count == secondCount)
        #expect(second.last == everythingLoaded)
    }

    @Test
    func refreshingAfterTheConsumerCancelledDoesNothing() async {
        let collector = await started()
        collector.cancel()
        await settle()

        collector.refresh([.channel, .contact])
        await settle()

        #expect(channelFetcher.count == 1)
        #expect(contactFetcher.count == 1)
    }

    // MARK: - The contact changing

    @Test
    func aNewIdentityReadsTheContactListsAgainAndLeavesTheChannelListsAlone() async {
        let collector = await started()
        contactFetcher.set(["offers": ["email"]])
        let gate = contactFetcher.hold()

        identity.send("user-2")

        #expect(await eventually { collector.last?.contact == .loading })
        await gate.release()
        #expect(await eventually { collector.last?.contact == .loaded(["offers": ["email"]]) })
        #expect(channelFetcher.count == 1)
        #expect(contactFetcher.count == 2)
    }

    @Test
    func theIdentityTheListsWereReadForDoesNotReadAgain() async {
        _ = await started()

        identity.send("user-1")
        await settle()

        #expect(contactFetcher.count == 1)
    }

    @Test
    func anIdentityThatIsNilIsAnIdentityToo() async {
        let collector = await started()

        identity.send(nil)
        _ = await eventually { contactFetcher.count == 2 }
        #expect(await eventually { collector.last == everythingLoaded })

        identity.send(nil)
        await settle()
        #expect(contactFetcher.count == 2)
    }

    @Test
    func aNewIdentityWhileReadingStartsTheReadOverAndDropsTheOldResult() async {
        let gate = contactFetcher.hold()
        let collector = Collector()
        collector.start(makeProvider().updates())
        _ = await eventually { contactFetcher.count == 1 }

        contactFetcher.set(["offers": ["email"]])
        identity.send("user-2")
        _ = await eventually { contactFetcher.count == 2 }
        await gate.release()

        #expect(await eventually { collector.last?.contact == .loaded(["offers": ["email"]]) })
        #expect(!collector.snapshots.contains { $0.contact == .loaded(Self.contactLists) })
    }

    @Test
    func aNewIdentityWhileContactsAreDisabledReadsNothing() async {
        let collector = Collector()
        collector.start(makeProvider(features: [.tagsAndAttributes]).updates())
        _ = await eventually { collector.last?.contact == .error(.privacyDisabled) }

        identity.send("user-2")
        await settle()

        #expect(contactFetcher.count == 0)
        #expect(collector.last?.contact == .error(.privacyDisabled))
    }

    @Test
    func aNewIdentityClearsAFailedContactRead() async {
        contactFetcher.fail()
        let collector = await startedWithContactFailed()
        contactFetcher.set(Self.contactLists)

        identity.send("user-2")

        #expect(await eventually { collector.last == everythingLoaded })
    }

    // MARK: - Applying edits

    @Test
    func applyForwardsTheEdit() {
        var applied: [SubscriptionsEdit] = []
        let provider = makeProvider(apply: { applied.append($0) })

        provider.apply(.channel(listID: "alerts", subscribe: false))
        provider.apply(.contact(listID: "news", scopes: ["app"], subscribe: true))

        #expect(applied == [
            .channel(listID: "alerts", subscribe: false),
            .contact(listID: "news", scopes: ["app"], subscribe: true)
        ])
    }

    // MARK: - Scopes

    @Test
    func scopeNamesAreSplitIntoKnownAndUnknown() {
        let (known, unknown) = DefaultSubscriptionsProvider.splitScopes(["app", "fax", "SMS", "email"])

        #expect(Set(known) == [.app, .email, .sms])
        #expect(unknown.sorted() == ["fax"])
    }

    @Test
    func knownScopesLeaveNothingUnknown() {
        let (known, unknown) = DefaultSubscriptionsProvider.splitScopes(["app", "web", "email", "sms"])

        #expect(Set(known) == [.app, .web, .email, .sms])
        #expect(unknown.isEmpty)
    }

    @Test
    func noScopesAreKnownWhenAllAreUnknown() {
        let (known, unknown) = DefaultSubscriptionsProvider.splitScopes(["fax"])

        #expect(known.isEmpty)
        #expect(unknown == ["fax"])
    }
}
