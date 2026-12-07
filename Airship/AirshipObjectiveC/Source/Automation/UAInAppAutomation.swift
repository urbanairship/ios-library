/* Copyright Airship and Contributors */

public import Foundation

import AirshipCore
import AirshipAutomation

/**
 * In-App Automation
 */
@objc
public final class UAInAppAutomation: NSObject, Sendable {

    override init() {
        super.init()
    }

    /// In-App messaging
    @objc
    public let inAppMessaging: UAInAppMessaging = UAInAppMessaging()

    /// Paused state of in-app automation.
    @objc
    @MainActor
    public var isPaused: Bool {
        get {
            return Airship.inAppAutomation.isPaused
        }
        set {
            Airship.inAppAutomation.isPaused = newValue
        }
    }

    /// Adds `value` to the count of every manual trigger named `name`, firing any that reach their goal.
    /// - Parameters:
    ///   - name: The manual trigger name.
    ///   - value: The amount to add.
    @objc
    public func incrementManualTrigger(name: String, value: Double) {
        Airship.inAppAutomation.incrementManualTrigger(name: name, value: value)
    }

    /// Adds 1 to the count of every manual trigger named `name`, firing any that reach their goal.
    /// - Parameter name: The manual trigger name.
    @objc
    public func incrementManualTrigger(name: String) {
        Airship.inAppAutomation.incrementManualTrigger(name: name)
    }

    /// Display interval
    @objc
    @MainActor
    public var displayInterval: TimeInterval {
        get {
            return Airship.inAppAutomation.inAppMessaging.displayInterval
        }
        set {
            Airship.inAppAutomation.inAppMessaging.displayInterval = newValue
        }
    }

}
