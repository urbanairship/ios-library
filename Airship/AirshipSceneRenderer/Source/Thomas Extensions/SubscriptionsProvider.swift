/* Copyright Airship and Contributors */

import Foundation

/// Supplies the user's subscription lists to scenes and applies subscription edits on their behalf.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
@MainActor
public protocol SubscriptionsProvider: Sendable {

    /// Starts following the user's subscriptions. Each call starts an independent session, so
    /// controllers that are siblings or nested do not affect each other.
    func updates() -> SubscriptionsUpdates

    /// Applies an already validated edit. Fire-and-forget: the effect is observed as a new
    /// snapshot on the ``SubscriptionsUpdates/snapshots`` of every session.
    func apply(_ edit: SubscriptionsEdit)
}

/// One session of following the user's subscriptions.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public struct SubscriptionsUpdates: Sendable {

    /// Full snapshots of the user's subscriptions: the first one right away, with the lists of each
    /// kind that is still loading, then a new one after every change. The stream ends only by
    /// throwing, or when the consumer cancels it. Throw ``SubscriptionsError`` to say why; any other
    /// error is treated as `.failed`. A kind of list that cannot be read is not an error of the
    /// stream: it is in the snapshot, as ``SubscriptionsListState/error(_:)``.
    public let snapshots: AsyncThrowingStream<SubscriptionsSnapshot, any Error>

    /// Reads the given kinds of list again. Fire-and-forget: the effect is observed as a new
    /// snapshot. A kind that is already being read, or that the privacy settings do not allow, is
    /// left alone.
    public let refresh: @MainActor @Sendable (_ types: Set<SubscriptionsListType>) -> Void

    public init(
        snapshots: AsyncThrowingStream<SubscriptionsSnapshot, any Error>,
        refresh: @escaping @MainActor @Sendable (_ types: Set<SubscriptionsListType>) -> Void
    ) {
        self.snapshots = snapshots
        self.refresh = refresh
    }
}

/// Why the subscriptions of a session could not be followed at all.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public enum SubscriptionsError: Error, Sendable, Equatable {
    /// The SDK is not ready, or no provider is available.
    case unavailable
    /// Anything else.
    case failed
}

/// Why one kind of list could not be read.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public enum SubscriptionsListError: String, Sendable, Equatable, Hashable {
    /// Reading failed or took too long, such as a network failure. Reading again can recover it.
    case failed
    /// A privacy feature the kind of list needs is disabled. It recovers when the feature is
    /// enabled again.
    case privacyDisabled = "privacy_disabled"
}

/// The kind of a subscription list.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public enum SubscriptionsListType: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case channel
    case contact
}

/// Where one kind of list is in being read.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public enum SubscriptionsListState<Lists: Sendable & Equatable>: Sendable, Equatable {
    /// Being read, so the lists are not known.
    case loading
    case loaded(Lists)
    case error(SubscriptionsListError)

    /// The lists, when loaded.
    public var lists: Lists? {
        if case .loaded(let lists) = self { return lists }
        return nil
    }
}

/// Everything the user is subscribed to, kind by kind.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public struct SubscriptionsSnapshot: Sendable, Equatable {
    /// Channel subscription list ids the user is subscribed to.
    public var channel: SubscriptionsListState<Set<String>>

    /// Contact subscription list id to the scopes the user is subscribed with.
    public var contact: SubscriptionsListState<[String: Set<String>]>

    public init(
        channel: SubscriptionsListState<Set<String>> = .loading,
        contact: SubscriptionsListState<[String: Set<String>]> = .loading
    ) {
        self.channel = channel
        self.contact = contact
    }

    /// Whether the lists of `type` are loaded, which is the only time they can be changed.
    public func isLoaded(_ type: SubscriptionsListType) -> Bool {
        switch type {
        case .channel: channel.lists != nil
        case .contact: contact.lists != nil
        }
    }
}

/// A subscribe or unsubscribe of one subscription list.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public enum SubscriptionsEdit: Sendable, Equatable {
    case channel(listID: String, subscribe: Bool)
    case contact(listID: String, scopes: Set<String>, subscribe: Bool)
}

@_spi(AirshipInternal)
extension SubscriptionsEdit {
    /// The kind of list this edit changes.
    public var listType: SubscriptionsListType {
        switch self {
        case .channel: .channel
        case .contact: .contact
        }
    }

    /// `lists` after this edit. Subscribing and unsubscribing are idempotent. An edit of the other
    /// kind changes nothing.
    public func applying(to lists: Set<String>) -> Set<String> {
        guard case .channel(let listID, let subscribe) = self else { return lists }

        var result = lists
        if subscribe {
            result.insert(listID)
        } else {
            result.remove(listID)
        }
        return result
    }

    /// `lists` after this edit. Subscribing and unsubscribing are idempotent, and a list with no
    /// scopes left is dropped. An edit of the other kind changes nothing.
    public func applying(to lists: [String: Set<String>]) -> [String: Set<String>] {
        guard case .contact(let listID, let scopes, let subscribe) = self else { return lists }

        var result = lists
        var current = result[listID, default: []]
        let normalizedScopes = scopes.map { $0.lowercased() }
        if subscribe {
            current.formUnion(normalizedScopes)
        } else {
            current.subtract(normalizedScopes)
        }
        result[listID] = current.isEmpty ? nil : current
        return result
    }
}
