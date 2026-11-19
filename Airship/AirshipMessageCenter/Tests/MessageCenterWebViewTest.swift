/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
import Testing
import WebKit

@testable import AirshipMessageCenter

@MainActor
struct MessageCenterWebViewTest {

    private final class PhaseBox {
        var phase: MessageCenterMessageContentPhase = .loading
    }

    private let box = PhaseBox()
    private let webView = WKWebView()

    private func makeCoordinator() -> MessageCenterWebView.Coordinator {
        let box = self.box
        let view = MessageCenterWebView(
            phase: Binding(get: { box.phase }, set: { box.phase = $0 }),
            nativeBridgeExtension: nil,
            request: { URLRequest(url: URL(string: "https://airship.test/body")!) },
            dismiss: {}
        )
        return MessageCenterWebView.Coordinator(view)
    }

    // WKNavigation can't be created directly, so start a real load to get one.
    private func newNavigation() -> WKNavigation {
        webView.loadHTMLString("<p>body</p>", baseURL: nil)!
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    private let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)

    @Test
    func provisionalFailureOfCurrentLoadShowsError() async {
        let coordinator = makeCoordinator()
        let navigation = newNavigation()
        coordinator.currentNavigation = navigation

        coordinator.webView(webView, didFailProvisionalNavigation: navigation, withError: offline)
        await settle()

        #expect(box.phase == .error(.messageLoadFailed))
        #expect(coordinator.currentNavigation == nil)
    }

    @Test
    func provisionalFailureOfOtherNavigationIsIgnored() async {
        let coordinator = makeCoordinator()
        coordinator.currentNavigation = newNavigation()

        coordinator.webView(webView, didFailProvisionalNavigation: newNavigation(), withError: offline)
        coordinator.webView(webView, didFailProvisionalNavigation: nil, withError: offline)
        await settle()

        #expect(box.phase == .loading)
    }

    @Test
    func cancelledProvisionalNavigationIsIgnored() async {
        let coordinator = makeCoordinator()
        let navigation = newNavigation()
        coordinator.currentNavigation = navigation

        let cancelled = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        coordinator.webView(webView, didFailProvisionalNavigation: navigation, withError: cancelled)
        await settle()

        #expect(box.phase == .loading)
        #expect(coordinator.currentNavigation === navigation)
    }

    @Test
    func duplicateFailureIsHandledOnce() async {
        let coordinator = makeCoordinator()
        let navigation = newNavigation()
        coordinator.currentNavigation = navigation

        coordinator.webView(webView, didFailProvisionalNavigation: navigation, withError: offline)
        await settle()
        #expect(box.phase == .error(.messageLoadFailed))

        // Retry moves the phase back to loading; a late repeat of the old
        // failure must not undo it.
        box.phase = .loading
        coordinator.webView(webView, didFailProvisionalNavigation: navigation, withError: offline)
        await settle()

        #expect(box.phase == .loading)
    }
}
