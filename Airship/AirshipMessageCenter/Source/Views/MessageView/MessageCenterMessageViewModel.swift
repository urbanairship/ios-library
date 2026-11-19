/* Copyright Airship and Contributors */

public import Combine

import AirshipCore
@_spi(AirshipInternal) import AirshipScenes

/// A view model for a message.
@MainActor
public final class MessageCenterMessageViewModel: ObservableObject {
    /// The message ID.
    public let messageID: String

    /// The message.
    @Published
    public var message: MessageCenterMessage? = nil

    /// Initializer.
    /// - Parameters:
    ///   - messageID: The message ID.
    public init(messageID: String) {
        self.messageID = messageID
    }

    private var fetchMessageTask: Task<MessageCenterMessage, any Error>? = nil
    
    private var thomasAnalytics: ThomasDisplayListener? = nil
    let thomasDismissHandle: ThomasDismissHandle = .init()

    func makeAnalytics(
        messageCenter: DefaultMessageCenter = Airship.internalMessageCenter,
        onDismiss: @MainActor @escaping () -> Void
    ) -> ThomasDisplayListener? {
        guard let message else { return nil }

        if let cached = thomasAnalytics {
            return cached
        }

        let result = ThomasDisplayListener(
            analytics: DefaultMessageViewAnalytics(
                message: message,
                eventRecorder: ThomasLayoutEventRecorder(
                    airshipAnalytics: messageCenter.analytics,
                    meteredUsage: messageCenter.meteredUsage
                ),
                historyStorage: MessageDisplayHistoryStore(
                    storageGetter: { messageID in
                        await messageCenter.internalInbox.associatedData(forID: messageID).displayHistory
                    },
                    storageSetter: { messageID, data in
                        await messageCenter.internalInbox.saveDisplayHistory(for: messageID, history: data)
                    })
            ),
            onDismiss: { _ in
                onDismiss()
            }
        )

        thomasAnalytics = result
        return result
    }
    
    /// Seeds a native message's `randomize_children` orders per message and channel, so reopening it keeps them.
    ///
    /// - Parameter channel: the channel whose ID keys the seed
    /// - Returns: `<messageID>:<channelID>`, or the message ID alone before the channel registers
    func makeRandomSeed(channel: any AirshipChannel = Airship.channel) -> String {
        [messageID, channel.identifier]
            .compactMap { $0 }
            .joined(separator: ":")
    }

    func getOrCreateNativeStateStorage(
        messageCenter: DefaultMessageCenter = Airship.internalMessageCenter
    ) -> any LayoutDataStorage {
        return messageCenter.internalInbox.getNativeStateStorage(for: messageID)
    }

    /// Fetches the message.
    /// - Returns: The message.
    @MainActor
    public func fetchMessage() async -> MessageCenterMessage? {
        return try? await fetchMessageThrowing()
    }
    
    /// Fetches the message.
    ///  - Throws: An error of type `MessageCenterMessageError`
    /// - Returns: The message.
    @MainActor
    public func fetchMessageThrowing() async throws -> MessageCenterMessage {
        _ = try await fetchMessageTask?.value

        if let message = message {
            return message
        }

        let task = Task {
            var message = await Airship.messageCenter.inbox.message(
                forID: messageID
            )
            
            do {
                if message == nil {
                    try await Airship.messageCenter.inbox.refreshMessagesThrowing()
                    message = await Airship.messageCenter.inbox.message(
                        forID: messageID
                    )
                }
            } catch {
                throw MessageCenterMessageError.failedToFetchMessage
            }
            
            if let message {
                return message
            } else {
                throw MessageCenterMessageError.messageGone
            }
        }
        
        self.fetchMessageTask = task
        defer {
            // Clear a finished fetch so a failure can be retried. A newer
            // fetch may have replaced it already, so only clear our own.
            if self.fetchMessageTask == task {
                self.fetchMessageTask = nil
            }
        }

        let result = try await task.value
        self.message = result
        
        return result
    }

    /// Marks the message as read.
    /// - Returns: `true` if the message was marked as read, `false` otherwise.
    @discardableResult
    public func markRead() async -> Bool {
        guard let message = await fetchMessage() else { return false }
        await Airship.messageCenter.inbox.markRead(messageIDs: [message.id])
        return true
    }

    /// Deletes the message.
    /// - Returns: `true` if the message was deleted, `false` otherwise.
    @discardableResult
    public func delete() async -> Bool {
        guard let message = await fetchMessage() else { return false }
        await Airship.messageCenter.inbox.delete(messageIDs: [message.id])
        return true
    }
}
