/* Copyright Airship and Contributors */

import Combine
import Foundation
@_spi(AirshipInternal) import AirshipBasement

/// Loads the user's subscriptions for a `subscriptions_controller` and applies outcomes to them.
@MainActor
final class SubscriptionsState: ObservableObject {

    enum Status: Equatable {
        case loading
        case loaded(SubscriptionsSnapshot)
        case error(SubscriptionsError)
    }

    @Published
    private(set) var status: Status = .loading

    private let provider: any SubscriptionsProvider
    private var updates: SubscriptionsUpdates?
    private var streamTask: Task<Void, Never>?
    private var generation: Int = 0

    init(provider: any SubscriptionsProvider) {
        self.provider = provider
    }

    deinit {
        streamTask?.cancel()
    }

    /// Starts loading unless a stream is already active, including a first load still in flight.
    /// A stream that threw, or ended, is no longer active, so this starts a new one.
    func load() {
        guard streamTask == nil else { return }

        status = .loading
        generation += 1
        let generation = self.generation
        let updates = provider.updates()
        self.updates = updates

        streamTask = Task { @MainActor [weak self] in
            do {
                for try await snapshot in updates.snapshots {
                    guard let self, self.generation == generation else { return }
                    self.status = .loaded(snapshot)
                }
                self?.streamEnded(generation: generation, error: .failed)
            } catch is CancellationError {
                return
            } catch {
                let error = (error as? SubscriptionsError) ?? .failed
                self?.streamEnded(generation: generation, error: error)
            }
        }
    }

    /// Applies an outcome from the scene.
    func perform(_ outcome: ThomasOutcome.SubscriptionsOutcome) {
        if case .refresh(let types) = outcome.command {
            refresh(types: types)
            return
        }

        guard case .loaded(let snapshot) = status else {
            AirshipLogger.trace("Ignoring subscriptions outcome, subscriptions are not loaded")
            return
        }

        guard let edit = outcome.toEdit(
            channelSubscriptions: snapshot.channel.lists ?? [],
            contactSubscriptions: snapshot.contact.lists ?? [:]
        ) else {
            AirshipLogger.error("Ignoring malformed subscriptions outcome \(outcome)")
            return
        }

        guard snapshot.isLoaded(edit.listType) else {
            AirshipLogger.trace("Ignoring subscriptions outcome, \(edit.listType.rawValue) subscriptions are not loaded")
            return
        }

        provider.apply(edit)
    }

    /// Reads subscriptions again. In `error` the stream starts again, whatever the kinds. While
    /// loading, the first load is in flight and nothing is done. While loaded, the kinds are read
    /// again by the provider, which leaves alone a kind that cannot be.
    /// - Parameter types: The kinds of list to read again, or `nil` for every kind.
    private func refresh(types: [SubscriptionsListType]?) {
        switch status {
        case .error:
            load()
        case .loading:
            AirshipLogger.trace("Ignoring subscriptions refresh, subscriptions are loading")
        case .loaded:
            let requested = types.map(Set.init) ?? Set(SubscriptionsListType.allCases)
            guard !requested.isEmpty else {
                AirshipLogger.trace("Ignoring subscriptions refresh, no kinds of list were given")
                return
            }
            updates?.refresh(requested)
        }
    }

    private func streamEnded(generation: Int, error: SubscriptionsError) {
        guard self.generation == generation else { return }
        streamTask = nil
        updates = nil
        status = .error(error)
    }
}

extension SubscriptionsState.Status {
    /// The value published at `$subscriptions.current`. Collections are sorted so an unchanged
    /// snapshot always produces equal JSON.
    var json: AirshipJSON {
        switch self {
        case .loading:
            return ["status": "loading"]
        case .loaded(let snapshot):
            return [
                "status": "loaded",
                "channel": snapshot.channel.json { lists in
                    .array(lists.sorted().map { .string($0) })
                },
                "contact": snapshot.contact.json { lists in
                    .object(lists.mapValues { scopes in
                        .array(scopes.sorted().map { .string($0) })
                    })
                }
            ]
        case .error(let error):
            let type = switch error {
            case .unavailable: "unavailable"
            case .failed: "failed"
            }
            return [
                "status": "error",
                "error": ["type": .string(type)]
            ]
        }
    }
}

extension SubscriptionsListState {
    /// The value published for one kind of list. The lists are only there when loaded.
    func json(lists toJSON: (Lists) -> AirshipJSON) -> AirshipJSON {
        switch self {
        case .loading:
            return ["status": "loading"]
        case .loaded(let lists):
            return ["status": "loaded", "subscriptions": toJSON(lists)]
        case .error(let error):
            return [
                "status": "error",
                "error": ["type": .string(error.rawValue)]
            ]
        }
    }
}

extension ThomasOutcome.SubscriptionsOutcome {
    /// Resolves the outcome against what the user is subscribed to.
    /// - Returns: The edit to apply, or `nil` for `refresh` and for a malformed outcome.
    func toEdit(
        channelSubscriptions: Set<String>,
        contactSubscriptions: [String: Set<String>]
    ) -> SubscriptionsEdit? {
        switch self.command {
        case .refresh:
            return nil
        case .subscribe(let info):
            return info.isWellFormed ? info.toEdit(subscribe: true) : nil
        case .unsubscribe(let info):
            return info.isWellFormed ? info.toEdit(subscribe: false) : nil
        case .toggle(let info):
            guard info.isWellFormed else { return nil }

            // A contact list counts as subscribed only when every scope the outcome names is.
            let subscribed = switch info {
            case .channel(let subscriptionID):
                channelSubscriptions.contains(subscriptionID)
            case .contact(let subscriptionID, let scopes):
                scopes.isSubset(of: contactSubscriptions[subscriptionID] ?? [])
            }
            return info.toEdit(subscribe: !subscribed)
        }
    }
}

fileprivate extension ThomasOutcome.SubscriptionsOutcome.SubscriptionType {
    /// A non-empty list id and, for contact lists, non-empty scopes.
    var isWellFormed: Bool {
        switch self {
        case .channel(let subscriptionID):
            return !subscriptionID.isEmpty
        case .contact(let subscriptionID, let scopes):
            return !subscriptionID.isEmpty
                && !scopes.isEmpty
        }
    }

    func toEdit(subscribe: Bool) -> SubscriptionsEdit {
        switch self {
        case .channel(let subscriptionID):
            return .channel(listID: subscriptionID, subscribe: subscribe)
        case .contact(let subscriptionID, let scopes):
            return .contact(listID: subscriptionID, scopes: scopes, subscribe: subscribe)
        }
    }
}
