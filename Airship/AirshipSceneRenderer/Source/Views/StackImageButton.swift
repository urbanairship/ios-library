/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
import Combine
@_spi(AirshipInternal) import AirshipBasement

struct StackImageButton : View {

    /// Image Button model.
    private let info: ThomasViewInfo.StackImageButton

    /// View constraints.
    private let constraints: ViewConstraints

    @Environment(\.thomasSelectorEnvironment) private var selectorEnvironment
    @Environment(\.layoutState) private var layoutState
    @EnvironmentObject private var thomasEnvironment: ThomasEnvironment
    @EnvironmentObject private var thomasState: ThomasState
    @Environment(\.thomasAssociatedLabelResolver) private var associatedLabelResolver

    init(info: ThomasViewInfo.StackImageButton, constraints: ViewConstraints) {
        self.info = info
        self.constraints = constraints
    }

    private var resolveItems: [ThomasViewInfo.StackImageButton.Item] {
        ThomasPropertyOverride.resolveRequired(
            state: thomasState,
            overrides: info.overrides?.items,
            defaultValue: info.properties.items
        )
    }

    private var resolvedAccessible: ThomasAccessibleInfo {
        info.accessible.resolvingDescriptions(
            state: thomasState,
            contentDescription: info.overrides?.contentDescription,
            localizedContentDescription: info.overrides?.localizedContentDescription
        )
    }

    private var resolvedContentDescription: String? {
        let accessible = resolvedAccessible
        if let contentDescription = accessible.contentDescription {
            return contentDescription
        }

        guard let localized = accessible.localizedContentDescription else {
            return nil
        }

        if let refs = localized.refs {
            for ref in refs {
                if let string = thomasEnvironment.localizedString(key: ref) {
                    return string
                }
            }
        } else if let ref = localized.ref {
            if let string = thomasEnvironment.localizedString(key: ref) {
                return string
            }
        }

        return localized.fallback
    }

    private var associatedLabel: String? {
        associatedLabelResolver?.labelFor(
            identifier: info.properties.identifier,
            viewType: .imageButton,
            thomasState: thomasState
        )
    }

    @ViewBuilder
    var body: some View {
        AirshipButton(
            identifier: self.info.properties.identifier,
            reportingMetadata: self.info.properties.reportingMetadata,
            description: self.resolvedContentDescription,
            outcomes: makeOutcomes(),
            eventHandlers: self.info.commonProperties.eventHandlers,
            tapEffect: self.info.properties.tapEffect
        ) {
            StackImageItemsView(items: resolveItems, constraints: constraints)
                .constraints(constraints, fixedSize: true)
                .thomasCommon(self.info, scope: [.background])
                .accessible(
                    self.resolvedAccessible,
                    associatedLabel: self.associatedLabel,
                    hideIfDescriptionIsMissing: false
                )
                .background(Color.airshipTappableClear)
        }
        .thomasCommon(self.info, scope: [.enableBehaviors, .visibility])
        .environment(
            \.layoutState,
             layoutState.override(
                buttonState: ButtonState(identifier: self.info.properties.identifier)
             )
        )
        .accessibilityHidden(info.accessible.accessibilityHidden ?? false)
    }

    private func makeOutcomes() -> [ThomasOutcome] {
        if let outcomes = self.info.properties.outcomes {
            return outcomes
        }
        
        var result = self.info.properties.clickBehaviors?.map(\.asOutcome) ?? []
        if let action = self.info.properties.actions?.asOutcome() {
            result.append(action)
        }
        
        return result
    }
}

/// The stacked item content shared by `StackImageButton` and `StackImageView`,
/// extracted into its own concrete `View` type.
///
/// Inlining this `ZStack`/`ForEach`/`switch` directly in `StackImageButton.body`
/// (on top of the `constraints`/`thomasCommon`/`accessible` modifier chain) builds
/// an opaque-type tree large enough to crash the Xcode 27 / Swift 6.4 optimizer
/// under -O + library evolution (non-terminating substOpaqueTypesWithUnderlyingTypes
/// in SILGen). Referencing a named struct keeps `body`'s type tree small while
/// preserving full static typing (and thus view identity / animations), unlike
/// erasing to `AnyView`.
struct StackImageItemsView: View {

    let items: [ThomasViewInfo.StackImageButton.Item]
    let constraints: ViewConstraints

    @Environment(\.thomasSelectorEnvironment) private var selectorEnvironment
    @EnvironmentObject private var thomasEnvironment: ThomasEnvironment

    var body: some View {
        ZStack {
            ForEach(0..<items.count, id: \.self) { index in
                let item = items[index]
                switch(item) {
                case .icon(let item):
                    Icons.icon(info: item.icon, selectorEnvironment: selectorEnvironment)
                case .imageURL(let info):
                    ThomasAsyncImage(
                        url: info.urlSelectors?.resolve(selectorEnvironment) ?? info.url,
                        loadImage: thomasEnvironment.imageLoader.load,
                        image: { image, imageSize in
                            image.fitMedia(
                                mediaFit: info.mediaFit,
                                cropPosition: info.cropPosition,
                                constraints: constraints,
                                imageSize: imageSize
                            )
                            .airshipApplyIfPresent(info.scale) { view, scale in
                                // After fitting, so a crop keeps the item's aspect and auto lengths scale too.
                                view.scaleEffect(min(max(scale, 0), 1))
                            }
                        },
                        placeholder: {
                            AirshipProgressView()
                                .airshipApplyIfPresent(info.scale) { view, scale in
                                    view.scaleEffect(min(max(scale, 0), 1))
                                }
                        }
                    )
                case .shape(let info):
                    Shapes.shape(
                        info: info.shape, constraints: constraints, selectorEnvironment: selectorEnvironment
                    )
                }
            }
        }
    }
}
