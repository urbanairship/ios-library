/* Copyright Airship and Contributors */

import Foundation
import Testing

@testable @_spi(AirshipInternal) import AirshipSceneRenderer

struct SubscriptionsControllerInfoTest {

    private let json = #"{ "type": "subscriptions_controller", "identifier": "subscriptions-1", "view": { "type": "empty_view" } }"#

    @Test
    func decodesTheIdentifierAndTheChildView() throws {
        let info = try JSONDecoder().decode(ThomasViewInfo.self, from: Data(json.utf8))

        guard case .subscriptionsController(let controller) = info else {
            Issue.record("Expected a subscriptions controller, got \(info)")
            return
        }
        guard case .emptyView = controller.properties.view else {
            Issue.record("Expected an empty view child, got \(controller.properties.view)")
            return
        }
        #expect(controller.properties.identifier == "subscriptions-1")
        #expect(info.immediateChildren?.count == 1)
    }

    @Test
    func mirrorsTheIdentifierAsTheAccessibilityIdentifier() throws {
        let info = try JSONDecoder().decode(ThomasViewInfo.self, from: Data(json.utf8))
        #expect(info.accessibilityIdentifier == "subscriptions-1")
    }

    @Test
    func aMissingIdentifierFailsToDecode() {
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                ThomasViewInfo.self,
                from: Data(#"{ "type": "subscriptions_controller", "view": { "type": "empty_view" } }"#.utf8)
            )
        }
    }

    @Test
    func roundTripsThroughEncoding() throws {
        let info = try JSONDecoder().decode(ThomasViewInfo.self, from: Data(json.utf8))
        let data = try JSONEncoder().encode(info)

        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["type"] as? String == "subscriptions_controller")
        #expect(object["identifier"] as? String == "subscriptions-1")
        #expect((object["view"] as? [String: Any])?["type"] as? String == "empty_view")

        let decoded = try JSONDecoder().decode(ThomasViewInfo.self, from: data)
        guard case .subscriptionsController(let controller) = decoded else {
            Issue.record("Expected a subscriptions controller after a round trip, got \(decoded)")
            return
        }
        #expect(controller.properties.identifier == "subscriptions-1")
    }

    @Test
    func aMissingChildViewFailsToDecode() {
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(
                ThomasViewInfo.self,
                from: Data(#"{ "type": "subscriptions_controller", "identifier": "subscriptions-1" }"#.utf8)
            )
        }
    }

    @Test
    func aStrayPreferenceCenterIDIsIgnored() throws {
        let data = Data(#"{ "type": "subscriptions_controller", "identifier": "subscriptions-1", "preference_center_id": "x", "view": { "type": "empty_view" } }"#.utf8)
        let info = try JSONDecoder().decode(ThomasViewInfo.self, from: data)

        guard case .subscriptionsController = info else {
            Issue.record("Expected a subscriptions controller, got \(info)")
            return
        }
    }
}
