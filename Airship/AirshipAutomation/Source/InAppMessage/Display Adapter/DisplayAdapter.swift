/* Copyright Airship and Contributors */

import Foundation

@_spi(AirshipInternal) import AirshipCore

// Internal display adapter
protocol DisplayAdapter: Sendable {
    @MainActor
    var isReady: Bool { get }

    func waitForReady() async

    @MainActor
    func display(
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult
}

enum DisplayResult: Sendable, Equatable {
    case cancel
    case finished
    /// Dismissed without ever becoming visible. `cancel` is the dismissal's own cancel flag.
    case dropped(cancel: Bool)
}
