/* Copyright Airship and Contributors */

import SwiftUI
import AirshipCore
@_spi(AirshipInternal) import AirshipScenes
@_spi(AirshipInternal) import AirshipSceneRenderer
@_spi(AirshipInternal) import AirshipBasement

protocol EmbeddedViewMaker {}
extension EmbeddedViewMaker {

    @MainActor
    func makeEmbeddedView<Content: View>(
        id: String, 
        parentWidth: CGFloat? = nil,
        parentHeight: CGFloat? = nil,
        isShowingPlaceholder: Bool,
        @ViewBuilder placeholder: @escaping () -> Content
    ) -> some View {
        AirshipEmbeddedView(
            embeddedID: isShowingPlaceholder ? "nonexistent view id" : id,
            embeddedSize: AirshipEmbeddedSize(parentWidth: parentWidth, parentHeight: parentHeight),
            placeholder:placeholder
        )
    }
}

struct EmbeddedUnboundedHorizontalScrollView: View, EmbeddedViewMaker {
    @EnvironmentObject var model: EmbeddedPlaygroundMenuViewModel

    @State
    private var size: CGSize?

    @ViewBuilder
    private var embeddedView: some View {
        let keyItems = [KeyItem(name: "Embedded view frame",
                                color: .red),
                        KeyItem(name: "Scroll view frame",
                                color: .gray),
                        KeyItem(name: "Placeholder view",
                                color: .green)]

        ScrollView(.horizontal) {
            let exampleItem = Text("Example item")
                .font(.largeTitle)
                .frame(width: 200, height: 200)
                .background(Color.orange)

            HStack(spacing: 20) {
                exampleItem
                exampleItem

                makeEmbeddedView(
                    id: model.selectedEmbeddedID,
                    parentWidth: $size.wrappedValue?.width,
                    isShowingPlaceholder: model.isShowingPlaceholder
                ) {
                    Text("Placeholder")
                        .font(.largeTitle)
                        .frame(width: 200, height: 200)
                        .background(Color.green)
                }
                .id(model.isShowingPlaceholder)

                exampleItem
                exampleItem
            }
        }
        .airshipMeasureView($size)
        .border(Color.gray, width: 3)
        .addKeyView(keyItems:keyItems)
        .addPlaceholderToggle(state: $model.isShowingPlaceholder)
        .navigationTitle(model.selectedFileID)
    }

    var body: some View {
        embeddedView
    }
}

struct EmbeddedUnboundedVerticalScrollView: View, EmbeddedViewMaker {
    @EnvironmentObject var model: EmbeddedPlaygroundMenuViewModel
    
    @State
    private var size: CGSize?

    private var embeddedView: some View {
        let keyItems = [KeyItem(name: "Embedded view frame",
                                color: .red),
                        KeyItem(name: "Scroll view frame",
                                color: .gray),
                        KeyItem(name: "Placeholder view",
                                color: .green)]

        let exampleItem = Text("Example item")
            .font(.largeTitle)
            .frame(width: 200, height: 200)
            .background(Color.orange)

        return ScrollView(.vertical) {

            VStack(spacing: 20) {
                exampleItem
                exampleItem
                makeEmbeddedView(
                    id: model.selectedEmbeddedID,
                    parentWidth: size?.width,
                    parentHeight: size?.height,
                    isShowingPlaceholder: model.isShowingPlaceholder
                ) {
                    Text("Placeholder")
                        .font(.largeTitle)
                        .frame(width: 200, height: 200)
                        .background(Color.green)
                }
                .id(model.isShowingPlaceholder)
                exampleItem
                exampleItem
            }
        }
        .airshipMeasureView($size)
        .border(Color.gray, width: 3)
        .addKeyView(keyItems:keyItems)
        .addPlaceholderToggle(state: $model.isShowingPlaceholder)
        .navigationTitle(model.selectedFileID)

    }

    var body: some View {
        embeddedView
    }
}

struct EmbeddedHorizontalScrollView: View, EmbeddedViewMaker {
    @EnvironmentObject var model: EmbeddedPlaygroundMenuViewModel

    @State
    private var size: CGSize?


    var embeddedView: some View {
        let keyItems = [KeyItem(name: "Embedded view frame",
                                color: .red),
                        KeyItem(name: "Scroll view frame",
                                color: .gray),
                        KeyItem(name: "Placeholder view",
                                color: .green)]

        return ScrollView(.horizontal) {
            let exampleItem = Text("Example item")
                .font(.largeTitle)
                .frame(width: 200, height: 200)
                .background(Color.orange)

            HStack(spacing: 20) {
                exampleItem
                exampleItem
                makeEmbeddedView(
                    id: model.selectedEmbeddedID,
                    parentWidth: size?.width,
                    parentHeight: size?.height,
                    isShowingPlaceholder: model.isShowingPlaceholder
                ) {
                    Text("Placeholder")
                        .font(.largeTitle)
                        .frame(width: 200, height: 200)
                        .background(Color.green)
                }.id(model.isShowingPlaceholder)
                exampleItem
                exampleItem
            }
        }
        .airshipMeasureView($size)
        .border(Color.gray, width: 3)
        .addKeyView(keyItems:keyItems)
        .addPlaceholderToggle(state: $model.isShowingPlaceholder)
        .navigationTitle(model.selectedFileID)


    }

    var body: some View {
        embeddedView
    }
}

struct EmbeddedFixedFrameView: View, EmbeddedViewMaker {
    @EnvironmentObject var model: EmbeddedPlaygroundMenuViewModel

    let keyItems = [KeyItem(name: "Fixed size frame",
                            color: .red),
                    KeyItem(name: "Placeholder view",
                            color: .green)]

    private var embeddedView: some View {
        Group {
            makeEmbeddedView(
                id: model.selectedEmbeddedID,
                isShowingPlaceholder: model.isShowingPlaceholder
            ) {
                Text("Placeholder")
                    .font(.largeTitle)
                    .frame(width: 200, height: 200)
                    .background(Color.green)
            }
            .frame(maxWidth: 200, maxHeight:200)
            .border(Color.red, width: 3)
            .id(model.isShowingPlaceholder)
            .addKeyView(keyItems: keyItems)
            .addPlaceholderToggle(state: $model.isShowingPlaceholder)
        }
        .navigationTitle(model.selectedFileID)
    }

    var body: some View {
        embeddedView
    }
}

/// Lets the on-device model pick which pending instance to show, using each scene's
/// `content_description`.
///
/// To exercise it: select every `ai-selection-*` scene in the picker (each one stacks a
/// pending instance under the shared `ai selection` embedded ID), then open this screen.
/// The user context below is what the model ranks against — flip it to dogs and the
/// winner should change.
struct EmbeddedAISelectionView: View {

    private static let catContext = "User interests: cats"
    private static let dogContext = "User interests: dogs"

    /// Holds the context the provider hands back. A box rather than a captured snapshot:
    /// toggling re-creates the embedded view (via `.id`), and that re-ask races the
    /// `onChange` that would reinstall a snapshot provider — so the provider reads live
    /// state instead of being replaced. Seeded to match `likesCats`, so a re-ask that
    /// lands before the first `onChange` still sees real context.
    @MainActor
    final class ContextBox {
        var summary: String = EmbeddedAISelectionView.catContext
    }

    @EnvironmentObject var model: EmbeddedPlaygroundMenuViewModel

    @State private var likesCats: Bool = true
    @State private var box = ContextBox()

    private var contextSummary: String {
        likesCats ? Self.catContext : Self.dogContext
    }

    var body: some View {
        VStack(spacing: 16) {
            Toggle("User likes cats", isOn: $likesCats)

            Text("Context: \(contextSummary)")
                .font(.caption2)
                .foregroundColor(.secondary)

            AirshipEmbeddedView(
                embeddedID: model.selectedEmbeddedID,
                selection: .ai(
                    prompt: "Show content that matches the user's interests.",
                    fallback: .priority
                )
            ) {
                Text("Deciding…")
                    .font(.callout)
                    .frame(maxWidth: .infinity, minHeight: 80)
                    .background(Color.green.opacity(0.3))
            }
            // The model runs once per pending set; rebuild the view so toggling the
            // context re-asks rather than showing the previous winner.
            .id(likesCats)
            .border(Color.red, width: 3)

            Spacer()
        }
        .padding()
        .navigationTitle("AI selection")
        .onChangeOfCompat(likesCats, initial: true) { _ in
            box.summary = contextSummary
        }
        .onAppear {
            let box = box
            Airship.ai.setContextProvider(for: AirshipAI.EmbeddedSelection.usage) { _ in
                AirshipAI.Context(items: [.init(content: await box.summary)])
            }
        }
        .onDisappear {
            Airship.ai.setContextProvider(for: AirshipAI.EmbeddedSelection.usage, nil)
        }
    }
}

/// Every embedded transition in a typical spot: a promo card at the top of a home feed.
///
/// Built from `Messages/EmbeddedTransitions/embedded-transitions-demo.json`, a complete embedded
/// scene plus one `transition` per variant, so Android can demo from the same file.
///
/// One row per effect. A card always leaves with the effect it arrived with, so a row's Replace
/// and Dismiss only light up while that row's card is the one showing.
struct EmbeddedTransitionsDemoView: View {
    @StateObject private var demo = EmbeddedTransitionsDemo()
    @State private var motion: AirshipEmbeddedMotion = .automatic
    @State private var showsPlaceholder = true

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Good morning")
                        .font(.title.bold())

                    AirshipEmbeddedView(embeddedID: EmbeddedTransitionsDemo.embeddedID) {
                        if showsPlaceholder {
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Color.secondary.opacity(0.15))
                                .frame(height: 80)
                                .overlay(Text("Placeholder").foregroundColor(.secondary))
                        }
                    }
                    .airshipEmbeddedMotion(motion)

                    ForEach(0..<3) { index in
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.orange.opacity(0.25))
                            .frame(height: 70)
                            .overlay(Text("Feed item \(index + 1)"))
                    }
                }
                .padding()
            }
            .frame(maxHeight: .infinity)

            Divider()

            List {
                Section {
                    Picker("Motion", selection: $motion) {
                        Text("Automatic").tag(AirshipEmbeddedMotion.automatic)
                        Text("Content only").tag(AirshipEmbeddedMotion.contentOnly)
                        Text("None").tag(AirshipEmbeddedMotion.none)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Placeholder", isOn: $showsPlaceholder)
                }

                Section("Effects") {
                    ForEach(demo.variants.indices, id: \.self) { index in
                        effectRow(index)
                    }
                }

                if let error = demo.error {
                    Text(error).font(.caption).foregroundColor(.red)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .navigationTitle("Transitions demo")
        .onDisappear { demo.dismissAll() }
    }

    private func effectRow(_ index: Int) -> some View {
        let variant = demo.variants[index]
        let isCurrent = demo.currentVariant == index
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(variant.name).font(.headline)
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor)
                }
            }
            Text(variant.summary)
                .font(.caption)
                .foregroundColor(.secondary)
            HStack {
                Button("Show") { demo.show(index) }
                    .disabled(demo.currentVariant != nil)
                Button("Replace") { demo.replace(with: index) }
                    .disabled(!isCurrent)
                Button("Dismiss") { demo.dismissCurrent() }
                    .disabled(!isCurrent)
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }
}

@MainActor
final class EmbeddedTransitionsDemo: ObservableObject {
    static let embeddedID = "transitions_demo"

    struct Variant {
        let name: String
        let color: String
        let transition: [String: Any]?

        /// "In: slide from top, 350 ms · Out: fade, 250 ms"
        var summary: String {
            guard let transition else { return "No transition set: today's crossfade" }
            return "In: \(Self.describe(transition["in"], entering: true)) · Out: \(Self.describe(transition["out"], entering: false))"
        }

        private static func describe(_ effect: Any?, entering: Bool) -> String {
            guard let effect = effect as? [String: Any], let type = effect["type"] as? String else {
                return "?"
            }
            let towards = entering ? "from" : "to"
            let ms = (effect["duration_milliseconds"] as? Int).map { "\($0) ms" } ?? "300 ms"
            switch type {
            case "slide":
                let edge = effect["edge"] as? [String: String] ?? [:]
                let side = edge["vertical"] == "center" ? edge["horizontal"] ?? "" : edge["vertical"] ?? ""
                return "slide \(towards) \(side), \(ms)"
            case "explode":
                let corner = effect["corner"] as? [String: String] ?? [:]
                return "explode \(towards) \(corner["vertical"] ?? "") \(corner["horizontal"] ?? ""), \(ms)"
            default:
                return "\(type), \(ms)"
            }
        }
    }

    let variants: [Variant]
    private let layout: [String: Any]

    /// Displayed instances, oldest first. The oldest is the one on screen.
    private var shown: [(id: UUID, variant: Int, cancellable: any AirshipMainActorCancellable)] = [] {
        didSet { currentVariant = shown.first?.variant }
    }
    private var cardCount = 0

    /// The effect of the card on screen, `nil` when the slot is empty.
    @Published private(set) var currentVariant: Int?
    @Published private(set) var error: String?

    init() {
        let path = Bundle.main.resourcePath! + "/Messages/EmbeddedTransitions/embedded-transitions-demo.json"
        let json = (try? Data(contentsOf: URL(fileURLWithPath: path)))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        self.layout = json["layout"] as? [String: Any] ?? [:]
        self.variants = (json["variants"] as? [[String: Any]] ?? []).map {
            Variant(
                name: $0["name"] as? String ?? "",
                color: $0["color"] as? String ?? "#3A5BA0",
                transition: $0["transition"] as? [String: Any]
            )
        }
    }

    func show(_ index: Int) {
        guard variants.indices.contains(index) else { return }
        cardCount += 1
        let card = cardCount
        do {
            let variant = variants[index]
            var layout = self.layout
            var presentation = layout["presentation"] as? [String: Any] ?? [:]
            var placement = presentation["default_placement"] as? [String: Any] ?? [:]
            placement["transition"] = variant.transition
            // Every other card is lighter, so a replace reads as a different card.
            placement["background_color"] = ["default": ["hex": variant.color, "alpha": card.isMultiple(of: 2) ? 0.7 : 1]]
            presentation["default_placement"] = placement
            layout["presentation"] = presentation
            layout["view"] = Self.retitle(layout["view"], title: variant.name, body: "Card \(card). \(variant.summary)")

            let decoded = try JSONDecoder().decode(
                AirshipLayout.self,
                from: JSONSerialization.data(withJSONObject: layout)
            )
            guard case .embedded(let embedded) = decoded.presentation else { return }

            let id = UUID()
            let cancellable = AirshipEmbeddedViewManager.shared.addPending(
                presentation: embedded,
                layout: decoded,
                delegate: EmbeddedTransitionsDemoDelegate { [weak self] in self?.remove(id) },
                extras: nil,
                priority: 0,
                extensions: DefaultThomasExtensions()
            )
            shown.append((id, index, cancellable))
            error = nil
        } catch {
            self.error = "\(error)"
        }
    }

    /// The current card leaves with its own `out` while the new one arrives with its `in`.
    func replace(with index: Int) {
        let current = shown.first
        show(index)
        current?.cancellable.cancel()
    }

    func dismissCurrent() {
        shown.first?.cancellable.cancel()
    }

    func dismissAll() {
        shown.forEach { $0.cancellable.cancel() }
    }

    private func remove(_ id: UUID) {
        shown.removeAll { $0.id == id }
    }

    /// Sets the card's first two labels: the title and the body.
    private static func retitle(_ view: Any?, title: String, body: String) -> Any? {
        guard var view = view as? [String: Any], var items = view["items"] as? [[String: Any]], items.count >= 2 else {
            return view
        }
        for (index, text) in [title, body].enumerated() {
            var item = items[index]
            var label = item["view"] as? [String: Any] ?? [:]
            label["text"] = text
            item["view"] = label
            items[index] = item
        }
        view["items"] = items
        return view
    }
}

@MainActor
private final class EmbeddedTransitionsDemoDelegate: ThomasDelegate {
    private let onDismiss: @MainActor () -> Void

    init(onDismiss: @escaping @MainActor () -> Void) {
        self.onDismiss = onDismiss
    }

    func onVisibilityChanged(isVisible: Bool, isForegrounded: Bool) {}
    func onReportingEvent(_ event: ThomasReportingEvent) {}
    func onDismissed(cancel: Bool) { onDismiss() }
}

#Preview {
    EmbeddedUnboundedHorizontalScrollView()
}



