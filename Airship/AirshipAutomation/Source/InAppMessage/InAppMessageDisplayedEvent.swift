/* Copyright Airship and Contributors */

public import Foundation
public import AirshipCore

/// An in-app message that became visible on screen.
///
/// Emitted every time the message becomes visible, for any reason, not once per display, so it does not
/// count impressions. Holdouts never emit, since nothing is shown.
public struct InAppMessageDisplayedEvent: Sendable, Equatable {

    /// The schedule ID.
    public let scheduleID: String

    /// The message as scheduled. Its custom key-value pairs are in ``InAppMessage/extras``.
    public let message: InAppMessage

    /// The campaigns the message belongs to, as sent by Airship, including any categories.
    /// `nil` for app-defined messages and for messages that have none.
    public let campaigns: AirshipJSON?

    init(scheduleID: String, message: InAppMessage, campaigns: AirshipJSON?) {
        self.scheduleID = scheduleID
        self.message = message
        self.campaigns = campaigns
    }
}
