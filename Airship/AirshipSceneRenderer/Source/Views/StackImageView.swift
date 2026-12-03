/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
@_spi(AirshipInternal) import AirshipBasement

/// Non-interactive counterpart to `StackImageButton`. Renders a stack of
/// icon/shape/image items for decorative elements, such as a banner nub.
struct StackImageView: View {

    /// Stack image view model.
    private let info: ThomasViewInfo.StackImageView

    /// View constraints.
    private let constraints: ViewConstraints

    @EnvironmentObject private var thomasState: ThomasState

    init(info: ThomasViewInfo.StackImageView, constraints: ViewConstraints) {
        self.info = info
        self.constraints = constraints
    }

    private var resolvedItems: [ThomasViewInfo.StackImageButton.Item] {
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

    var body: some View {
        StackImageItemsView(items: resolvedItems, constraints: constraints)
            .constraints(constraints, fixedSize: true)
            .thomasCommon(self.info)
            .accessible(
                resolvedAccessible,
                associatedLabel: nil,
                hideIfDescriptionIsMissing: true
            )
    }
}
