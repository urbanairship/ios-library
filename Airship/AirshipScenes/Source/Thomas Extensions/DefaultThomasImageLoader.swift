/* Copyright Airship and Contributors */

@_spi(AirshipInternal) public import AirshipSceneRenderer
@_spi(AirshipInternal) public import AirshipCore
public import Foundation

/// The image loader the SDK wires up by default — loads via the SDK's image loader and prefetches
/// into an asset cache. Owns the lifecycle of everything it prefetches, releasing it all in
/// `releaseAll()` (the environment calls this on dismiss).
@MainActor
final class DefaultThomasImageLoader: ThomasImageLoader {
    private static let assetCacheRootComponent: String = "com.airship.layout.assets"

    private let imageProvider: (any AirshipImageProvider)?
    private let imageLoader: AirshipImageLoader
    private let assetCacheManager: any AssetCacheManagerProtocol

    /// Maps a child-provider token to the asset-cache identifier backing it, so `releaseAll()` can
    /// tear down both.
    private var prefetchCacheIdentifiers: [String: String] = [:]

    /// Videos downloaded by `prefetchVideos`, keyed by their asset-cache identifier.
    private var videoCaches: [String: CachedAssetsVideoCache] = [:]

    init(
        imageProvider: (any AirshipImageProvider)? = nil,
        assetCacheManager: (any AssetCacheManagerProtocol)? = nil
    ) {
        self.imageProvider = imageProvider
        self.imageLoader = AirshipImageLoader(
            imageProvider: imageProvider,
            session: URLSession.airshipSecureSession
        )
        self.assetCacheManager = assetCacheManager ?? Self.makeAssetCacheManager()
    }

    private static func makeAssetCacheManager() -> any AssetCacheManagerProtocol {
        AssetCacheManager(
            assetFileManager: DefaultAssetFileManager(
                rootPathComponent: assetCacheRootComponent,
                rootLocation: .temporaryDirectory
            )
        )
    }

    func load(url: String) async throws -> AirshipImageData {
        try await imageLoader.load(url: url)
    }

    func prefetch(urls: [String]) async throws {
        guard let imageProvider, !urls.isEmpty else { return }

        let identifier = UUID().uuidString
        let cachedAssets: any AirshipCachedAssetsProtocol
        do {
            cachedAssets = try await assetCacheManager.cacheAssets(
                identifier: identifier,
                assets: urls
            )
        } catch {
            // A failed or cancelled prefetch can leave partial files behind
            await assetCacheManager.clearCache(identifier: identifier)
            throw error
        }

        let child = NonExtendableAssetCacheImageProvider { url in
            guard
                let url = cachedAssets.cachedURL(remoteURL: url),
                let data = FileManager.default.contents(atPath: url.path),
                let imageData = try? AirshipImageData(data: data)
            else {
                return nil
            }
            return imageData
        }

        guard let token = imageProvider.tryAddChild(child) else {
            await assetCacheManager.clearCache(identifier: identifier)
            return
        }

        prefetchCacheIdentifiers[token] = identifier
    }

    func prefetchVideos(urls: [String]) async {
        guard !urls.isEmpty else { return }

        let identifier = UUID().uuidString
        do {
            let cachedAssets = try await assetCacheManager.cacheAssets(
                identifier: identifier,
                assets: urls
            )
            videoCaches[identifier] = CachedAssetsVideoCache(assets: cachedAssets)
        } catch {
            // A failed or cancelled prefetch can leave partial files behind
            await assetCacheManager.clearCache(identifier: identifier)
            AirshipLogger.debug("Failed to cache video, it will stream instead: \(error)")
        }
    }

    func cachedVideoURL(remoteURL: URL) -> URL? {
        for cache in videoCaches.values {
            if let url = cache.cachedURL(remoteURL: remoteURL) {
                return url
            }
        }
        return nil
    }

    func releaseAll() {
        let outstanding = prefetchCacheIdentifiers
        prefetchCacheIdentifiers.removeAll()
        for (token, identifier) in outstanding {
            imageProvider?.removeChild(token: token)
            Task { await assetCacheManager.clearCache(identifier: identifier) }
        }

        let videoIdentifiers = videoCaches.keys
        videoCaches.removeAll()
        for identifier in videoIdentifiers {
            Task { await assetCacheManager.clearCache(identifier: identifier) }
        }
    }
}

/// Serves `video` media from files downloaded into an asset cache.
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public struct CachedAssetsVideoCache: ThomasVideoCache {
    let assets: any AirshipCachedAssetsProtocol

    public init(assets: any AirshipCachedAssetsProtocol) {
        self.assets = assets
    }

    public func cachedURL(remoteURL: URL) -> URL? {
        guard
            assets.isCached(remoteURL: remoteURL),
            let cachedURL = assets.cachedURL(remoteURL: remoteURL)
        else {
            return nil
        }

        // Cached files are named by a hash with no extension, and AVFoundation won't open a file
        // it can't identify by extension. Link to it under the remote URL's extension, next to the
        // cached file so it's cleared with the rest of the cached assets.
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
