/* Copyright Airship and Contributors */

import Testing

@testable @_spi(AirshipInternal) import AirshipSceneRenderer

struct SubscriptionsSnapshotTest {

    private let channel: Set<String> = ["alerts"]
    private let contact: [String: Set<String>] = ["news": ["app", "sms"]]

    // MARK: - Channel lists

    @Test
    func channelSubscribeAddsTheList() {
        let result = SubscriptionsEdit.channel(listID: "promos", subscribe: true).applying(to: channel)
        #expect(result == ["alerts", "promos"])
    }

    @Test
    func channelUnsubscribeRemovesTheList() {
        let result = SubscriptionsEdit.channel(listID: "alerts", subscribe: false).applying(to: channel)
        #expect(result.isEmpty)
    }

    @Test
    func channelEditsAreIdempotent() {
        #expect(SubscriptionsEdit.channel(listID: "alerts", subscribe: true).applying(to: channel) == channel)
        #expect(SubscriptionsEdit.channel(listID: "other", subscribe: false).applying(to: channel) == channel)
    }

    @Test
    func aContactEditLeavesChannelListsAlone() {
        let edit = SubscriptionsEdit.contact(listID: "news", scopes: ["app"], subscribe: false)
        #expect(edit.applying(to: channel) == channel)
    }

    // MARK: - Contact lists

    @Test
    func contactSubscribeAddsScopesToTheList() {
        let result = SubscriptionsEdit.contact(listID: "news", scopes: ["web"], subscribe: true).applying(to: contact)
        #expect(result["news"] == ["app", "sms", "web"])
    }

    @Test
    func contactSubscribeCreatesTheList() {
        let result = SubscriptionsEdit.contact(listID: "offers", scopes: ["email"], subscribe: true).applying(to: contact)
        #expect(result["offers"] == ["email"])
    }

    @Test
    func contactUnsubscribeRemovesOnlyThoseScopes() {
        let result = SubscriptionsEdit.contact(listID: "news", scopes: ["sms"], subscribe: false).applying(to: contact)
        #expect(result["news"] == ["app"])
    }

    @Test
    func removingTheLastScopeDropsTheList() {
        let result = SubscriptionsEdit.contact(listID: "news", scopes: ["app", "sms"], subscribe: false).applying(to: contact)
        #expect(result["news"] == nil)
        #expect(result.isEmpty)
    }

    @Test
    func contactEditsAreIdempotent() {
        #expect(SubscriptionsEdit.contact(listID: "news", scopes: ["app"], subscribe: true).applying(to: contact) == contact)
        #expect(SubscriptionsEdit.contact(listID: "other", scopes: ["app"], subscribe: false).applying(to: contact) == contact)
    }

    @Test
    func aChannelEditLeavesContactListsAlone() {
        let edit = SubscriptionsEdit.channel(listID: "alerts", subscribe: false)
        #expect(edit.applying(to: contact) == contact)
    }

    @Test
    func theLastEditWins() {
        let channelResult = [
            SubscriptionsEdit.channel(listID: "promos", subscribe: true),
            .channel(listID: "promos", subscribe: false)
        ].reduce(channel) { $1.applying(to: $0) }

        let contactResult = [
            SubscriptionsEdit.contact(listID: "news", scopes: ["web"], subscribe: false),
            .contact(listID: "news", scopes: ["web"], subscribe: true)
        ].reduce(contact) { $1.applying(to: $0) }

        #expect(channelResult == ["alerts"])
        #expect(contactResult["news"] == ["app", "sms", "web"])
    }

    // MARK: - Snapshot

    @Test
    func aSnapshotStartsWithEveryTypeLoading() {
        let snapshot = SubscriptionsSnapshot()
        #expect(snapshot.channel == .loading)
        #expect(snapshot.contact == .loading)
        #expect(!snapshot.isLoaded(.channel))
        #expect(!snapshot.isLoaded(.contact))
    }

    @Test
    func aTypeIsLoadedOnlyWhenItsListsAre() {
        let snapshot = SubscriptionsSnapshot(channel: .loaded(["alerts"]), contact: .error(.failed))
        #expect(snapshot.isLoaded(.channel))
        #expect(!snapshot.isLoaded(.contact))
        #expect(snapshot.channel.lists == ["alerts"])
        #expect(snapshot.contact.lists == nil)
    }
}
