/* Copyright Airship and Contributors */

import CommonCrypto
import Foundation

public import AirshipCore

/// Automation trigger types
public enum EventAutomationTriggerType: String, Sendable, Codable, Equatable, CaseIterable {
    /// Foreground
    case foreground

    /// Background
    case background

    /// Screen view
    case screen

    /// Version update
    case version

    /// App init
    case appInit = "app_init"

    // Region enter
    case regionEnter = "region_enter"

    /// Region exit
    case regionExit = "region_exit"

    /// Custom event count
    case customEventCount = "custom_event_count"

    /// Custom event value
    case customEventValue = "custom_event_value"

    /// Feature flag interaction
    case featureFlagInteraction = "feature_flag_interaction"

    /// Active session
    case activeSession = "active_session"
    
    /// IAX display
    case inAppDisplay = "in_app_display"
    
    /// IAX resolution
    case inAppResolution = "in_app_resolution"
    
    /// IAX button tap
    case inAppButtonTap = "in_app_button_tap"
    
    /// IAX permission result
    case inAppPermissionResult = "in_app_permission_result"
    
    /// IAX form display
    case inAppFormDisplay = "in_app_form_display"
    
    /// IAX form result
    case inAppFormResult = "in_app_form_result"
    
    /// IAX gesture
    case inAppGesture = "in_app_gesture"
    
    /// IAX pager completed
    case inAppPagerCompleted = "in_app_pager_completed"
    
    /// IAX pager summary
    case inAppPagerSummary = "in_app_pager_summary"
    
    /// IAX page swipe
    case inAppPageSwipe = "in_app_page_swipe"
    
    /// IAX page view
    case inAppPageView = "in_app_page_view"
    
    /// IAX page action
    case inAppPageAction = "in_app_page_action"
}

/// Logical operator for combining multiple automation triggers.
public enum CompoundAutomationTriggerType: String, Sendable, Codable, Equatable {
    /// Any of the triggers must fire.
    case or
    /// All triggers must fire.
    case and
    /// Triggers must fire in sequence.
    case chain
}

/// Defines what causes an automation to run: a single event trigger or a compound of triggers.
public enum AutomationTrigger: Sendable, Codable, Equatable {
    /// Trigger based on a single event (e.g. foreground, custom event).
    case event(EventAutomationTrigger)
    /// Trigger that combines multiple triggers with a logical operator (and/or/chain).
    case compound(CompoundAutomationTrigger)
    /// Trigger counted by ``InAppAutomation/incrementManualTrigger(name:value:)``.
    case manual(ManualAutomationTrigger)


    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .event(let trigger):
            try trigger.encode(to: encoder)
        case .compound(let trigger):
            try trigger.encode(to: encoder)
        case .manual(let trigger):
            try trigger.encode(to: encoder)
        }
    }

    enum CodingKeys: CodingKey {
        case type
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        if type == ManualAutomationTrigger.type {
            self = try .manual(ManualAutomationTrigger(from: decoder))
        } else if CompoundAutomationTriggerType(rawValue: type) != nil {
            self = try .compound(CompoundAutomationTrigger(from: decoder))
        } else {
            self = try .event(EventAutomationTrigger(from: decoder))
        }
    }

    var id: String {
        switch self {
        case .compound(let trigger): return trigger.id
        case .event(let trigger): return trigger.id
        case .manual(let trigger): return trigger.id
        }
    }

    var goal: Double {
        switch self {
        case .compound(let trigger): return trigger.goal
        case .event(let trigger): return trigger.goal
        case .manual(let trigger): return trigger.goal
        }
    }

    var type: String {
        switch self {
        case .compound(let trigger): return trigger.type.rawValue
        case .event(let trigger): return trigger.type.rawValue
        case .manual: return ManualAutomationTrigger.type
        }
    }
}

extension AutomationTrigger {
    var shouldBackFillIdentifier: Bool {
        switch self {
        case .compound(_): return false
        case .event(let trigger): return trigger.allowBackfillID
        case .manual(let trigger): return trigger.allowBackfillID
        }
    }

    func backfilledIdentifier(executionType: TriggerExecutionType) -> AutomationTrigger {
        switch self {
        /// compound triggers should have IDs
        case .compound: return self
        case .event(var eventTrigger):
            eventTrigger.backfillIdentifier(executionType: executionType)
            return .event(eventTrigger)
        case .manual(var manualTrigger):
            manualTrigger.backfillIdentifier(executionType: executionType)
            return .manual(manualTrigger)
        }
    }
}


/// Model for defining when an automation is triggered.
public struct EventAutomationTrigger: Sendable, Codable, Equatable {
    /// The trigger type
    public var type: EventAutomationTriggerType

    /// The trigger goal
    public var goal: Double

    /// Predicate to run on the event's data
    public var predicate: JSONPredicate?

    var id: String

    /// Tracks if we should allow backfilling the ID. Will be true if the id was generated,, otherwise false.
    /// This field is only relevant when parsing JSON without an ID. Once it encodes/decodes
    /// an ID will be set and this will always be false.
    fileprivate var allowBackfillID: Bool


    /// Event automation trigger initializer
    /// - Parameters:
    ///   - type: Trigger type
    ///   - goal: Trigger goal
    ///   - predicate: Predicate to run on the event data
    public init(
        type: EventAutomationTriggerType,
        goal: Double,
        predicate: JSONPredicate? = nil
    ) {
        self.type = type
        self.goal = goal
        self.predicate = predicate
        self.id = UUID().uuidString

        // Programatically generated triggers should not allow backfilling the ID
        // even though we generated an ID. These triggers are not created from
        // remote-data so we just need to ensure they are unique.
        self.allowBackfillID = false
    }

    /// Used for tests
    init(
        id: String,
        type: EventAutomationTriggerType,
        goal: Double,
        predicate: JSONPredicate? = nil,
        children: [AutomationTrigger] = []
    ) {
        self.type = type
        self.goal = goal
        self.predicate = predicate
        self.id = id

        // Programatically generated triggers should not allow backfilling the ID
        // even though we generated an ID. These triggers are not created from
        // remote-data so we just need to ensure they are unique.
        self.allowBackfillID = false
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.type = try container.decode(EventAutomationTriggerType.self, forKey: .type)
        self.goal = try container.decode(Double.self, forKey: .goal)
        self.predicate = try container.decodeIfPresent(JSONPredicate.self, forKey: .predicate)
        let id = try container.decodeIfPresent(String.self, forKey: .id)
        if let id = id {
            self.id = id
            self.allowBackfillID = false
        } else {
            self.id = UUID().uuidString
            self.allowBackfillID = true
        }
    }

    enum CodingKeys: String, CodingKey {
        case type
        case goal
        case predicate
        case id
    }

    public func encode(to encoder: any Encoder) throws {
           var container = encoder.container(keyedBy: CodingKeys.self)
           try container.encode(self.type, forKey: .type)
           try container.encode(self.goal, forKey: .goal)
           try container.encodeIfPresent(self.predicate, forKey: .predicate)
           try container.encode(self.id, forKey: .id)
       }

    mutating func backfillIdentifier(executionType: TriggerExecutionType) {
        guard self.allowBackfillID else {
            return
        }

        // Sha256(trigger_type:goal:execution_type:<stable json string of the predicate>?)

        var components: [String] = []
        components.append(contentsOf: [self.type.rawValue, String(self.goal), executionType.rawValue])

        let encoder = AirshipJSON.defaultEncoder
        encoder.outputFormatting = .sortedKeys
        if let predicate = predicate, let json = try? AirshipJSON.wrap(predicate).toString(encoder: encoder)
        {
            components.append(json)
        }

        self.id = AutomationTriggerHash.sha256Hash(
            input: components.joined(separator: ":")
        )
        self.allowBackfillID = false
    }
}

/// Trigger counted by ``InAppAutomation/incrementManualTrigger(name:value:)`` calls with a matching name.
public struct ManualAutomationTrigger: Sendable, Codable, Equatable {
    static let type: String = "manual"

    /// The name that increments must match.
    public var name: String

    /// The trigger goal
    public var goal: Double

    var id: String

    /// True only when the ID was generated while decoding JSON that had none.
    fileprivate var allowBackfillID: Bool

    /// Manual automation trigger initializer
    /// - Parameters:
    ///   - name: The name that increments must match.
    ///   - goal: Trigger goal
    public init(name: String, goal: Double) {
        self.init(id: UUID().uuidString, name: name, goal: goal)
    }

    /// Used for tests
    init(id: String, name: String, goal: Double) {
        self.id = id
        self.name = name
        self.goal = goal
        self.allowBackfillID = false
    }

    enum CodingKeys: String, CodingKey {
        case type
        case name
        case goal
        case id
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.goal = try container.decode(Double.self, forKey: .goal)
        if let id = try container.decodeIfPresent(String.self, forKey: .id) {
            self.id = id
            self.allowBackfillID = false
        } else {
            self.id = UUID().uuidString
            self.allowBackfillID = true
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.type, forKey: .type)
        try container.encode(self.name, forKey: .name)
        try container.encode(self.goal, forKey: .goal)
        try container.encode(self.id, forKey: .id)
    }

    mutating func backfillIdentifier(executionType: TriggerExecutionType) {
        guard self.allowBackfillID else {
            return
        }

        // Sha256(manual:goal:execution_type:name)
        let components = [Self.type, String(self.goal), executionType.rawValue, self.name]
        self.id = AutomationTriggerHash.sha256Hash(input: components.joined(separator: ":"))
        self.allowBackfillID = false
    }
}

/// Stable SHA256 hashing used to backfill automation trigger identifiers.
private enum AutomationTriggerHash {
    static func sha256Hash(input: String) -> String {
        let digestLength = Int(CC_SHA256_DIGEST_LENGTH)
        let digest = sha256Digest(input: input)
        var buffer = [UInt8](repeating: 0, count: digestLength)
        digest.getBytes(&buffer, length: digestLength)

        return buffer.map { String(format: "%02x", $0) }.joined(separator: "")
    }

    private static func sha256Digest(input: String) -> NSData {
        guard let dataIn = input.data(using: .utf8) as NSData? else {
            return NSData()
        }
        let digestLength = Int(CC_SHA256_DIGEST_LENGTH)
        var digest = [UInt8](repeating: 0, count: digestLength)
        CC_SHA256(dataIn.bytes, CC_LONG(dataIn.count), &digest)

        return NSData(bytes: digest, length: digestLength)
    }
}

/// - Note: For internal use only. :nodoc:
public struct CompoundAutomationTrigger: Sendable, Codable, Equatable {
    /// The ID
    var id: String

    /// The type
    var type: CompoundAutomationTriggerType

    /// The trigger goal
    var goal: Double

    var children: [Child]

    public struct Child: Sendable, Codable, Equatable {
        var trigger: AutomationTrigger
        var isSticky: Bool?
        var resetOnIncrement: Bool?

        enum CodingKeys: String, CodingKey {
            case trigger
            case isSticky = "is_sticky"
            case resetOnIncrement = "reset_on_increment"
        }
    }
}

/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public extension AutomationTrigger {
    static func activeSession(count: UInt) -> AutomationTrigger {
        return .event(EventAutomationTrigger(type: .activeSession, goal: Double(count)))
    }
    
    static func foreground(count: UInt) -> AutomationTrigger {
        return .event(EventAutomationTrigger(type: .foreground, goal: Double(count)))
    }
}
