/* Copyright Airship and Contributors */

import Foundation
import SwiftUI

/// Controller view that loads the user's subscriptions and publishes them at
/// `$subscriptions.current` for the views inside it.
@MainActor
struct SubscriptionsController: View {
    private let info: ThomasViewInfo.SubscriptionsController
    private let constraints: ViewConstraints

    @EnvironmentObject private var environment: ThomasEnvironment
    @EnvironmentObject private var state: ThomasState

    init(
        info: ThomasViewInfo.SubscriptionsController,
        constraints: ViewConstraints
    ) {
        self.info = info
        self.constraints = constraints
    }

    var body: some View {
        Content(
            info: self.info,
            constraints: constraints,
            environment: environment,
            parentState: state
        )
    }

    @MainActor
    struct Content: View {
        @EnvironmentObject private var thomasEnvironment: ThomasEnvironment
        private let info: ThomasViewInfo.SubscriptionsController
        private let constraints: ViewConstraints

        @StateObject private var subscriptionsState: SubscriptionsState
        @StateObject private var state: ThomasState

        init(
            info: ThomasViewInfo.SubscriptionsController,
            constraints: ViewConstraints,
            environment: ThomasEnvironment,
            parentState: ThomasState
        ) {
            self.info = info
            self.constraints = constraints

            let subscriptionsState = SubscriptionsState(
                provider: environment.extensions.subscriptionsProvider
            )
            self._subscriptionsState = StateObject(wrappedValue: subscriptionsState)
            self._state = StateObject(
                wrappedValue: parentState.with(subscriptionsState: subscriptionsState)
            )
        }

        var body: some View {
            thomasEnvironment.viewFactory.createView(self.info.properties.view, constraints: constraints)
                .constraints(constraints)
                .thomasCommon(self.info)
                .environmentObject(self.state)
                .onAppear {
                    // Safe to call on every appear: it does nothing while a stream is active.
                    subscriptionsState.load()
                }
        }
    }
}
