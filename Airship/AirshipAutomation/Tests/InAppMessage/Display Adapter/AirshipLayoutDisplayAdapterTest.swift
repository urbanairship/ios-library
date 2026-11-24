/* Copyright Airship and Contributors */

import Testing
import Foundation
@testable @_spi(AirshipInternal) import AirshipAutomation
@testable @_spi(AirshipInternal) import AirshipCore
@_spi(AirshipInternal) import AirshipScenes

struct AirshipLayoutDisplayAdapterTest {

    private let networkChecker: TestNetworkChecker = TestNetworkChecker()
    private let assets: TestCachedAssets = TestCachedAssets()

    @Test
    func testIsReadyNoAssets() async throws {
        let message = InAppMessage(
            name: "no assets", 
            displayContent: .banner(.init())
        )
        #expect(message.urlInfos.isEmpty)

        let adapter = try makeAdapter(message)

        await networkChecker.setConnected(false)
        let isReady = await adapter.isReady
        #expect(isReady)
    }

    @Test
    func testIsReadyImageAsset() async throws {
        let message = InAppMessage(
            name: "image assets",
            displayContent: .banner(
                .init(media: .init(url: "some-url", type: .image))
            )
        )

        let adapter = try makeAdapter(message)

        await networkChecker.setConnected(false)
        var isReady = await adapter.isReady
        #expect(!(isReady))

        self.assets.cached.append(URL(string: "some-url")!)
        isReady = await adapter.isReady
        #expect(isReady)

        self.assets.cached.removeAll()
        isReady = await adapter.isReady
        #expect(!(isReady))

        await networkChecker.setConnected(true)
        isReady = await adapter.isReady
        #expect(isReady)
    }

    @Test
    func testIsReadyVideoAsset() async throws {
        let message = InAppMessage(
            name: "video assets",
            displayContent: .banner(
                .init(media: .init(url: "some-url", type: .video))
            )
        )

        let adapter = try makeAdapter(message)

        // Caching is not checked for videos
        self.assets.cached.append(URL(string: "some-url")!)

        await networkChecker.setConnected(false)
        var isReady = await adapter.isReady
        #expect(!(isReady))

        await networkChecker.setConnected(true)
        isReady = await adapter.isReady
        #expect(isReady)
    }

    @Test
    func testIsReadySceneVideoAsset() async throws {
        let message = InAppMessage(
            name: "scene video",
            displayContent: .airshipLayout(try Self.layout(mediaType: "video", prefetch: true))
        )

        let adapter = try makeAdapter(message)

        await networkChecker.setConnected(false)
        var isReady = await adapter.isReady
        #expect(!(isReady))

        self.assets.cached.append(URL(string: "https://example.com/video.mp4")!)
        isReady = await adapter.isReady
        #expect(isReady)
    }

    @Test
    func testIsReadySceneMediaNotPrefetched() async throws {
        for (mediaType, prefetch) in [("video", nil), ("image", false)] as [(String, Bool?)] {
            let message = InAppMessage(
                name: "scene media",
                displayContent: .airshipLayout(try Self.layout(mediaType: mediaType, prefetch: prefetch))
            )

            let adapter = try makeAdapter(message)

            // Media the layout doesn't prefetch loads on display, so it needs the network
            self.assets.cached = [URL(string: "https://example.com/video.mp4")!]

            await networkChecker.setConnected(false)
            var isReady = await adapter.isReady
            #expect(!(isReady))

            await networkChecker.setConnected(true)
            isReady = await adapter.isReady
            #expect(isReady)
        }
    }

    @Test
    func testIsReadySceneYouTubeAsset() async throws {
        let message = InAppMessage(
            name: "scene youtube",
            displayContent: .airshipLayout(try Self.layout(mediaType: "youtube"))
        )

        let adapter = try makeAdapter(message)

        // A YouTube embed is never prefetched, so it always needs the network
        self.assets.cached.append(URL(string: "https://example.com/video.mp4")!)

        await networkChecker.setConnected(false)
        var isReady = await adapter.isReady
        #expect(!(isReady))

        await networkChecker.setConnected(true)
        isReady = await adapter.isReady
        #expect(isReady)
    }

    @Test
    func testVideoCacheLinksCachedFileUnderRemoteExtension() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let assets = AirshipCachedAssets(directory: directory)
        let videoCache = CachedAssetsVideoCache(assets: assets)

        let remote = URL(string: "https://example.com/clip.m4v")!
        #expect(videoCache.cachedURL(remoteURL: remote) == nil)

        let cached = try #require(assets.cachedURL(remoteURL: remote))
        try Data("video".utf8).write(to: cached)

        let playable = try #require(videoCache.cachedURL(remoteURL: remote))
        #expect(playable.pathExtension == "m4v")
        #expect(playable.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
        #expect(try Data(contentsOf: playable) == Data("video".utf8))

        // A second display reuses the existing link
        #expect(videoCache.cachedURL(remoteURL: remote) == playable)

        // A URL without an extension plays as MP4
        let noExtension = URL(string: "https://example.com/video")!
        try Data("video".utf8).write(to: try #require(assets.cachedURL(remoteURL: noExtension)))
        #expect(videoCache.cachedURL(remoteURL: noExtension)?.pathExtension == "mp4")
    }

    @Test
    func testIsReadyHTMLAsset() async throws {
        let message = InAppMessage(
            name: "video assets",
            displayContent: .html(
                .init(url: "some-url")
            )
        )

        let adapter = try makeAdapter(message)

        // Caching is not checked for html
        self.assets.cached.append(URL(string: "some-url")!)

        await networkChecker.setConnected(false)
        var isReady = await adapter.isReady
        #expect(!(isReady))

        await networkChecker.setConnected(true)
        isReady = await adapter.isReady
        #expect(isReady)
    }

    @Test
    func testWaitForReadyNetwork() async throws {
        let message = InAppMessage(
            name: "video assets",
            displayContent: .html(
                .init(url: "some-url")
            )
        )
        let adapter = try makeAdapter(message)

        await confirmation { isReady in
            let task = Task {
                await adapter.waitForReady()
                isReady()
            }

            Task { [networkChecker] in
                await networkChecker.setConnected(true)
            }

            await task.value
        }
    }

    private static func layout(mediaType: String, prefetch: Bool? = nil) throws -> AirshipLayout {
        let flag = prefetch.map { #", "prefetch": \#($0)"# } ?? ""
        let json = """
        {
          "version": 1,
          "presentation": {
            "type": "modal",
            "default_placement": {
              "size": { "width": "100%", "height": "100%" }
            }
          },
          "view": {
            "type": "media",
            "media_type": "\(mediaType)",
            "media_fit": "center_inside",
            "url": "https://example.com/video.mp4"\(flag)
          }
        }
        """
        return try JSONDecoder().decode(AirshipLayout.self, from: json.data(using: .utf8)!)
    }

    private func makeAdapter(
        _ message: InAppMessage
    ) throws -> AirshipLayoutDisplayAdapter  {
        return try AirshipLayoutDisplayAdapter(
            message: message,
            priority: 0,
            assets: self.assets,
            networkChecker: self.networkChecker
        )
    }
}
