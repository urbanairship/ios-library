/* Copyright Airship and Contributors */

@_spi(AirshipInternal) import AirshipSceneRenderer
@_spi(AirshipInternal) import AirshipCore
import Combine
import Foundation

/// The subscriptions provider the SDK wires up by default. Each session reads the channel and the
/// contact subscription lists on their own, and keeps each current from its edit publisher and the
/// privacy settings. The contact lists are also read again when the named user changes.
///
/// Airship must be flying to create one: the default initializer reads the channel, contact and
/// privacy manager from `Airship`.
/// - Note: For internal use only. :nodoc:
@MainActor
final class DefaultSubscriptionsProvider: SubscriptionsProvider {

    /// The enabled privacy features. The stream starts with the current features, like the privacy
    /// manager's, and every call returns a new stream.
    typealias Privacy = @MainActor @Sendable () -> AsyncStream<AirshipFeature>
    typealias Apply = @MainActor @Sendable (SubscriptionsEdit) -> Void

    /// How one kind of list is read and followed.
    struct ListSource<Lists: Sendable & Equatable>: Sendable {
        var fetch: @MainActor @Sendable () async throws -> Lists
        /// Whether the privacy features let the SDK read and change this kind of list.
        var isAllowed: @Sendable (AirshipFeature) -> Bool
        var edits: @MainActor @Sendable () -> AnyPublisher<SubscriptionsEdit, Never>
        /// The lists after an edit. Subscribing and unsubscribing are idempotent.
        var fold: @Sendable (Lists, SubscriptionsEdit) -> Lists
        /// Publishes a token for what the lists belong to. Every time it publishes a token different
        /// from the one before, the lists are read again. The first token is the baseline.
        var identity: (@MainActor @Sendable () -> AnyPublisher<String?, Never>)?

        init(
            fetch: @escaping @MainActor @Sendable () async throws -> Lists,
            isAllowed: @escaping @Sendable (AirshipFeature) -> Bool,
            edits: @escaping @MainActor @Sendable () -> AnyPublisher<SubscriptionsEdit, Never>,
            fold: @escaping @Sendable (Lists, SubscriptionsEdit) -> Lists,
            identity: (@MainActor @Sendable () -> AnyPublisher<String?, Never>)? = nil
        ) {
            self.fetch = fetch
            self.isAllowed = isAllowed
            self.edits = edits
            self.fold = fold
            self.identity = identity
        }
    }

    private let privacy: Privacy
    private let channel: ListSource<Set<String>>
    private let contact: ListSource<[String: Set<String>]>
    private let loadTimeout: TimeInterval
    private let applyEdit: Apply

    init(
        privacy: @escaping Privacy,
        channel: ListSource<Set<String>>,
        contact: ListSource<[String: Set<String>]>,
        loadTimeout: TimeInterval = 30,
        apply: @escaping Apply
    ) {
        self.privacy = privacy
        self.channel = channel
        self.contact = contact
        self.loadTimeout = loadTimeout
        self.applyEdit = apply
    }

    convenience init(
        contact: any AirshipContact = Airship.contact,
        channel: any AirshipChannel = Airship.channel,
        privacyManager: any AirshipPrivacyManager = Airship.privacyManager
    ) {
        self.init(
            privacy: { privacyManager.updates },
            channel: ListSource(
                fetch: { Set(try await channel.fetchSubscriptionLists()) },
                isAllowed: { DefaultSubscriptionsProvider.allowsChannel($0) },
                edits: { channel.subscriptionListEdits.compactMap { $0.asEdit }.eraseToAnyPublisher() },
                fold: { lists, edit in edit.applying(to: lists) }
            ),
            contact: ListSource(
                fetch: {
                    try await contact.fetchSubscriptionLists().mapValues { scopes in
                        Set(scopes.map { $0.rawValue.lowercased() })
                    }
                },
                isAllowed: { DefaultSubscriptionsProvider.allowsContact($0) },
                edits: { contact.subscriptionListEdits.compactMap { $0.asEdit }.eraseToAnyPublisher() },
                fold: { lists, edit in edit.applying(to: lists) },
                // A different named user means different contact subscriptions.
                identity: { contact.namedUserIDPublisher }
            ),
            apply: { edit in
                switch edit {
                case .channel(let listID, let subscribe):
                    let editor = channel.editSubscriptionLists()
                    if subscribe {
                        editor.subscribe(listID)
                    } else {
                        editor.unsubscribe(listID)
                    }
                    editor.apply()
                case .contact(let listID, let scopes, let subscribe):
                    let (known, unknown) = DefaultSubscriptionsProvider.splitScopes(scopes)
                    if !unknown.isEmpty {
                        AirshipLogger.warn("Ignoring unrecognized scopes \(unknown) for subscription list \(listID)")
                        return
                    }
                    guard !known.isEmpty else { return }

                    let editor = contact.editSubscriptionLists()
                    for scope in known {
                        if subscribe {
                            editor.subscribe(listID, scope: scope)
                        } else {
                            editor.unsubscribe(listID, scope: scope)
                        }
                    }
                    editor.apply()
                @unknown default:
                    AirshipLogger.error("Unexpected subscriptions edit \(edit)")
                }
            }
        )
    }

    func updates() -> SubscriptionsUpdates {
        var session: SubscriptionsSession!
        let snapshots = AsyncThrowingStream<SubscriptionsSnapshot, any Error> { continuation in
            session = SubscriptionsSession(
                channel: ListFolder(source: channel, loadTimeout: loadTimeout),
                contact: ListFolder(source: contact, loadTimeout: loadTimeout),
                continuation: continuation
            )
            continuation.onTermination = { [session] _ in
                Task { @MainActor in session?.stop() }
            }
        }

        session.start(privacy: privacy)
        return SubscriptionsUpdates(
            snapshots: snapshots,
            refresh: { [session] types in session?.refresh(types) }
        )
    }

    func apply(_ edit: SubscriptionsEdit) {
        applyEdit(edit)
    }

    /// Reading and changing channel lists needs tags and attributes.
    nonisolated static func allowsChannel(_ features: AirshipFeature) -> Bool {
        features.contains(.tagsAndAttributes)
    }

    /// Reading and changing contact lists needs tags and attributes and contacts.
    nonisolated static func allowsContact(_ features: AirshipFeature) -> Bool {
        features.contains(.tagsAndAttributes) && features.contains(.contacts)
    }

    /// Splits scope names from a scene into the ones the SDK knows and the rest.
    nonisolated static func splitScopes(_ names: Set<String>) -> (known: [ChannelScope], unknown: [String]) {
        var known: [ChannelScope] = []
        var unknown: [String] = []
        names.forEach { name in
            if let parsed = ChannelScope(rawValue: name.lowercased()) {
                known.append(parsed)
            } else {
                unknown.append(name)
            }
        }
        return (known, unknown)
    }
}

/// Yields a snapshot right away, and a new one whenever either kind of list changes. Everything
/// here runs on the main actor, so changes are applied one at a time and nothing needs a lock.
@MainActor
private final class SubscriptionsSession {
    private let channel: ListFolder<Set<String>>
    private let contact: ListFolder<[String: Set<String>]>
    private let continuation: AsyncThrowingStream<SubscriptionsSnapshot, any Error>.Continuation
    private var snapshot = SubscriptionsSnapshot()
    private var isStopped = false

    init(
        channel: ListFolder<Set<String>>,
        contact: ListFolder<[String: Set<String>]>,
        continuation: AsyncThrowingStream<SubscriptionsSnapshot, any Error>.Continuation
    ) {
        self.channel = channel
        self.contact = contact
        self.continuation = continuation
    }

    func start(privacy: @MainActor @Sendable () -> AsyncStream<AirshipFeature>) {
        channel.onChange = { [weak self] state in
            self?.update { $0.channel = state }
        }
        contact.onChange = { [weak self] state in
            self?.update { $0.contact = state }
        }

        continuation.yield(snapshot)
        channel.start(privacy: privacy())
        contact.start(privacy: privacy())
    }

    func refresh(_ types: Set<SubscriptionsListType>) {
        if types.contains(.channel) { channel.refresh() }
        if types.contains(.contact) { contact.refresh() }
    }

    func stop() {
        isStopped = true
        channel.stop()
        contact.stop()
    }

    private func update(_ change: (inout SubscriptionsSnapshot) -> Void) {
        guard !isStopped else { return }

        var updated = snapshot
        change(&updated)
        guard updated != snapshot else { return }

        snapshot = updated
        continuation.yield(updated)
    }
}

/// Follows one kind of list: reads it when the privacy settings allow, keeps it current from its
/// edits, and reads it again on request or when what it belongs to changes.
@MainActor
private final class ListFolder<Lists: Sendable & Equatable> {
    private let source: DefaultSubscriptionsProvider.ListSource<Lists>
    private let loadTimeout: TimeInterval

    var onChange: (@MainActor (SubscriptionsListState<Lists>) -> Void)?
    private(set) var state: SubscriptionsListState<Lists> = .loading

    private var features: AirshipFeature?
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var privacyTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    // A token that was never published is `nil`, one that was published as nil is `.some(nil)`.
    private var latestToken: String??
    private var isStopped = false

    init(source: DefaultSubscriptionsProvider.ListSource<Lists>, loadTimeout: TimeInterval) {
        self.source = source
        self.loadTimeout = loadTimeout
    }

    /// Starts following. The edits and the identity are followed before anything is read, so the
    /// identity the first read is for is the baseline.
    func start(privacy: AsyncStream<AirshipFeature>) {
        guard !isStopped else { return }

        source.edits()
            .sink { [weak self] edit in self?.receive(edit) }
            .store(in: &cancellables)

        source.identity?()
            .sink { [weak self] token in self?.identityChanged(to: token) }
            .store(in: &cancellables)

        privacyTask = Task { @MainActor [weak self] in
            for await features in privacy {
                if Task.isCancelled { return }
                self?.featuresChanged(to: features)
            }
        }
    }

    func stop() {
        isStopped = true
        cancellables.removeAll()
        privacyTask?.cancel()
        privacyTask = nil
        loadTask?.cancel()
        loadTask = nil
    }

    /// Reads the lists again. Nothing is done while they are being read, or while the privacy
    /// settings do not allow them: the privacy stream recovers that.
    func refresh() {
        guard !isStopped, loadTask == nil, isAllowed else { return }
        load()
    }

    private var isAllowed: Bool {
        features.map(source.isAllowed) ?? false
    }

    private func featuresChanged(to newFeatures: AirshipFeature) {
        guard !isStopped else { return }

        let wasAllowed = features.map(source.isAllowed)
        features = newFeatures

        if source.isAllowed(newFeatures) {
            // The first features, or the feature was enabled again.
            if wasAllowed != true {
                load()
            }
        } else if wasAllowed != false {
            loadTask?.cancel()
            loadTask = nil
            set(.error(.privacyDisabled))
        }
    }

    private func identityChanged(to token: String?) {
        let previous = latestToken
        latestToken = .some(token)

        // The first token is the baseline.
        guard let previous, previous != token, !isStopped, isAllowed else { return }
        load()
    }

    private func receive(_ edit: SubscriptionsEdit) {
        guard !isStopped else { return }

        switch state {
        case .loaded(let lists):
            let updated = source.fold(lists, edit)
            if updated != lists {
                set(.loaded(updated))
            }
        case .loading:
            break
        case .error:
            break
        @unknown default:
            break
        }
    }

    /// Reads the lists, replacing a read that is in flight. The lists are unknown until it ends.
    private func load() {
        guard !isStopped else { return }

        generation += 1
        let generation = generation
        loadTask?.cancel()
        set(.loading)

        let fetch = source.fetch
        let timeout = loadTimeout
        loadTask = Task { @MainActor [weak self] in
            let lists: Lists?
            do {
                lists = try await attempt(timeout: timeout) { try await fetch() }
            } catch {
                // Cancelled: superseded or stopped.
                return
            }

            guard let self, !self.isStopped, self.generation == generation else { return }
            self.loadTask = nil

            if let lists {
                self.set(.loaded(lists))
            } else {
                AirshipLogger.warn("Failed to load the \(Lists.self) subscription lists")
                self.set(.error(.failed))
            }
        }
    }

    private func set(_ newState: SubscriptionsListState<Lists>) {
        guard newState != state else { return }
        state = newState
        onChange?(newState)
    }
}

private extension SubscriptionListEdit {
    var asEdit: SubscriptionsEdit? {
        switch self {
        case .subscribe(let listID): .channel(listID: listID, subscribe: true)
        case .unsubscribe(let listID): .channel(listID: listID, subscribe: false)
        @unknown default:
            nil
        }
    }
}

private extension ScopedSubscriptionListEdit {
    var asEdit: SubscriptionsEdit? {
        switch self {
        case .subscribe(let listID, let scope):
            .contact(listID: listID, scopes: [scope.rawValue], subscribe: true)
        case .unsubscribe(let listID, let scope):
            .contact(listID: listID, scopes: [scope.rawValue], subscribe: false)
        @unknown default:
            nil
        }
    }
}

/// Runs `operation` and returns what it returns, or `nil` when it fails or takes longer than
/// `timeout` seconds. `operation` is cancelled on a timeout, but not waited for, since it may
/// not honor cancellation. Throws only when the caller is cancelled.
@MainActor
private func attempt<T: Sendable>(
    timeout: TimeInterval,
    _ operation: @escaping @MainActor @Sendable () async throws -> T
) async throws -> T? {
    var continuation: AsyncStream<T?>.Continuation!
    let results = AsyncStream<T?> { continuation = $0 }
    let yield = continuation!

    let work = Task { @MainActor in
        do {
            yield.yield(try await operation())
        } catch {
            yield.yield(nil)
        }
    }
    let timer = Task {
        try? await Task.sleep(nanoseconds: UInt64(max(0, timeout) * 1_000_000_000))
        yield.yield(nil)
    }
    defer {
        work.cancel()
        timer.cancel()
        yield.finish()
    }

    var iterator = results.makeAsyncIterator()
    let first = await iterator.next()
    try Task.checkCancellation()
    return first ?? nil
}
