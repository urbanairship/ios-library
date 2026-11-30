/* Copyright Airship and Contributors */

import Foundation
import Testing

@testable @_spi(AirshipInternal) import AirshipSceneRenderer

struct SubscriptionsOutcomeTest {

    private let channelSubscriptions: Set<String> = ["alerts"]
    private let contactSubscriptions: [String: Set<String>] = [
        "news": ["app", "sms"],
        "offers": ["email"]
    ]

    // MARK: - Helpers

    private func json(
        command: String,
        type: String? = nil,
        id: String? = nil,
        scopes: [String]? = nil,
        types: [String]? = nil
    ) -> String {
        var fields = [
            "\"type\": \"subscriptions\"",
            "\"identifier\": \"test-outcome\"",
            "\"command\": \"\(command)\""
        ]
        if let type { fields.append("\"subscription_type\": \"\(type)\"") }
        if let id { fields.append("\"subscription_id\": \"\(id)\"") }
        if let scopes {
            let list = scopes.map { "\"\($0)\"" }.joined(separator: ", ")
            fields.append("\"scopes\": [\(list)]")
        }
        if let types {
            let list = types.map { "\"\($0)\"" }.joined(separator: ", ")
            fields.append("\"types_to_refresh\": [\(list)]")
        }
        return "{ \(fields.joined(separator: ", ")) }"
    }

    private func decode(_ json: String) throws -> ThomasOutcome.SubscriptionsOutcome {
        try JSONDecoder().decode(ThomasOutcome.SubscriptionsOutcome.self, from: Data(json.utf8))
    }

    private func edit(
        command: String,
        type: String? = nil,
        id: String? = nil,
        scopes: [String]? = nil,
        types: [String]? = nil
    ) throws -> SubscriptionsEdit? {
        try decode(json(command: command, type: type, id: id, scopes: scopes, types: types)).toEdit(
            channelSubscriptions: channelSubscriptions,
            contactSubscriptions: contactSubscriptions
        )
    }

    // MARK: - Decoding

    @Test
    func decodesEachCommand() throws {
        let subscribe = try decode(json(command: "subscribe", type: "channel", id: "alerts"))
        #expect(subscribe.command == .subscribe(info: .channel(subscriptionID: "alerts")))

        let unsubscribe = try decode(json(command: "unsubscribe", type: "contact", id: "news", scopes: ["app"]))
        #expect(unsubscribe.command == .unsubscribe(info: .contact(subscriptionID: "news", scopes: ["app"])))

        let toggle = try decode(json(command: "toggle", type: "channel", id: "alerts"))
        #expect(toggle.command == .toggle(info: .channel(subscriptionID: "alerts")))

        let refresh = try decode(json(command: "refresh"))
        #expect(refresh.command == .refresh(types: nil))
        #expect(refresh.identifier == "test-outcome")
    }

    @Test
    func decodesRefreshWithTypes() throws {
        let one = try decode(json(command: "refresh", types: ["contact"]))
        #expect(one.command == .refresh(types: [.contact]))

        let both = try decode(json(command: "refresh", types: ["channel", "contact"]))
        #expect(both.command == .refresh(types: [.channel, .contact]))

        let none = try decode(json(command: "refresh", types: []))
        #expect(none.command == .refresh(types: []))
    }

    @Test
    func refreshWithAnUnknownTypeFailsToDecode() {
        #expect(throws: (any Error).self) { try decode(json(command: "refresh", types: ["push"])) }
        #expect(throws: (any Error).self) { try decode(json(command: "refresh", types: ["channel", "sms"])) }
    }

    @Test
    func refetchIsNoLongerACommand() {
        #expect(throws: (any Error).self) { try decode(json(command: "refetch")) }
    }

    @Test
    func refreshRoundTripsThroughEncoding() throws {
        for command: ThomasOutcome.SubscriptionsOutcome.Command in [.refresh(types: nil), .refresh(types: [.contact])] {
            let original = ThomasOutcome.SubscriptionsOutcome(identifier: "test-outcome", command: command)
            let data = try JSONEncoder().encode(original)
            let decoded = try JSONDecoder().decode(ThomasOutcome.SubscriptionsOutcome.self, from: data)
            #expect(decoded == original)

            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["command"] as? String == "refresh")
            if case .refresh(let types) = command, types != nil {
                #expect(object["types_to_refresh"] as? [String] == ["contact"])
            } else {
                #expect(object["types_to_refresh"] == nil)
            }
        }
    }

    @Test
    func decodesThroughThomasOutcome() throws {
        // The outcome's own `type` and the `command` must not share a key.
        let data = Data(json(command: "toggle", type: "channel", id: "alerts").utf8)
        let outcome = try JSONDecoder().decode(ThomasOutcome.self, from: data)

        guard case .subscriptions(let subscriptions) = outcome else {
            Issue.record("Expected a subscriptions outcome, got \(outcome)")
            return
        }
        #expect(subscriptions.command == .toggle(info: .channel(subscriptionID: "alerts")))
    }

    @Test
    func roundTripsThroughEncoding() throws {
        let original = ThomasOutcome.SubscriptionsOutcome(
            identifier: "test-outcome",
            command: .subscribe(info: .contact(subscriptionID: "news", scopes: ["app", "sms"]))
        )

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ThomasOutcome.SubscriptionsOutcome.self, from: data)
        #expect(decoded == original)

        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["type"] as? String == "subscriptions")
        #expect(object["command"] as? String == "subscribe")
        #expect(object["subscription_type"] as? String == "contact")
    }

    @Test
    func structuralErrorsFailToDecode() {
        // Unknown command.
        #expect(throws: (any Error).self) { try decode(json(command: "reload")) }
        // Unknown or missing subscription type.
        #expect(throws: (any Error).self) { try decode(json(command: "subscribe", type: "push", id: "a")) }
        #expect(throws: (any Error).self) { try decode(json(command: "subscribe", id: "a")) }
        // Missing list id.
        #expect(throws: (any Error).self) { try decode(json(command: "subscribe", type: "channel")) }
        // Contact list without scopes.
        #expect(throws: (any Error).self) { try decode(json(command: "subscribe", type: "contact", id: "news")) }
    }

    // MARK: - subscribe / unsubscribe

    @Test
    func subscribeAndUnsubscribeChannelList() throws {
        #expect(try edit(command: "subscribe", type: "channel", id: "promos")
                == .channel(listID: "promos", subscribe: true))
        #expect(try edit(command: "unsubscribe", type: "channel", id: "alerts")
                == .channel(listID: "alerts", subscribe: false))
    }

    @Test
    func channelListIgnoresScopes() throws {
        #expect(try edit(command: "subscribe", type: "channel", id: "promos", scopes: ["app"])
                == .channel(listID: "promos", subscribe: true))
    }

    @Test
    func contactListUsesExactlyTheOutcomeScopes() throws {
        #expect(try edit(command: "subscribe", type: "contact", id: "news", scopes: ["web", "app"])
                == .contact(listID: "news", scopes: ["web", "app"], subscribe: true))
        #expect(try edit(command: "unsubscribe", type: "contact", id: "news", scopes: ["sms"])
                == .contact(listID: "news", scopes: ["sms"], subscribe: false))
    }

    @Test
    func duplicateScopesCollapse() throws {
        #expect(try edit(command: "subscribe", type: "contact", id: "news", scopes: ["app", "app"])
                == .contact(listID: "news", scopes: ["app"], subscribe: true))
    }

    @Test
    func listThatIsNotInTheSnapshotStillResolves() throws {
        #expect(try edit(command: "subscribe", type: "channel", id: "never-heard-of-it")
                == .channel(listID: "never-heard-of-it", subscribe: true))
    }

    // MARK: - toggle

    @Test
    func toggleChannelList() throws {
        #expect(try edit(command: "toggle", type: "channel", id: "alerts")
                == .channel(listID: "alerts", subscribe: false))
        #expect(try edit(command: "toggle", type: "channel", id: "promos")
                == .channel(listID: "promos", subscribe: true))
    }

    @Test
    func toggleContactListSubscribedToAllScopesUnsubscribes() throws {
        #expect(try edit(command: "toggle", type: "contact", id: "news", scopes: ["app", "sms"])
                == .contact(listID: "news", scopes: ["app", "sms"], subscribe: false))
    }

    @Test
    func toggleContactListSubscribedToMoreThanTheOutcomeScopesUnsubscribes() throws {
        #expect(try edit(command: "toggle", type: "contact", id: "news", scopes: ["app"])
                == .contact(listID: "news", scopes: ["app"], subscribe: false))
    }

    @Test
    func toggleContactListMissingAScopeSubscribes() throws {
        #expect(try edit(command: "toggle", type: "contact", id: "news", scopes: ["app", "web"])
                == .contact(listID: "news", scopes: ["app", "web"], subscribe: true))
    }

    @Test
    func toggleContactListWithNoSubscriptionSubscribes() throws {
        #expect(try edit(command: "toggle", type: "contact", id: "unknown-list", scopes: ["app"])
                == .contact(listID: "unknown-list", scopes: ["app"], subscribe: true))
    }

    // MARK: - values that decode but are malformed

    @Test
    func emptyListIDIsMalformed() throws {
        #expect(try edit(command: "subscribe", type: "channel", id: "") == nil)
        #expect(try edit(command: "toggle", type: "contact", id: "", scopes: ["app"]) == nil)
    }

    @Test
    func contactListWithEmptyScopesIsMalformed() throws {
        #expect(try edit(command: "subscribe", type: "contact", id: "news", scopes: []) == nil)
        #expect(try edit(command: "toggle", type: "contact", id: "news", scopes: []) == nil)
    }

    @Test
    func scopesAreNotValidatedAgainstAKnownSet() throws {
        #expect(try edit(command: "subscribe", type: "contact", id: "news", scopes: ["app", "fax"])
                == .contact(listID: "news", scopes: ["app", "fax"], subscribe: true))
    }

    @Test
    func refreshHasNoEdit() throws {
        #expect(try edit(command: "refresh") == nil)
        #expect(try edit(command: "refresh", types: ["channel"]) == nil)
    }
}
