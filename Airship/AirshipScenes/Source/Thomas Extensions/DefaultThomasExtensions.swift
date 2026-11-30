/* Copyright Airship and Contributors */

@_spi(AirshipInternal) public import AirshipSceneRenderer
@_spi(AirshipInternal) public import AirshipCore
public import AirshipBasement


/// The Thomas extensions the SDK wires up by default — currently the async-view resolver backed
/// by the real request session. Hosts pass this into the renderer so async views resolve for real.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
@MainActor
public struct DefaultThomasExtensions: ThomasExtensions {
    public let asyncViewResolver: (any AsyncViewResolver) = DefaultAsyncViewResolver()
    public let webViewChallengeResolver: (any AirshipWebViewChallengeResolver) = DefaultWebViewChallengeResolver()
    public let localizer: (any ThomasLocalizer) = DefaultThomasLocalizer()
    public let audienceEditor: (any ThomasAudienceEditor) = DefaultThomasAudienceEditor()
    public let subscriptionsProvider: (any SubscriptionsProvider) = DefaultSubscriptionsProvider()
    public let imageLoader: any ThomasImageLoader
    public let videoCache: (any ThomasVideoCache)?
    public let actionRunner: any ThomasActionRunner
    public let aiInferenceExecutor: (any SceneAIExecutor)?
    public let animationsEnabled: Bool
    public let randomSeed: String?
    public var inputValidator: (any AirshipInputValidation.Validator)? {
        Airship.isFlying ? Airship.inputValidator : nil
    }

#if !os(tvOS) && !os(watchOS)
    public let webViewFactory: any ThomasWebViewFactory

    @_spi(AirshipInternal)
    public init(
        imageProvider: (any AirshipImageProvider)? = nil,
        assetCacheManager: (any AssetCacheManagerProtocol)? = nil,
        videoCache: (any ThomasVideoCache)? = nil,
        actionRunner: (any ThomasActionRunner)? = nil,
        nativeBridgeExtension: (any NativeBridgeExtensionDelegate)? = nil,
        aiManager: (any AirshipAI.InternalManager)? = nil,
        animationsEnabled: Bool = true,
        randomSeed: String? = nil
    ) {
        let actionRunner = actionRunner ?? DefaultThomasActionRunner()
        self.imageLoader = DefaultThomasImageLoader(
            imageProvider: imageProvider,
            assetCacheManager: assetCacheManager
        )
        self.videoCache = videoCache
        self.actionRunner = actionRunner
        self.webViewFactory = DefaultThomasWebViewFactory(
            actionRunner: actionRunner,
            nativeBridgeExtension: nativeBridgeExtension
        )
        self.aiInferenceExecutor = aiManager.map {
            DefaultSceneAIExecutor(aiManager: $0)
        }
        self.animationsEnabled = animationsEnabled
        self.randomSeed = randomSeed
    }
#else
    @_spi(AirshipInternal)
    public init(
        imageProvider: (any AirshipImageProvider)? = nil,
        assetCacheManager: (any AssetCacheManagerProtocol)? = nil,
        videoCache: (any ThomasVideoCache)? = nil,
        actionRunner: (any ThomasActionRunner)? = nil,
        aiManager: (any AirshipAI.InternalManager)? = nil,
        animationsEnabled: Bool = true,
        randomSeed: String? = nil
    ) {
        self.imageLoader = DefaultThomasImageLoader(
            imageProvider: imageProvider,
            assetCacheManager: assetCacheManager
        )
        self.videoCache = videoCache
        self.actionRunner = actionRunner ?? DefaultThomasActionRunner()
        self.aiInferenceExecutor = aiManager.map {
            DefaultSceneAIExecutor(aiManager: $0)
        }
        self.animationsEnabled = animationsEnabled
        self.randomSeed = randomSeed
    }
#endif
}
