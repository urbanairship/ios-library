/* Copyright Airship and Contributors */

import Combine
import SwiftUI
@_spi(AirshipInternal) import AirshipBasement

extension AirshipEmbeddedSelection {
    /// Orders `views` by preference, most preferred first.
    ///
    /// A pure function of `(views, self)` for every case but `.ai` — which resolves through
    /// its fallback here, since the model owns the asynchronous part. That purity is what
    /// lets ``AirshipEmbeddedView`` resolve selection during `body` from the value it was
    /// handed this render, so a changed selection takes effect with nothing to invalidate.
    @MainActor
    func orderedInstanceIDs(
        from views: [PendingEmbedded],
        embeddedID: String,
        tracker: EmbeddedLastDisplayedTracker
    ) -> [String] {
        switch self {
        case .instance(let instanceIDs):
            // An allow-list, not a full ordering: anything not named here is excluded
            // entirely rather than sorted last.
            let pendingIDs = Set(views.map(\.embeddedInfo.instanceID))
            let ordered = instanceIDs.filter { pendingIDs.contains($0) }
            AirshipLogger.trace("Targeted instance order for \(embeddedID): \(ordered)")
            return ordered

        case .comparator(let comparator):
            let ordered = views
                .sorted { comparator($0.embeddedInfo, $1.embeddedInfo) == .orderedAscending }
                .map(\.embeddedInfo.instanceID)
            AirshipLogger.trace("Comparator sorted order for \(embeddedID): \(ordered)")
            return ordered

        case .priority:
            var ordered = views
                .sorted { $0.embeddedInfo.priority < $1.embeddedInfo.priority }
                .map(\.embeddedInfo.instanceID)
            if let lastID = tracker.lastDisplayedID(for: embeddedID),
               let index = ordered.firstIndex(of: lastID) {
                ordered.remove(at: index)
                ordered.insert(lastID, at: 0)
            }
            AirshipLogger.trace("Priority sorted order for \(embeddedID): \(ordered)")
            return ordered

        case .ai(_, let fallback):
            return fallback.asSelection.orderedInstanceIDs(
                from: views,
                embeddedID: embeddedID,
                tracker: tracker
            )
        }
    }
}

@MainActor
final class EmbeddedViewModel: ObservableObject {

    /// The pending set the style renders. Empty only while an `.ai` selection is resolving
    /// with nothing already on screen — so the placeholder blocks until the first ranking lands.
    @Published
    internal private(set) var displayPending: [PendingEmbedded] = []

    /// What the `.ai` selection has decided. Meaningless for any other selection, which the
    /// view resolves itself.
    ///
    /// Deliberately stops short of naming an order in the `.fallback` case: the fallback may
    /// be a closure, and a closure held here would be the one captured when the model was
    /// built. The view applies it instead, against the selection it has this render.
    enum AIOutcome: Equatable {
        /// Settled on this order, most preferred first — either the model's ranking or the
        /// order already on screen, per `allowDisplayInterruptions`.
        case resolved([String])

        /// Still resolving with nothing on screen; block on the placeholder.
        case blocked

        /// No usable AI answer. The view applies the selection's fallback.
        case fallback
    }

    @Published
    internal private(set) var aiOutcome: AIOutcome = .fallback

    /// The host's motion settings, which pick the slot animation when the pending set changes.
    /// Set by the view from its environment.
    var motionContext = EmbeddedMotionContext()

    /// How long the placeholder waits before coming back: the departing content's exit, when it
    /// leaves the slot empty. The slot holds its size until then too.
    @Published
    internal private(set) var placeholderWait: TimeInterval = 0

    /// Whether the content clips to the slot: when the last change moved content with a scene
    /// transition in or out, so a slide doesn't draw over the views around the slot.
    @Published
    internal private(set) var clipsContent = false

    private var pending: [PendingEmbedded] = []
    private let embeddedID: String
    private let selection: AirshipEmbeddedSelection

    /// Used only to keep ineligible instances out of the AI prompt. The view applies the
    /// filter it has each render for anything that affects what's displayed, so this copy
    /// being the one captured at init can narrow what was scored but never what is shown.
    private let filterInstances: AirshipEmbeddedFilter?
    private var cancellable: AnyCancellable?
    private var viewManager: any AirshipEmbeddedViewManagerProtocol

    /// Read by the view too, which resolves non-`.ai` selection itself and records what it
    /// ends up displaying — both sides have to agree on which tracker that is.
    let tracker: EmbeddedLastDisplayedTracker
    private var resolveTask: Task<Void, Never>?

    private enum SelectionState {
        case idle
        case resolving
        case ranked([String])
        case fallback

        var isResolving: Bool {
            if case .resolving = self { return true }
            return false
        }
    }
    private var selectionState: SelectionState = .idle
    private var askedIDs: Set<String> = []
    private var knownIDs: Set<String> = []

    /// The order last committed to the screen, most preferred first. Consulted when
    /// `allowDisplayInterruptions` is `false` so a re-rank can only append newly-eligible
    /// arrivals rather than reshuffle what's already there.
    private var committedOrder: [String] = []

    init(
        embeddedID: String,
        selection: AirshipEmbeddedSelection,
        filterInstances: AirshipEmbeddedFilter? = nil,
        manager: any AirshipEmbeddedViewManagerProtocol = AirshipEmbeddedViewManager.shared,
        tracker: EmbeddedLastDisplayedTracker = .shared
    ) {
        self.embeddedID = embeddedID
        self.selection = selection
        self.filterInstances = filterInstances
        self.viewManager = manager
        self.tracker = tracker

        let publisher = viewManager.publisher(embeddedViewID: embeddedID)

        // Content that's already pending renders on the first frame, without animating in. The
        // manager's subject replays its current value synchronously on subscribe; the sink below
        // only delivers it after a main-queue hop, which shows the placeholder for a frame and
        // then animates the content in every time the view is recreated.
        if case .ai = selection {
            // Blocks on the placeholder until its ranking lands, so isn't seeded.
        } else {
            var current: [PendingEmbedded] = []
            _ = publisher.first().sink { current = $0 }
            self.pending = current
            self.knownIDs = Set(current.map(\.embeddedInfo.instanceID))
            let shown = Self.displayOrder(
                of: current,
                outcome: .fallback,
                selection: selection,
                filterInstances: filterInstances,
                embeddedID: embeddedID,
                tracker: tracker
            ).first
            self._clipsContent = Published(initialValue: shown?.presentation.hasTransition ?? false)
            self._displayPending = Published(initialValue: current)
        }

        // `[weak self]` rather than passing `onNewViewReceived` directly: the cancellable is
        // stored on self, so a strong capture would be a cycle the model never escapes.
        cancellable = publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pending in
                self?.onNewViewReceived(pending)
            }
    }

    private func onNewViewReceived(_ pending: [PendingEmbedded]) {
        let incomingIDs = Set(pending.map(\.embeddedInfo.instanceID))
        let hasNewID = !incomingIDs.isSubset(of: knownIDs)
        let idsChanged = incomingIDs != knownIDs
        self.pending = pending
        self.knownIDs = incomingIDs

        // The fallback is deliberately not read here — see `AIOutcome`.
        guard case .ai(let config, _) = selection else {
            // Everything but `.ai` is a pure function of (pending, selection), so the view
            // resolves it in `body` against the selection it was handed this render. That's
            // what lets a swapped comparator take effect: there's no stored selection here
            // to go stale.
            withSlotAnimation(to: pending, outcome: aiOutcome) {
                displayPending = pending
            }
            return
        }

        // Only eligible instances are worth scoring: an excluded one can never be shown, so
        // sending it would waste the ask and let it skew the scores of the ones that can.
        let scorable = eligiblePending

        guard scorable.count >= 2 else {
            resolveTask?.cancel()
            selectionState = .fallback
            recomputeAISelection(config: config)
            return
        }

        if hasNewID {
            askAI(incomingIDs: incomingIDs, config: config)
            recomputeAISelection(config: config)
        } else if idsChanged {
            // Something was removed with nothing new arriving — no reason to re-score,
            // but displayPending and the order still need to drop the departed
            // candidate(s). Subsumes a displayed instance itself being dismissed.
            recomputeAISelection(config: config)
        }
    }

    /// Runs `body`, the change from what's displayed now to `newPending` and `newOutcome`, under
    /// the slot's animation. The slot's own state changes in the same transaction, so the render
    /// that moves the content also reads it.
    ///
    /// The animation follows the item the view shows, before and after, not the whole pending
    /// set: a filtered-out or lower-ranked instance coming or going doesn't move the slot.
    private func withSlotAnimation(
        to newPending: [PendingEmbedded],
        outcome newOutcome: AIOutcome,
        _ body: () -> Void
    ) {
        let shown = shownItem(in: displayPending, outcome: aiOutcome)
        let next = shownItem(in: newPending, outcome: newOutcome)
        let changed = shown?.embeddedInfo.instanceID != next?.embeddedInfo.instanceID
        let arriving = changed ? [next].compactMap { $0 } : []
        let departing = changed ? [shown].compactMap { $0 } : []
        let wait = next == nil ? motionContext.exitDuration(of: departing) : 0
        let animation = motionContext.slotAnimation(arriving: arriving, departing: departing, delay: wait)

        withAnimation(animation) {
            placeholderWait = wait
            clipsContent = ([next].compactMap { $0 } + departing).contains { $0.presentation.hasTransition }
            body()
        }
    }

    /// The item the view would show from `pending`, worked out with the selection and filter the
    /// model was built with.
    private func shownItem(in pending: [PendingEmbedded], outcome: AIOutcome) -> PendingEmbedded? {
        Self.displayOrder(
            of: pending,
            outcome: outcome,
            selection: selection,
            filterInstances: filterInstances,
            embeddedID: embeddedID,
            tracker: tracker
        ).first
    }

    /// Pending instances the filter allows. Everything the AI is asked about comes from
    /// here; what is ultimately displayed is re-filtered by the view.
    private var eligiblePending: [PendingEmbedded] {
        guard let filterInstances else { return pending }
        return pending.filter { filterInstances($0.embeddedInfo) }
    }

    // MARK: - AI selection

    private func askAI(
        incomingIDs: Set<String>,
        config: AirshipEmbeddedSelection.AIConfig
    ) {
        askedIDs = incomingIDs

        guard
            let selector = viewManager.embeddedAISelector,
            selector.isAvailable
        else {
            selectionState = .fallback
            return
        }

        selectionState = .resolving

        let request = EmbeddedAISelectionRequest(
            embeddedID: embeddedID,
            prompt: config.prompt,
            strategy: config.strategy,
            minScoreThreshold: config.minScoreThreshold,
            subjectHints: config.subjectHints,
            candidates: eligiblePending.map(\.embeddedInfo)
        )

        let asked = incomingIDs
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            let ranking = await selector.rank(request)
            guard
                !Task.isCancelled,
                let self,
                self.askedIDs == asked
            else {
                return
            }
            self.selectionState = ranking.map { .ranked($0) } ?? .fallback
            self.recomputeAISelection(config: config)
        }
    }

    private func recomputeAISelection(config: AirshipEmbeddedSelection.AIConfig) {

        let pendingIDs = Set(pending.map(\.embeddedInfo.instanceID))

        let order: [String]
        switch selectionState {
        case .ranked(let ranking):
            let ranked = ranking.filter { pendingIDs.contains($0) }
            let stillCommitted = committedOrder.filter { pendingIDs.contains($0) }
            if !config.allowDisplayInterruptions, !stillCommitted.isEmpty {
                // Keep what's already on screen in place; anything newly ranked that wasn't
                // committed yet is new, not a reshuffle, so it's fine to append.
                let arrivals = ranked.filter { !stillCommitted.contains($0) }
                order = stillCommitted + arrivals
            } else {
                order = ranked
            }
        case .resolving, .idle:
            // Keep showing the committed order during a re-ask; empty if nothing is up yet.
            order = committedOrder.filter { pendingIDs.contains($0) }
        case .fallback:
            order = []
        }

        let blocksOnPlaceholder = order.isEmpty && selectionState.isResolving
        let newPending = blocksOnPlaceholder ? [] : pending
        let newOutcome: AIOutcome
        if !order.isEmpty {
            newOutcome = .resolved(order)
        } else if blocksOnPlaceholder {
            newOutcome = .blocked
        } else {
            // Which order the fallback names is the view's call, not ours — it has the
            // fallback this render, we have the one we were built with.
            newOutcome = .fallback
        }

        withSlotAnimation(to: newPending, outcome: newOutcome) {
            committedOrder = order
            displayPending = newPending
            aiOutcome = newOutcome
        }
    }
}

extension EmbeddedViewModel {
    /// What the view displays from `pending`: the instances `filterInstances` allows, ordered by
    /// `selection`, most preferred first. The view resolves it each render with the selection and
    /// filter it has then; the model with the ones it was built with, to see which item a change
    /// moves in or out.
    ///
    /// `.ai` is only partly the model's: `outcome` says *whether* it has an order, since that
    /// arrives asynchronously, but naming the fallback order when it doesn't happens here. A
    /// fallback comparator would otherwise be the one captured at init.
    static func displayOrder(
        of pending: [PendingEmbedded],
        outcome: AIOutcome,
        selection: AirshipEmbeddedSelection,
        filterInstances: AirshipEmbeddedFilter?,
        embeddedID: String,
        tracker: EmbeddedLastDisplayedTracker
    ) -> [PendingEmbedded] {
        let eligible = filterInstances.map { filter in pending.filter { filter($0.embeddedInfo) } } ?? pending

        func reorder(_ order: [String]) -> [PendingEmbedded] {
            order.compactMap { id in eligible.first { $0.embeddedInfo.instanceID == id } }
        }

        guard case .ai(_, let fallback) = selection else {
            return reorder(
                selection.orderedInstanceIDs(from: eligible, embeddedID: embeddedID, tracker: tracker)
            )
        }

        switch outcome {
        case .resolved(let order):
            // The model may have ranked under an older filter, or the filter may have
            // changed since. The current one decides what's eligible: anything ranked
            // that's no longer eligible is dropped, anything eligible it never ranked is
            // appended by priority.
            let eligibleIDs = Set(eligible.map(\.embeddedInfo.instanceID))
            let ranked = order.filter { eligibleIDs.contains($0) }
            let rankedIDs = Set(ranked)
            let unranked = eligible
                .filter { !rankedIDs.contains($0.embeddedInfo.instanceID) }
                .sorted { $0.embeddedInfo.priority < $1.embeddedInfo.priority }
                .map(\.embeddedInfo.instanceID)
            return reorder(ranked + unranked)
        case .blocked:
            return []
        case .fallback:
            return reorder(
                fallback.asSelection.orderedInstanceIDs(from: eligible, embeddedID: embeddedID, tracker: tracker)
            )
        }
    }
}

/// The host's motion settings, and what they make of a scene's transition.
struct EmbeddedMotionContext: Equatable {
    /// Used when an effect leaves out `duration_milliseconds`.
    static let defaultDuration: TimeInterval = 0.3

    var motion: AirshipEmbeddedMotion = .automatic
    var reduceMotion: Bool = false
    var darkMode: Bool = false

    /// Whether the style plays the content's transition, so the slot holds its size while the
    /// content leaves. Only the default style does; a custom one, like a carousel, changes at once.
    var holdsSlotForExit: Bool = true

    /// The animation the pending set changes under, which is what the slot's size and the host's
    /// reflow follow. The arriving content's `in` decides it, or the departing content's `out`.
    ///
    /// - Parameter delay: how long departing content takes to leave an emptied slot, which the
    ///   slot holds its size for.
    /// - Returns: `nil` to snap the slot. Content still plays its own transition, which carries
    ///   its own animation.
    @MainActor
    func slotAnimation(
        arriving: [PendingEmbedded],
        departing: [PendingEmbedded],
        delay: TimeInterval = 0
    ) -> Animation? {
        guard motion != .none else { return nil }

        let isEntering = !arriving.isEmpty
        guard
            let item = (isEntering ? arriving : departing).first,
            let transition = item.transition(darkMode: darkMode)
        else {
            // No scene transition: today's crossfade, but the slot still snaps for `.contentOnly`
            // and Reduce Motion. The crossfade carries its own animation, so it plays either way.
            return motion == .automatic && !reduceMotion ? .default : nil
        }

        guard motion == .automatic, !reduceMotion, item.animationsEnabled else {
            // Snaps, but only once the departing content is gone, or it would be clipped to the
            // placeholder's size on its way out. One frame rather than zero, which SwiftUI drops,
            // delay and all.
            return delay > 0 ? .linear(duration: 1.0 / 60).delay(delay) : nil
        }

        return .easeInOut(duration: (isEntering ? transition.enter : transition.exit).embeddedDuration)
            .delay(delay)
    }

    /// How long departing content takes to leave, when it plays an exit the slot can wait for.
    /// Reduce Motion keeps the timing, so it counts too.
    @MainActor
    func exitDuration(of departing: [PendingEmbedded]) -> TimeInterval {
        guard
            motion != .none,
            holdsSlotForExit,
            let item = departing.first,
            item.animationsEnabled,
            let transition = item.transition(darkMode: darkMode)
        else {
            return 0
        }
        return transition.exit.embeddedDuration
    }

    /// The transition the content plays in and out of its slot. It plays alongside the slot
    /// resizing, clipped to the slot.
    @MainActor
    func contentTransition(for item: PendingEmbedded) -> AnyTransition {
        guard motion != .none else { return .identity }
        guard let transition = item.transition(darkMode: darkMode) else {
            return .opacity.animation(.default)
        }
        guard item.animationsEnabled else { return .identity }

        // Reduce Motion keeps the timing but drops the movement.
        let enter: AnyTransition = reduceMotion ? .opacity : slotTransition(for: transition.enter)
        let exit: AnyTransition = reduceMotion ? .opacity : slotTransition(for: transition.exit)
        return .asymmetric(
            insertion: enter.animation(.easeInOut(duration: transition.enter.embeddedDuration)),
            removal: exit.animation(.easeInOut(duration: transition.exit.embeddedDuration))
        )
    }

    /// Slides and explodes move by the content's own size, read every frame: content can still be
    /// settling its size when it's inserted, and `.move(edge:)` measures once, at the start.
    private func slotTransition(for effect: ThomasPresentationInfo.Modal.Effect) -> AnyTransition {
        // SwiftUI already mirrors a geometry effect's horizontal offset in a right-to-left layout,
        // so the leading edge is negative in both directions.
        let start: CGFloat = -1
        let direction: CGVector
        switch effect {
        case .fade:
            return .opacity
        case .slide(let slide):
            // Like a modal, a slide names one edge. One that sets both axes fades.
            guard (slide.edge.horizontal == .center) != (slide.edge.vertical == .center) else {
                return .opacity
            }
            direction = CGVector(
                dx: slide.edge.horizontal == .start ? start : slide.edge.horizontal == .end ? -start : 0,
                dy: slide.edge.vertical == .top ? -1 : slide.edge.vertical == .bottom ? 1 : 0
            )
        case .explode(let explode):
            direction = CGVector(
                dx: explode.corner.horizontal == .start ? start : -start,
                dy: explode.corner.vertical == .top ? -1 : 1
            )
        }
        return .modifier(
            active: EmbeddedSlideEffect(direction: direction, progress: 1),
            identity: EmbeddedSlideEffect(direction: direction, progress: 0)
        )
    }

    /// The placeholder always fades. With `.contentOnly` or Reduce Motion the change itself isn't
    /// animated, so the fade carries its own animation.
    ///
    /// - Parameter wait: how long to hold the placeholder back while content animates out of the
    ///   slot, so the two don't overlap.
    func placeholderTransition(wait: TimeInterval = 0) -> AnyTransition {
        switch motion == .automatic && reduceMotion ? .contentOnly : motion {
        case .automatic where wait > 0:
            .asymmetric(
                insertion: .opacity.animation(.easeInOut(duration: wait).delay(wait)),
                removal: .opacity
            )
        case .automatic: .opacity
        case .contentOnly: .opacity.animation(.easeInOut(duration: Self.defaultDuration).delay(wait))
        case .none: .identity
        }
    }
}

extension PendingEmbedded {
    /// The placement's transition. See ``ThomasPresentationInfo/Embedded/transitionPlacement(darkMode:)``.
    func transition(darkMode: Bool) -> ThomasPresentationInfo.Modal.Transition? {
        presentation.transitionPlacement(darkMode: darkMode).transition
    }

    @MainActor
    var animationsEnabled: Bool {
        environment.extensions.animationsEnabled
    }
}

extension ThomasPresentationInfo.Embedded {
    /// The placement whose transition plays, picked before the scene's root exists. Window size,
    /// orientation and environment conditions aren't known yet, so a selector naming them could
    /// still be the one rendered and counts as a match: the first selector that could apply wins,
    /// rather than falling through to a later one the scene won't render.
    func transitionPlacement(darkMode: Bool) -> Placement {
        placementSelectors?.first { selector in
            (selector.platform == nil || selector.platform == .ios)
                && (selector.darkMode == nil || selector.darkMode == darkMode)
        }?.placement ?? defaultPlacement
    }

    /// Whether the placement picked by ``transitionPlacement(darkMode:)``, in either dark mode,
    /// sets a transition.
    var hasTransition: Bool {
        [false, true].contains { transitionPlacement(darkMode: $0).transition != nil }
    }
}

private extension ThomasPresentationInfo.Modal.Effect {
    var embeddedDuration: TimeInterval {
        durationMilliseconds.map { Double($0) / 1000 } ?? EmbeddedMotionContext.defaultDuration
    }
}

/// Offsets content towards `direction` by `progress` of its own size.
private struct EmbeddedSlideEffect: GeometryEffect {
    let direction: CGVector
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(
            CGAffineTransform(
                translationX: direction.dx * size.width * progress,
                y: direction.dy * size.height * progress
            )
        )
    }
}
