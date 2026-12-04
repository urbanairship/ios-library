/* Copyright Airship and Contributors */

import Combine
import Foundation
import SwiftUI
import Testing

@testable @_spi(AirshipInternal) import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

/// Covers the seam between a decoded layout and the `AirshipEmbeddedInfo` the AI selector
/// ranks: `content_description` is authored on the layout root, but selection only ever
/// sees the info, so a dropped field here silently disables the feature.
@Suite("AirshipEmbeddedViewManager pending info")
@MainActor
struct AirshipEmbeddedViewManagerTest {

    @Test("content_description on the layout reaches the pending embedded info")
    func contentDescriptionReachesEmbeddedInfo() throws {
        let info = try addPending(layout: layoutJSON(contentDescription: """
        "content_description": {
          "description": "Spring sale on cat trees",
          "additional_context": [
            { "content": "Sale ends Friday", "priority": -1 },
            { "content": "Cat category" }
          ]
        },
        """))

        #expect(info.contentDescription == "Spring sale on cat trees")
        #expect(
            info.additionalContext == [
                ThomasAIContextItem(content: "Sale ends Friday", priority: -1),
                ThomasAIContextItem(content: "Cat category", priority: 0),
            ]
        )
    }

    @Test("A layout without content_description yields an empty description and context")
    func missingContentDescriptionIsEmpty() throws {
        let info = try addPending(layout: layoutJSON())

        #expect(info.contentDescription == nil)
        #expect(info.additionalContext.isEmpty)
    }

    @Test("A content_description with only a description carries no context items")
    func descriptionWithoutContext() throws {
        let info = try addPending(layout: layoutJSON(contentDescription: """
        "content_description": { "description": "Dog food deals" },
        """))

        #expect(info.contentDescription == "Dog food deals")
        #expect(info.additionalContext.isEmpty)
    }

    // MARK: - Helpers

    private func addPending(layout json: String) throws -> AirshipEmbeddedInfo {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(json.utf8))
        guard case .embedded(let presentation) = layout.presentation else {
            struct NotEmbedded: Error {}
            throw NotEmbedded()
        }

        let manager = AirshipEmbeddedViewManager()
        _ = manager.addPending(
            presentation: presentation,
            layout: layout,
            delegate: TestThomasDelegate(),
            extras: nil,
            priority: 3,
            extensions: TestThomasExtensions()
        )

        var pending: [PendingEmbedded] = []
        let cancellable = manager.publisher.sink { pending = $0 }
        defer { cancellable.cancel() }

        guard let info = pending.first?.embeddedInfo else {
            struct NoPending: Error {}
            throw NoPending()
        }
        // Sanity-check the fields that already flowed, so a helper mistake can't read as
        // a content_description failure.
        #expect(info.embeddedID == "slot")
        #expect(info.priority == 3)
        return info
    }

    private func layoutJSON(contentDescription: String = "") -> String {
        """
        {
          "version": 1,
          "presentation": {
            "type": "embedded",
            "embedded_id": "slot",
            "default_placement": { "size": { "width": "100%", "height": "auto" } }
          },
          \(contentDescription)
          "view": { "type": "empty_view" }
        }
        """
    }
}

/// What a scene's `transition` and the host's motion settings make of the slot's animation.
@Suite("Embedded scene transitions")
@MainActor
struct EmbeddedTransitionTest {

    private static let slideUp = """
    "transition": {
      "in": { "type": "slide", "edge": { "horizontal": "center", "vertical": "bottom" }, "duration_milliseconds": 400 },
      "out": { "type": "slide", "edge": { "horizontal": "center", "vertical": "top" }, "duration_milliseconds": 250 }
    },
    """

    @Test("Content already pending is displayed on the view model's first read")
    func pendingContentIsSeeded() throws {
        let manager = AirshipEmbeddedViewManager()
        try add(to: manager)

        let model = EmbeddedViewModel(embeddedID: "slot", selection: .priority, manager: manager)

        #expect(model.displayPending.count == 1)
        #expect(model.clipsContent)
    }

    @Test("An AI selection still blocks on the placeholder until it ranks")
    func aiSelectionIsNotSeeded() throws {
        let manager = AirshipEmbeddedViewManager()
        try add(to: manager)

        let model = EmbeddedViewModel(
            embeddedID: "slot",
            selection: .ai(prompt: "Anything"),
            manager: manager
        )

        #expect(model.displayPending.isEmpty)
    }

    @Test("The slot waits out the exit whenever the content plays one")
    func exitDuration() throws {
        let departing = [try pending()]

        #expect(EmbeddedMotionContext().exitDuration(of: departing) == 0.25)
        #expect(EmbeddedMotionContext(motion: .contentOnly).exitDuration(of: departing) == 0.25)
        #expect(EmbeddedMotionContext(motion: .none).exitDuration(of: departing) == 0)
        #expect(EmbeddedMotionContext(reduceMotion: true).exitDuration(of: departing) == 0.25)
        #expect(EmbeddedMotionContext().exitDuration(of: [try pending(transition: "")]) == 0)
    }

    @Test("A missing duration falls back to the default")
    func missingDurationUsesDefault() throws {
        let item = try pending(transition: """
        "transition": { "in": { "type": "fade" }, "out": { "type": "fade" } },
        """)

        #expect(EmbeddedMotionContext().exitDuration(of: [item]) == EmbeddedMotionContext.defaultDuration)
    }

    @Test("The slot animates its size only for automatic motion")
    func slotAnimation() throws {
        let arriving = [try pending()]

        #expect(EmbeddedMotionContext().slotAnimation(arriving: arriving, departing: []) != nil)
        #expect(EmbeddedMotionContext(motion: .contentOnly).slotAnimation(arriving: arriving, departing: []) == nil)
        #expect(EmbeddedMotionContext(motion: .none).slotAnimation(arriving: arriving, departing: []) == nil)
        #expect(EmbeddedMotionContext(reduceMotion: true).slotAnimation(arriving: arriving, departing: []) == nil)
    }

    @Test("A slot that snaps holds its size until departing content has left")
    func snapWaitsForExit() throws {
        let departing = [try pending()]

        #expect(EmbeddedMotionContext(motion: .contentOnly).slotAnimation(arriving: [], departing: departing) == nil)
        #expect(
            EmbeddedMotionContext(motion: .contentOnly).slotAnimation(arriving: [], departing: departing, delay: 0.25)
                == .linear(duration: 1.0 / 60).delay(0.25)
        )
        #expect(
            EmbeddedMotionContext(reduceMotion: true).slotAnimation(arriving: [], departing: departing, delay: 0.25)
                == .linear(duration: 1.0 / 60).delay(0.25)
        )
        #expect(EmbeddedMotionContext(motion: .none).slotAnimation(arriving: [], departing: departing, delay: 0.25) == nil)
    }

    @Test("The content stops clipping once a change moves no scene transition")
    func clippingFollowsTheLastChange() async throws {
        let manager = AirshipEmbeddedViewManager()
        let first = try add(to: manager)
        let model = EmbeddedViewModel(embeddedID: "slot", selection: .priority, manager: manager)
        #expect(model.clipsContent)

        // Still clipping while the transition's content leaves.
        first.cancel()
        await mainQueueDelivery()
        #expect(model.displayPending.isEmpty)
        #expect(model.clipsContent)

        try add(to: manager, transition: "")
        await mainQueueDelivery()
        #expect(model.displayPending.count == 1)
        #expect(!model.clipsContent)
    }

    @Test("Without a scene transition the slot keeps today's default animation")
    func noTransitionKeepsDefault() throws {
        let arriving = [try pending(transition: "")]

        #expect(EmbeddedMotionContext().slotAnimation(arriving: arriving, departing: []) == .default)
        #expect(EmbeddedMotionContext(motion: .contentOnly).slotAnimation(arriving: arriving, departing: []) == nil)
        #expect(EmbeddedMotionContext(reduceMotion: true).slotAnimation(arriving: arriving, departing: []) == nil)
        #expect(EmbeddedMotionContext(motion: .none).slotAnimation(arriving: arriving, departing: []) == nil)
    }

    @Test("A style that doesn't play the transition doesn't hold the slot")
    func customStyleDoesNotHold() throws {
        #expect(EmbeddedMotionContext(holdsSlotForExit: false).exitDuration(of: [try pending()]) == 0)
    }

    @Test("A hidden instance doesn't keep the slot from waiting out the shown one's exit")
    func hiddenInstanceIgnored() async throws {
        let manager = AirshipEmbeddedViewManager()
        try add(to: manager, transition: "", priority: 1)
        let shown = try add(to: manager)
        let model = EmbeddedViewModel(
            embeddedID: "slot",
            selection: .priority,
            filterInstances: { $0.priority == 0 },
            manager: manager
        )

        shown.cancel()
        await mainQueueDelivery()
        #expect(model.displayPending.count == 1)
        #expect(model.placeholderWait == 0.25)

        try add(to: manager)
        await mainQueueDelivery()
        #expect(model.placeholderWait == 0)
    }

    @Test("A hidden instance's transition doesn't clip the shown content")
    func hiddenTransitionDoesNotClip() async throws {
        let manager = AirshipEmbeddedViewManager()
        try add(to: manager, priority: 1)
        try add(to: manager, transition: "")
        let model = EmbeddedViewModel(
            embeddedID: "slot",
            selection: .priority,
            filterInstances: { $0.priority == 0 },
            manager: manager
        )
        #expect(!model.clipsContent)

        try add(to: manager, transition: "")
        await mainQueueDelivery()
        #expect(model.displayPending.count == 3)
        #expect(!model.clipsContent)
    }

    @Test("Animations disabled by the host snap the slot")
    func animationsDisabled() throws {
        let item = try pending(extensions: AnimationsOffExtensions())

        #expect(EmbeddedMotionContext().slotAnimation(arriving: [item], departing: []) == nil)
        #expect(EmbeddedMotionContext().exitDuration(of: [item]) == 0)
    }

    // MARK: - Helpers

    private func pending(
        transition: String = slideUp,
        extensions: any ThomasExtensions = TestThomasExtensions()
    ) throws -> PendingEmbedded {
        let manager = AirshipEmbeddedViewManager()
        try add(to: manager, transition: transition, extensions: extensions)
        var pending: [PendingEmbedded] = []
        let cancellable = manager.publisher.sink { pending = $0 }
        defer { cancellable.cancel() }
        return try #require(pending.first)
    }

    /// Lets the view model's main-queue subscription deliver what the manager just published.
    private func mainQueueDelivery() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @discardableResult
    private func add(
        to manager: AirshipEmbeddedViewManager,
        transition: String = slideUp,
        extensions: any ThomasExtensions = TestThomasExtensions(),
        priority: Int = 0
    ) throws -> any AirshipMainActorCancellable {
        let json = """
        {
          "version": 1,
          "presentation": {
            "type": "embedded",
            "embedded_id": "slot",
            "default_placement": {
              \(transition)
              "size": { "width": "100%", "height": "auto" }
            }
          },
          "view": { "type": "empty_view" }
        }
        """
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(json.utf8))
        guard case .embedded(let presentation) = layout.presentation else {
            struct NotEmbedded: Error {}
            throw NotEmbedded()
        }
        return manager.addPending(
            presentation: presentation,
            layout: layout,
            delegate: TestThomasDelegate(),
            extras: nil,
            priority: priority,
            extensions: extensions
        )
    }
}

private struct AnimationsOffExtensions: ThomasExtensions {
    var base = TestThomasExtensions()
    var asyncViewResolver: any AsyncViewResolver { base.asyncViewResolver }
    var webViewChallengeResolver: any AirshipWebViewChallengeResolver { base.webViewChallengeResolver }
    var inputValidator: (any AirshipInputValidation.Validator)? { base.inputValidator }
    var aiInferenceExecutor: (any SceneAIExecutor)? { base.aiInferenceExecutor }
    var localizer: any ThomasLocalizer { base.localizer }
    var imageLoader: any ThomasImageLoader { base.imageLoader }
    var actionRunner: any ThomasActionRunner { base.actionRunner }
    var audienceEditor: any ThomasAudienceEditor { base.audienceEditor }
    var subscriptionsProvider: any SubscriptionsProvider { base.subscriptionsProvider }
    var animationsEnabled: Bool { false }
    var randomSeed: String? { nil }
#if !os(tvOS) && !os(watchOS)
    var webViewFactory: any ThomasWebViewFactory { base.webViewFactory }
#endif
}
