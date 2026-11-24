/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
@_spi(AirshipInternal) import AirshipBasement
@_spi(AirshipInternal) import AirshipCore
@_spi(AirshipInternal) import AirshipScenes

final class AirshipLayoutDisplayAdapter: DisplayAdapter {

    private let message: InAppMessage
    private let priority: Int
    private let assets: any AirshipCachedAssetsProtocol
    private let actionRunner: (any InternalInAppActionRunner)?
    private let aiManager: (any AirshipAI.InternalManager)?
    private let networkChecker: any AirshipNetworkCheckerProtocol
    private let provider: @Sendable (URL) -> AirshipImageData?
    private let animationsEnabled: Bool
    private let randomSeed: String?

    @MainActor
    private var themeManager: InAppAutomationThemeManager {
        return Airship.inAppAutomation.inAppMessaging.themeManager
    }

    init(
        message: InAppMessage,
        priority: Int,
        assets: any AirshipCachedAssetsProtocol,
        actionRunner: (any InternalInAppActionRunner)? = nil,
        aiManager: (any AirshipAI.InternalManager)? = nil,
        networkChecker: any AirshipNetworkCheckerProtocol = AirshipNetworkChecker.shared,
        imageProviderOverride: (@Sendable (URL) -> AirshipImageData?)? = nil,
        animationsEnabled: Bool = true,
        randomSeed: String? = nil
    ) throws {
        self.message = message
        self.priority = priority
        self.assets = assets
        self.actionRunner = actionRunner
        self.aiManager = aiManager
        self.networkChecker = networkChecker
        self.animationsEnabled = animationsEnabled
        self.randomSeed = randomSeed

        if case .custom(_) = message.displayContent {
            throw AirshipErrors.error("Invalid adapter for layout type")
        }

        // Consulted only when the cached assets have no answer, so a real prefetched asset always wins.
        self.provider = { [assets, imageProviderOverride] url in
            if
                let cachedURL = assets.cachedURL(remoteURL: url),
                let data = FileManager.default.contents(atPath: cachedURL.path),
                let imageData = try? AirshipImageData(data: data)
            {
                return imageData
            }
            return imageProviderOverride?(url)
        }
    }

    var isReady: Bool {
        let urlInfos = message.urlInfos
        let needsNetwork = urlInfos.contains { info in
            switch(info) {
            case .web(url: _, requireNetwork: let requireNetwork):
                if (requireNetwork) {
                    return true
                }
            case .video(url: let url, requireNetwork: let requireNetwork, prefetch: let prefetch):
                if prefetch, let url = URL(string: url), assets.isCached(remoteURL: url) {
                    return false
                }
                if (requireNetwork) {
                    return true
                }
            case .image(url: let url, prefetch: let prefetch):
                // An image the layout opted out of caching loads from the network on display
                if !prefetch {
                    return true
                }
                if let url = URL(string: url), !assets.isCached(remoteURL: url) {
                    return true
                }
            @unknown default:
                return true
            }

            return false
        }

        return needsNetwork ? networkChecker.isConnected : true
    }

    func waitForReady() async {
        guard await !self.isReady else {
            return
        }

        for await isConnected in await networkChecker.connectionUpdates {
            if (isConnected) {
                return
            }
        }
    }

    func display(
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult {
        switch (message.displayContent) {
        case .banner(let banner):
            return try await displayBanner(
                banner,
                displayTarget: displayTarget,
                analytics: analytics
            )
        case .modal(let modal):
            return try await displayModal(
                modal,
                displayTarget: displayTarget,
                analytics: analytics
            )
        case .fullscreen(let fullscreen):
            return try await displayFullscreen(
                fullscreen,
                displayTarget: displayTarget,
                analytics: analytics
            )
        case .html(let html):
            return try await displayHTML(
                html,
                displayTarget: displayTarget,
                analytics: analytics
            )
        case .airshipLayout(let layout):
            return try await displayThomasLayout(
                layout,
                displayTarget: displayTarget,
                analytics: analytics
            )
        case .custom(_), .airshipLayoutIntermediate(_):
            // These should never reach the display adapter.
            // custom: constructor throws. airshipLayoutIntermediate: resolved to airshipLayout during prepare.
            return .finished
        }
    }

    @MainActor
    private func makeInAppExtensions() -> InAppMessageExtensions {
#if !os(tvOS)
        InAppMessageExtensions(
            nativeBridgeExtension: InAppMessageNativeBridgeExtension(
                message: message
            ),
            imageProvider: ExtendableAssetCacheImageProvider(parent: self.provider),
            actionRunner: actionRunner
        )
#else
        InAppMessageExtensions(
            imageProvider: ExtendableAssetCacheImageProvider(parent: self.provider),
            actionRunner: actionRunner
        )
#endif
    }

    @MainActor
    private func displayBanner(
        _ banner: InAppMessageDisplayContent.Banner,
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult {
        return try await withCheckedThrowingContinuation { continuation in
            let displayable = displayTarget.prepareDisplay(for: .banner)

            let dismissViewController = {
                displayable.dismiss()
            }

            let listener = InAppMessageDisplayListener(
                analytics: analytics
            ) { result in
                // Dismiss the In app message banner view controller
                continuation.resume(returning: result)
            }

            let theme = self.themeManager.makeBannerTheme(message: self.message)

            let environment = InAppMessageEnvironment(
                delegate: listener,
                extensions: makeInAppExtensions()
            )

            do {
                try displayable.display { windowInfo in
                    let bannerConstraints = InAppMessageBannerConstraints(
                        size: windowInfo.size
                    )

                    let rootView = InAppMessageBannerView(
                        environment: environment,
                        displayContent: banner,
                        bannerConstraints: bannerConstraints,
                        theme: theme,
                        onDismiss: dismissViewController
                    )

                    return InAppMessageBannerViewController(
                        rootView: rootView,
                        placement: banner.placement,
                        bannerConstraints: bannerConstraints
                    )
                }
            } catch {
                continuation.resume(
                    throwing: AirshipErrors.error("Failed to find window to display in-app banner \(error)")
                )
            }
        }
    }

    @MainActor
    private func displayModal(
        _ modal: InAppMessageDisplayContent.Modal,
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult {
        return try await withCheckedThrowingContinuation { continuation in
            let displayable = displayTarget.prepareDisplay(for: .modal)

            let listener = InAppMessageDisplayListener(
                analytics: analytics
            ) { result in
                displayable.dismiss()
                continuation.resume(returning: result)
            }

            let theme = self.themeManager.makeModalTheme(message: self.message)

            let environment = InAppMessageEnvironment(
                delegate: listener,
                extensions: makeInAppExtensions()
            )

            let rootView = InAppMessageRootView(inAppMessageEnvironment: environment) {
                InAppMessageModalView(displayContent: modal, theme: theme)
            }

            do {
                try displayable.display { _ in
                    let viewController = InAppMessageHostingController(rootView: rootView)
#if !os(macOS)
                    viewController.modalPresentationStyle = UIModalPresentationStyle.fullScreen
#endif
                    return viewController
                }
            } catch {
                continuation.resume(
                    throwing: AirshipErrors.error("Failed to find window to display in-app banner \(error)")
                )
            }
        }
    }

    @MainActor
    private func displayFullscreen(
        _ fullscreen: InAppMessageDisplayContent.Fullscreen,
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult {
        return try await withCheckedThrowingContinuation { continuation in
            let displayable = displayTarget.prepareDisplay(for: .modal)

            let listener = InAppMessageDisplayListener(
                analytics: analytics
            ) { result in
                displayable.dismiss()
                continuation.resume(returning: result)
            }

            let theme = self.themeManager.makeFullscreenTheme(message: self.message)

            let environment = InAppMessageEnvironment(
                delegate: listener,
                extensions: makeInAppExtensions()
            )

            let rootView = InAppMessageRootView(inAppMessageEnvironment: environment) {
                FullscreenView(displayContent: fullscreen, theme: theme)
            }

            do {
                try displayable.display { _ in
                    let viewController = InAppMessageHostingController(rootView: rootView)
#if !os(macOS)
                    viewController.modalPresentationStyle = UIModalPresentationStyle.fullScreen
#endif
                    return viewController
                }
            } catch {
                continuation.resume(
                    throwing: AirshipErrors.error("Failed to find window to display in-app banner \(error)")
                )
            }
        }
    }

    @MainActor
    private func displayHTML(
        _ html: InAppMessageDisplayContent.HTML,
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult {
#if !os(tvOS)
        return try await withCheckedThrowingContinuation { continuation in
            let displayable = displayTarget.prepareDisplay(for: .modal)

            let listener = InAppMessageDisplayListener(
                analytics: analytics
            ) { result in
                displayable.dismiss()
                continuation.resume(returning: result)
            }

            let theme = self.themeManager.makeHTMLTheme(message: self.message)

            let environment = InAppMessageEnvironment(
                delegate: listener,
                extensions: makeInAppExtensions()
            )

            let rootView = InAppMessageRootView(inAppMessageEnvironment: environment) {
                HTMLView(displayContent: html, theme: theme)
            }

            do {
                try displayable.display { _ in
                    let viewController = InAppMessageHostingController(rootView: rootView)
#if !os(macOS)
                    viewController.modalPresentationStyle = UIModalPresentationStyle.fullScreen
#endif
                    return viewController
                }
            } catch {
                continuation.resume(
                    throwing: AirshipErrors.error("Failed to find window to display in-app banner \(error)")
                )
            }
        }
#else
        return .cancel
#endif
    }

    @MainActor
    private func displayThomasLayout(
        _ layout: AirshipLayout,
        displayTarget: AirshipDisplayTarget,
        analytics: any InAppMessageAnalyticsProtocol
    ) async throws -> DisplayResult {
        return try await withCheckedThrowingContinuation { continuation in
            let imageProvider = ExtendableAssetCacheImageProvider(parent: self.provider)
#if !os(tvOS) && !os(watchOS)
            let extensions = DefaultThomasExtensions(
                imageProvider: imageProvider,
                videoCache: CachedAssetsVideoCache(assets: assets),
                actionRunner: actionRunner,
                nativeBridgeExtension: InAppMessageNativeBridgeExtension(message: message),
                aiManager: aiManager,
                animationsEnabled: animationsEnabled,
                randomSeed: randomSeed
            )
#else
            let extensions = DefaultThomasExtensions(
                imageProvider: imageProvider,
                videoCache: CachedAssetsVideoCache(assets: assets),
                actionRunner: actionRunner,
                aiManager: aiManager,
                animationsEnabled: animationsEnabled,
                randomSeed: randomSeed
            )
#endif
            let listener = ThomasDisplayListener(
                analytics: analytics
            ) { result in
                continuation.resume(returning: result.automationDisplayResult)
            }

            do {
                try Thomas.display(
                    layout: layout,
                    displayTarget: displayTarget,
                    delegate: listener,
                    extensions: extensions,
                    extras: message.extras,
                    priority: priority
                )
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

extension ThomasDisplayListener.DisplayResult {
    fileprivate var automationDisplayResult: DisplayResult {
        return switch self {
            case .finished: .finished
            case .cancel: .cancel
            @unknown default: .finished
        }
    }
}

/// Serves `video` media from the files the preparer downloaded into the message's asset cache.
struct CachedAssetsVideoCache: ThomasVideoCache {
    let assets: any AirshipCachedAssetsProtocol

    func cachedURL(remoteURL: URL) -> URL? {
        guard
            assets.isCached(remoteURL: remoteURL),
            let cachedURL = assets.cachedURL(remoteURL: remoteURL)
        else {
            return nil
        }

        // Cached files are named by a hash with no extension, and AVFoundation won't open a file
        // it can't identify by extension. Link to it under the remote URL's extension, next to the
        // cached file so it's cleared with the rest of the message's assets.
        let fileExtension = remoteURL.pathExtension.isEmpty ? "mp4" : remoteURL.pathExtension
        let playableURL = cachedURL.appendingPathExtension(fileExtension)
        if !FileManager.default.fileExists(atPath: playableURL.path) {
            do {
                try FileManager.default.createSymbolicLink(at: playableURL, withDestinationURL: cachedURL)
            } catch {
                AirshipLogger.debug("Unable to link cached video \(remoteURL), streaming instead: \(error)")
                return nil
            }
        }
        return playableURL
    }
}
