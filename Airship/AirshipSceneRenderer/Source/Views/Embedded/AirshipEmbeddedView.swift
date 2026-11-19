/* Copyright Airship and Contributors */

public import SwiftUI
import Combine
@_spi(AirshipInternal) import AirshipBasement

/// A closure used to sort the available embedded contents for an embedded ID.
///
/// Return `.orderedAscending` to display `lhs` before `rhs`. When set, this replaces the default priority ordering.
public typealias AirshipEmbeddedComparator = @Sendable (_ lhs: AirshipEmbeddedInfo, _ rhs: AirshipEmbeddedInfo) -> ComparisonResult

/// A closure deciding whether a pending embedded instance is eligible to be displayed.
///
/// Return `false` to drop it. Eligibility, not ordering — which one of the survivors is
/// displayed is ``AirshipEmbeddedSelection``'s job.
public typealias AirshipEmbeddedFilter = @MainActor (_ info: AirshipEmbeddedInfo) -> Bool

/// Describes how an ``AirshipEmbeddedView`` chooses which pending embedded content
/// to display when more than one instance is available for an embedded ID.
public enum AirshipEmbeddedSelection: Sendable {

    /// Display by priority ordering, preferring the last displayed instance.
    ///
    /// This is the default behavior.
    case priority

    /// Sort the available contents with a comparator and display the first.
    ///
    /// Return `.orderedAscending` from the comparator to display `lhs` before `rhs`.
    ///
    /// Handing the view a comparator that sorts differently re-sorts what's on screen; the
    /// comparator is applied on each render rather than captured when the view first
    /// appeared.
    case comparator(AirshipEmbeddedComparator)

    /// Display the first of these ``AirshipEmbeddedInfo/instanceID``s that is pending,
    /// bypassing ordering.
    ///
    /// The list is an explicit order of preference, not a set: the earliest entry that is
    /// currently pending wins. The placeholder is shown while none of them are.
    ///
    /// Unlike ``comparator(_:)`` this carries no closure, so it survives a bridge to a
    /// wrapper SDK — an app that wants ordering it computes itself can observe the pending
    /// set, work out the order, and hand back the IDs.
    ///
    /// - Note: This is an allow-list. Newly pending content that isn't named here won't be
    /// displayed until the app includes it. Use `filterInstances` instead when the intent is
    /// to exclude specific instances rather than to enumerate the acceptable ones.
    case instance([String])

    /// Let the on-device model pick which pending instance to display.
    ///
    /// The placeholder is shown while the model decides (the selection blocks until it
    /// resolves). If the model is unavailable or has no opinion, `fallback` is used instead.
    case ai(config: AIConfig, fallback: Fallback)

    /// A non-AI selection strategy used as the fallback for ``AirshipEmbeddedSelection/ai(config:fallback:)``.
    public enum Fallback: Sendable {
        /// Display by priority ordering, preferring the last displayed instance.
        case priority

        /// Sort the available contents with a comparator and display the first.
        case comparator(AirshipEmbeddedComparator)

        /// Display the first of these ``AirshipEmbeddedInfo/instanceID``s that is pending.
        case instance([String])

        var asSelection: AirshipEmbeddedSelection {
            switch self {
            case .priority: return .priority
            case .comparator(let c): return .comparator(c)
            case .instance(let instanceIDs): return .instance(instanceIDs)
            }
        }
    }

    /// Configuration for ``AirshipEmbeddedSelection/ai(config:fallback:)``.
    public struct AIConfig: Sendable {

        /// Defines how AI evaluation scores are combined with candidate priorities.
        public enum Strategy: Sendable, Hashable, Equatable {
            /// AI score takes primary precedence; candidate priority breaks ties among candidates with equal scores.
            case scoreThenPriority

            /// Candidate priority takes primary precedence; AI score breaks ties among candidates with equal priority.
            case priorityThenScore
        }

        /// Instruction describing how to choose among the pending instances.
        ///
        /// The model scores each candidate 1–10 against this prompt, what each candidate's
        /// layout says about itself (`content_description`), and any user context an app
        /// context provider supplies; the highest-scoring instance is displayed. A context
        /// provider is optional — a prompt that ranks on the content alone
        /// (`"Prioritize time-sensitive offers over evergreen content."`) works without one,
        /// while a prompt about the person (`"Show content that matches the user's
        /// interests."`) only differentiates if a provider is registered for
        /// `AirshipAI.EmbeddedSelection.usage`.
        ///
        /// Selection is skipped, and `fallback` used, when no candidate carries anything to
        /// rank on — no `content_description` and no extras.
        public let prompt: String

        /// Strategy for ordering candidates using AI scores and priority.
        public let strategy: Strategy

        /// Minimum score the top-ranked candidate must achieve for the AI result to be accepted.
        ///
        /// The model scores each candidate from 1 (poor match) to 10 (direct match). If the
        /// winning candidate's score is below this threshold the AI result is discarded and the
        /// `fallback` selection is used instead. `nil` always accepts the AI result.
        public let minScoreThreshold: Int?

        /// Whether a change in the pending set may re-run the model and swap the displayed
        /// instance. When `false`, once an instance is chosen it keeps displaying (even as
        /// other instances come and go) until it's dismissed.
        public let allowDisplayInterruptions: Bool

        /// Extra key-value data carried on the subject handed to the app's context provider
        /// (as `subject.hints`). Not added to the prompt by the renderer.
        public let subjectHints: [String: String]

        public init(
            prompt: String,
            strategy: Strategy = .scoreThenPriority,
            minScoreThreshold: Int? = nil,
            allowDisplayInterruptions: Bool = false,
            subjectHints: [String: String] = [:]
        ) {
            self.prompt = prompt
            self.strategy = strategy
            self.minScoreThreshold = minScoreThreshold
            self.allowDisplayInterruptions = allowDisplayInterruptions
            self.subjectHints = subjectHints
        }
    }
}

extension AirshipEmbeddedSelection {
    /// Identifies the part of a selection the view model is built around, used to key the
    /// content view so a change it can't otherwise see rebuilds that model.
    ///
    /// Only an `.ai` config contributes anything: it drives an asynchronous state machine
    /// the model owns, so a reworded prompt or a new threshold has to re-ask rather than
    /// keep a ranking made under the old config.
    ///
    /// Everything else — including an `.ai` selection's *fallback* — is resolved during
    /// `body` from the value handed in that render, so it needs no identity here. That's
    /// what lets a swapped comparator closure take effect despite closures having nothing
    /// to compare.
    var changeKey: String {
        switch self {
        case .priority, .comparator, .instance:
            return "sync"
        case .ai(let config, _):
            return "ai:\(config.changeKey)"
        }
    }
}

extension AirshipEmbeddedSelection.AIConfig {
    /// Every field that changes what the model is asked, so a reworded prompt or a new
    /// threshold re-asks rather than keeping a ranking made under the old config.
    var changeKey: String {
        let hints = subjectHints
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ",")
        return [
            prompt,
            "\(strategy)",
            minScoreThreshold.map(String.init) ?? "-",
            "\(allowDisplayInterruptions)",
            hints,
        ].joined(separator: "|")
    }
}

extension AirshipEmbeddedSelection {
    /// Display one specific pending instance — ``AirshipEmbeddedSelection/instance(_:)-swift.enum.case``
    /// with a single entry.
    ///
    /// The placeholder is shown until that instance is pending.
    public static func instance(_ instanceID: String) -> Self {
        .instance([instanceID])
    }
}

extension AirshipEmbeddedSelection.Fallback {
    /// Fall back to one specific pending instance.
    public static func instance(_ instanceID: String) -> Self {
        .instance([instanceID])
    }
}

extension AirshipEmbeddedSelection {
    /// Convenience factory for ``AirshipEmbeddedSelection/ai(config:fallback:)`` that avoids constructing ``AIConfig`` directly.
    public static func ai(
        prompt: String,
        strategy: AIConfig.Strategy = .scoreThenPriority,
        minScoreThreshold: Int? = nil,
        allowDisplayInterruptions: Bool = false,
        subjectHints: [String: String] = [:],
        fallback: Fallback = .priority
    ) -> Self {
        .ai(
            config: AIConfig(
                prompt: prompt,
                strategy: strategy,
                minScoreThreshold: minScoreThreshold,
                allowDisplayInterruptions: allowDisplayInterruptions,
                subjectHints: subjectHints
            ),
            fallback: fallback
        )
    }
}

/// Airship embedded view - a scene that can be embedded in an app and managed remotely
public struct AirshipEmbeddedView<PlaceHolder: View>: View {

    private let placeholder: () -> PlaceHolder
    private let embeddedID: String
    private let embeddedSize: AirshipEmbeddedSize?
    private let selection: AirshipEmbeddedSelection
    private let filterInstances: AirshipEmbeddedFilter?

    /// Creates a new AirshipEmbeddedView.
    ///
    /// - Parameters:
    ///   - embeddedID: The embedded ID.
    ///   - embeddedSize: The embedded size info. This is needed in a scroll view to determine proper percent based sizing.
    ///   - selection: How to select which pending content to display when more than one is available. Defaults to `.priority`.
    ///   - placeholder: The place holder block.
    public init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize? = nil,
        selection: AirshipEmbeddedSelection = .priority,
        @ViewBuilder placeholder: @escaping () -> PlaceHolder
    ) {
        self.embeddedID = embeddedID
        self.embeddedSize = embeddedSize
        self.selection = selection
        self.filterInstances = nil
        self.placeholder = placeholder
    }

    /// Creates a new AirshipEmbeddedView.
    ///
    /// - Parameters:
    ///   - embeddedID: The embedded ID.
    ///   - embeddedSize: The embedded size info. This is needed in a scroll view to determine proper percent based sizing.
    ///   - selection: How to select which pending content to display when more than one is available. Defaults to `.priority`.
    public init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize? = nil,
        selection: AirshipEmbeddedSelection = .priority
    ) where PlaceHolder == EmptyView {
        self.embeddedID = embeddedID
        self.embeddedSize = embeddedSize
        self.selection = selection
        self.filterInstances = nil
        self.placeholder = { EmptyView() }
    }

    /// Creates a new AirshipEmbeddedView that filters which pending instances are eligible.
    ///
    /// - Parameters:
    ///   - embeddedID: The embedded ID.
    ///   - embeddedSize: The embedded size info. This is needed in a scroll view to determine proper percent based sizing.
    ///   - selection: How to select which pending content to display when more than one is available. Defaults to `.priority`.
    ///   - filterInstances: Filter deciding which pending instances are eligible. Applied before `selection`, so a filtered-out instance is never displayed even when `selection` targets it.
    ///   - placeholder: The place holder block.
    public init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize? = nil,
        selection: AirshipEmbeddedSelection = .priority,
        filterInstances: @escaping AirshipEmbeddedFilter,
        @ViewBuilder placeholder: @escaping () -> PlaceHolder
    ) {
        self.embeddedID = embeddedID
        self.embeddedSize = embeddedSize
        self.selection = selection
        self.filterInstances = filterInstances
        self.placeholder = placeholder
    }

    /// Creates a new AirshipEmbeddedView that filters which pending instances are eligible.
    ///
    /// - Parameters:
    ///   - embeddedID: The embedded ID.
    ///   - embeddedSize: The embedded size info. This is needed in a scroll view to determine proper percent based sizing.
    ///   - selection: How to select which pending content to display when more than one is available. Defaults to `.priority`.
    ///   - filterInstances: Filter deciding which pending instances are eligible. Applied before `selection`, so a filtered-out instance is never displayed even when `selection` targets it.
    public init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize? = nil,
        selection: AirshipEmbeddedSelection = .priority,
        filterInstances: @escaping AirshipEmbeddedFilter
    ) where PlaceHolder == EmptyView {
        self.embeddedID = embeddedID
        self.embeddedSize = embeddedSize
        self.selection = selection
        self.filterInstances = filterInstances
        self.placeholder = { EmptyView() }
    }

    /// Creates a new AirshipEmbeddedView.
    ///
    /// - Parameters:
    ///   - embeddedID: The embedded ID.
    ///   - embeddedSize: The embedded size info. This is needed in a scroll view to determine proper percent based sizing.
    ///   - comparator: Optional comparator used to sort the available embedded contents. Defaults to priority ordering.
    ///   - placeholder: The place holder block.
    @available(*, deprecated, message: "Use init(embeddedID:embeddedSize:selection:placeholder:) with .comparator(...)")
    public init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize? = nil,
        comparator: AirshipEmbeddedComparator?,
        @ViewBuilder placeholder: @escaping () -> PlaceHolder
    ) {
        self.init(
            embeddedID: embeddedID,
            embeddedSize: embeddedSize,
            selection: comparator.map { .comparator($0) } ?? .priority,
            placeholder: placeholder
        )
    }

    /// Creates a new AirshipEmbeddedView.
    ///
    /// - Parameters:
    ///   - embeddedID: The embedded ID.
    ///   - embeddedSize: The embedded size info. This is needed in a scroll view to determine proper percent based sizing.
    ///   - comparator: Optional comparator used to sort the available embedded contents. Defaults to priority ordering.
    @available(*, deprecated, message: "Use init(embeddedID:embeddedSize:selection:) with .comparator(...)")
    public init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize? = nil,
        comparator: AirshipEmbeddedComparator?
    ) where PlaceHolder == EmptyView {
        self.init(
            embeddedID: embeddedID,
            embeddedSize: embeddedSize,
            selection: comparator.map { .comparator($0) } ?? .priority
        )
    }

    public var body: some View {
        // The content view owns the `@StateObject`, and `.id` gives it an identity derived
        // from the parameters that model is built from. SwiftUI keys state by structural
        // position, not by property values, so without this a new `embeddedID` or
        // `selection` would reach the struct and never reach the model.
        AirshipEmbeddedContent(
            embeddedID: embeddedID,
            embeddedSize: embeddedSize,
            selection: selection,
            filterInstances: filterInstances,
            placeholder: placeholder
        )
        .id("\(embeddedID)\u{1}\(selection.changeKey)")
    }
}

/// Holds the state for one `(embeddedID, selection)` pair. Re-created by `.id` when either
/// changes — see ``AirshipEmbeddedView/body``.
private struct AirshipEmbeddedContent<PlaceHolder: View>: View {

    @Environment(\.airshipEmbeddedViewStyle)
    private var style

    @Environment(\.airshipEmbeddedMotion)
    private var motion

    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    @Environment(\.colorScheme)
    private var colorScheme

    @StateObject
    private var viewModel: EmbeddedViewModel

    private let placeholder: () -> PlaceHolder
    private let embeddedID: String
    private let embeddedSize: AirshipEmbeddedSize?
    private let selection: AirshipEmbeddedSelection
    private let filterInstances: AirshipEmbeddedFilter?

    init(
        embeddedID: String,
        embeddedSize: AirshipEmbeddedSize?,
        selection: AirshipEmbeddedSelection,
        filterInstances: AirshipEmbeddedFilter?,
        placeholder: @escaping () -> PlaceHolder
    ) {
        self.embeddedID = embeddedID
        self.embeddedSize = embeddedSize
        self.selection = selection
        self.filterInstances = filterInstances
        self.placeholder = placeholder
        self._viewModel = StateObject(
            wrappedValue: EmbeddedViewModel(
                embeddedID: embeddedID,
                selection: selection,
                filterInstances: filterInstances
            )
        )
    }

    private var motionContext: EmbeddedMotionContext {
        EmbeddedMotionContext(
            motion: motion,
            reduceMotion: reduceMotion,
            darkMode: colorScheme == .dark,
            holdsSlotForExit: style.isDefault
        )
    }

    var body: some View {
        let resolvedPending = self.resolvedPending
        let motionContext = self.motionContext
        let pendingConfig = resolvedPending.map { item in
            AirshipEmbeddedViewStyleConfiguration.Pending(
                content: AirshipEmbeddedContentView(
                    embeddedInfo: item.embeddedInfo,
                    view: {
                        EmbeddedView(
                            presentation: item.presentation,
                            layout: item.layout,
                            thomasEnvironment: item.environment,
                            embeddedSize: embeddedSize
                        )
                    },
                    dismissHandle: item.dismissHandle
                ),
                onDismiss: { item.dismissHandle.dismiss() },
                transition: motionContext.contentTransition(for: item)
            )
        }

        let configuration = AirshipEmbeddedViewStyleConfiguration(
            embeddedID: embeddedID,
            pending: pendingConfig,
            placeHolder: AnyView(self.placeholder()),
            selection: selection,
            selected: pendingConfig.first,
            placeholderTransition: motionContext.placeholderTransition(wait: viewModel.placeholderWait),
            clipsContent: viewModel.clipsContent
        )

        return self.style.makeBody(configuration: configuration)
            .airshipOnChangeOf(motionContext, initial: true) { context in
                viewModel.motionContext = context
            }
            // Recording is a side effect, so it can't live in `body` — and this is the
            // truer moment for it anyway: the tracker is "last displayed", and until now it
            // recorded what was selected.
            .task(id: pendingConfig.first?.id) {
                guard let selectedInstanceID = pendingConfig.first?.id else { return }
                viewModel.tracker.record(
                    embeddedID: embeddedID,
                    instanceID: selectedInstanceID
                )
            }
    }

    /// Eligible pending, ordered by `selection` preference — most preferred first. A single-
    /// instance style shows the first element; a style that shows more than one, like a
    /// carousel, can use the rest.
    ///
    /// Resolved fresh each render from the selection and filter this render was handed, rather
    /// than the ones the view model was built with — so a changed filter, `.instance`,
    /// comparator, or ordering takes effect without the model knowing anything changed. The
    /// model holds the filter it was built with (it needs one to decide what to send the AI),
    /// and a closure can't be keyed.
    private var resolvedPending: [PendingEmbedded] {
        EmbeddedViewModel.displayOrder(
            of: viewModel.displayPending,
            outcome: viewModel.aiOutcome,
            selection: selection,
            filterInstances: filterInstances,
            embeddedID: embeddedID,
            tracker: viewModel.tracker
        )
    }
}

/// - Note: For internal use only. :nodoc:
public struct AirshipEmbeddedContentView: View, Identifiable {
    public let embeddedInfo: AirshipEmbeddedInfo

    nonisolated public var id: String {
        embeddedInfo.instanceID
    }

    private let view: () -> EmbeddedView
    private let dismissHandle: ThomasDismissHandle

    internal init(
        embeddedInfo: AirshipEmbeddedInfo,
        view: @escaping () -> EmbeddedView,
        dismissHandle: ThomasDismissHandle
    ) {
        self.embeddedInfo = embeddedInfo
        self.view = view
        self.dismissHandle = dismissHandle
    }

    public func dismiss() {
        self.dismissHandle.dismiss()
    }

    @ViewBuilder
    public var body: some View {
        view()
            .id(embeddedInfo.instanceID)
    }
}

public struct AirshipEmbeddedViewStyleConfiguration {
    public struct Pending: Identifiable {
        public let content: AirshipEmbeddedContentView
        public let onDismiss: @MainActor () -> Void

        /// How the content moves in and out of its slot: the scene's transition, adjusted for
        /// ``AirshipEmbeddedMotion`` and Reduce Motion, or a fade when the scene sets none. A style
        /// that shows a single instance can apply it to `content`, and clip the content if a slide
        /// shouldn't draw over the views around it. Only the default style holds the slot's size
        /// while content leaves.
        public let transition: AnyTransition

        public var id: String { content.id }
    }

    public let embeddedID: String

    /// Eligible pending content, already ordered by `selection` preference — most preferred
    /// first. `selected` is this array's first element. A style that shows more than one
    /// instance, like a carousel, can use the rest in this same order.
    public let pending: [Pending]
    public let placeHolder: AnyView

    /// How the view model ordered `pending`. Exposed for a custom style that wants to
    /// re-derive its own order instead of using `pending`'s.
    public let selection: AirshipEmbeddedSelection

    /// The pre-computed selected content — `pending.first`. `nil` means show the placeholder.
    public let selected: Pending?

    /// How the placeholder fades in and out.
    internal let placeholderTransition: AnyTransition

    /// Whether the content clips to the slot, so a scene transition doesn't draw over the views
    /// around it. Never the placeholder.
    internal let clipsContent: Bool

    /// Optional comparator used to sort the available embedded contents.
    @available(*, deprecated, message: "Use `selection`.")
    public var comparator: AirshipEmbeddedComparator? {
        if case .comparator(let comparator) = selection {
            return comparator
        }
        return nil
    }

    /// Deprecated: Use `pending` instead.
    @available(*, deprecated, message: "Use `pending` which includes dismissal logic per-view.")
    public var views: [AirshipEmbeddedContentView] {
        return pending.map { $0.content }
    }

    internal init(
        embeddedID: String,
        pending: [Pending],
        placeHolder: AnyView,
        selection: AirshipEmbeddedSelection = .priority,
        selected: Pending? = nil,
        placeholderTransition: AnyTransition = .opacity,
        clipsContent: Bool = false
    ) {
        self.embeddedID = embeddedID
        self.pending = pending
        self.placeHolder = placeHolder
        self.selection = selection
        self.selected = selected
        self.placeholderTransition = placeholderTransition
        self.clipsContent = clipsContent
    }
}

/// Protocol for customizing an Airship embedded view with a style
public protocol AirshipEmbeddedViewStyle: Sendable {
    associatedtype Body: View
    typealias Configuration = AirshipEmbeddedViewStyleConfiguration
    @preconcurrency @MainActor
    func makeBody(configuration: Self.Configuration) -> Self.Body
}

extension AirshipEmbeddedViewStyle where Self == DefaultAirshipEmbeddedViewStyle {
    /// Default style
    public static var defaultStyle: Self {
        return .init()
    }
}

/// Default style for embedded views
public struct DefaultAirshipEmbeddedViewStyle: AirshipEmbeddedViewStyle {
    @ViewBuilder
    @MainActor
    public func makeBody(configuration: Configuration) -> some View {
        ZStack {
            // Its own layer, so clipping a scene transition never cuts off the placeholder.
            ZStack {
                if let selected = configuration.selected {
                    selected.content
                        .id(selected.id)
                        .transition(selected.transition)
                }
            }
            .clipShape(EmbeddedSlotClip(isEnabled: configuration.clipsContent))

            if configuration.selected == nil {
                configuration.placeHolder
                    .transition(configuration.placeholderTransition)
            }
        }
    }
}

/// Clips content to the slot while a scene transition is in play. Otherwise nothing is clipped,
/// so content without one draws exactly as before. A shape rather than a conditional
/// `.clipped()`, which would rebuild the content whenever it flipped.
private struct EmbeddedSlotClip: Shape {
    /// Large enough that nothing the slot draws reaches the edge, so the clip is a no-op.
    private static let unclippedInset: CGFloat = -100_000

    let isEnabled: Bool

    func path(in rect: CGRect) -> Path {
        Path(isEnabled ? rect : rect.insetBy(dx: Self.unclippedInset, dy: Self.unclippedInset))
    }
}

/// How an ``AirshipEmbeddedView`` animates content in and out.
///
/// The scene's `transition` decides the effect, so it can be changed after the app ships. This
/// only limits it. Reduce Motion applies on top: slides become fades and the slot snaps.
public enum AirshipEmbeddedMotion: Sendable, Equatable {
    /// Play the scene's transition and animate the slot's size with it. The default.
    case automatic

    /// Play the scene's transition but snap the slot to its new size, for hosts where animated
    /// reflow is unwanted, like long scrolling lists. Content leaving the slot empty finishes its
    /// exit before the slot snaps.
    case contentOnly

    /// No animation, even when the scene sets a transition.
    case none
}

private struct AirshipEmbeddedMotionKey: EnvironmentKey {
    static let defaultValue: AirshipEmbeddedMotion = .automatic
}

extension EnvironmentValues {
    fileprivate var airshipEmbeddedMotion: AirshipEmbeddedMotion {
        get { self[AirshipEmbeddedMotionKey.self] }
        set { self[AirshipEmbeddedMotionKey.self] = newValue }
    }
}

extension View {
    /// Sets how Airship embedded views in this hierarchy animate content in and out.
    public func airshipEmbeddedMotion(_ motion: AirshipEmbeddedMotion) -> some View {
        self.environment(\.airshipEmbeddedMotion, motion)
    }
}

struct AnyAirshipEmbeddedViewStyle: AirshipEmbeddedViewStyle {
    @ViewBuilder
    private let _makeBody: @MainActor @Sendable (Configuration) -> AnyView

    /// Whether this is the default style, the only one that plays each content's transition.
    let isDefault: Bool

    init<S: AirshipEmbeddedViewStyle>(style: S) {
        isDefault = style is DefaultAirshipEmbeddedViewStyle
        _makeBody = { @MainActor configuration in
            AnyView(style.makeBody(configuration: configuration))
        }
    }

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        _makeBody(configuration)
    }
}

struct AirshipEmbeddedViewStyleKey: EnvironmentKey {
    static let defaultValue: AnyAirshipEmbeddedViewStyle = AnyAirshipEmbeddedViewStyle(style: .defaultStyle)
}

extension EnvironmentValues {
    fileprivate var airshipEmbeddedViewStyle: AnyAirshipEmbeddedViewStyle {
        get { self[AirshipEmbeddedViewStyleKey.self] }
        set { self[AirshipEmbeddedViewStyleKey.self] = newValue }
    }
}

extension View {
    /// Setter for applying a style to an Airship embedded view
    public func setAirshipEmbeddedStyle<S>(
        _ style: S
    ) -> some View where S: AirshipEmbeddedViewStyle {
        self.environment(
            \.airshipEmbeddedViewStyle,
            AnyAirshipEmbeddedViewStyle(style: style)
        )
    }
}
