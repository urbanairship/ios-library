/* Copyright Airship and Contributors */

public import Foundation
@_spi(AirshipInternal) public import AirshipBasement

/// Loads and prefetches images for a Thomas layout. Host-provided so the renderer doesn't reach
/// into a particular image cache; the loader owns the lifecycle of anything it prefetches and
/// releases it all when the owning environment asks it to (on dismiss).
/// - Note: For internal use only. :nodoc:
@_spi(AirshipInternal)
public protocol ThomasImageLoader: Sendable {
    /// Loads the image at the given URL (from cache if available).
    @MainActor
    func load(url: String) async throws -> AirshipImageData

    /// Prefetches the given image assets so subsequent `load` calls resolve from cache. The loader
    /// tracks whatever it prefetched internally; callers never see a token.
    @MainActor
    func prefetch(urls: [String]) async throws

    /// Releases every asset the loader has prefetched. Called by the environment on dismiss.
    @MainActor
    func releaseAll()

    /// Downloads `video` files ahead of display. Best effort: a video that fails to download
    /// streams instead. Released with everything else in `releaseAll()`.
    @MainActor
    func prefetchVideos(urls: [String]) async

    /// Returns a file URL AVFoundation can play for a video `prefetchVideos` downloaded, or `nil`.
    @MainActor
    func cachedVideoURL(remoteURL: URL) -> URL?
}

@_spi(AirshipInternal)
extension ThomasImageLoader {
    @MainActor
    public func prefetchVideos(urls: [String]) async {}

    @MainActor
    public func cachedVideoURL(remoteURL: URL) -> URL? { nil }
}
