/* Copyright Airship and Contributors */

#if !os(macOS) && !os(watchOS) && !os(tvOS)

import Foundation
import SwiftUI
import Testing
import UIKit

@_spi(AirshipInternal) import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

/// Renders a page background image in an auto-height modal capped by `max_height` and reads where it lands off the pixels.
@MainActor
@Suite("Capped background media rendering", .serialized, .keyboardNotificationIsolation)
struct CappedBackgroundMediaRenderingTest {

    /// Loads every URL as a portrait image, solid blue, taller than any cap these tests set.
    private struct PortraitImageLoader: ThomasImageLoader {
        static let size = CGSize(width: 400, height: 600)

        func load(url: String) async throws -> AirshipImageData {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
                UIColor.blue.setFill()
                context.fill(CGRect(origin: .zero, size: Self.size))
            }
            return try AirshipImageData(data: try #require(image.pngData()))
        }

        func prefetch(urls: [String]) async throws {}
        func releaseAll() {}
    }

    private static let size = CGSize(width: 400, height: 400)
    private static let windowOrigin = CGPoint(x: 0, y: 200)
    private static let insets = UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0)

    private static let white = (255, 255, 255)
    private static let blue = (0, 0, 255)
    private static let black = (0, 0, 0)
    private static let green = (0, 255, 0)

    private struct Snapshot {
        let pixels: [UInt8]
        let width: Int

        var height: Int { pixels.count / 4 / width }

        func isColor(_ x: Int, _ y: Int, _ color: (Int, Int, Int)) -> Bool {
            let offset = (y * width + x) * 4
            return abs(Int(pixels[offset]) - color.0) < 8
                && abs(Int(pixels[offset + 1]) - color.1) < 8
                && abs(Int(pixels[offset + 2]) - color.2) < 8
        }

        func rows(x: Int, _ color: (Int, Int, Int)) -> [Int] {
            (0..<height).filter { isColor(x, $0, color) }
        }

        func columns(y: Int, _ color: (Int, Int, Int)) -> [Int] {
            (0..<width).filter { isColor($0, y, color) }
        }
    }

    /// A green marker pinned to the page's top or bottom edge, standing in for the page's content.
    private static func marker(_ vertical: String) -> String {
        #"""
        {"position": {"horizontal": "center", "vertical": "\#(vertical)"},
         "size": {"width": 20, "height": 20},
         "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#00FF00", "alpha": 1}}}}
        """#
    }

    /// The content editor's page: a 100% × 100% background image behind markers at its top and bottom.
    private static func page(fit: String) -> String {
        #"""
        {"type": "pager_controller", "identifier": "pager_controller",
         "view": {"type": "linear_layout", "direction": "vertical", "items": [
          {"size": {"width": "100%", "height": "auto"},
           "view": {"type": "container", "items": [
            {"position": {"horizontal": "center", "vertical": "center"},
             "size": {"width": "100%", "height": "auto"},
             "view": {"type": "pager", "items": [
              {"identifier": "page", "view": {"type": "container", "items": [
               {"position": {"horizontal": "center", "vertical": "center"},
                "size": {"width": "100%", "height": "100%"},
                "view": {"type": "media", "media_type": "image", "media_fit": "\#(fit)", "url": "https://example.com/portrait.png"}},
               \#(marker("top")),
               \#(marker("bottom"))
              ]}}
             ]}}
           ]}}
         ]}}
        """#
    }

    /// Hosts a white, black-bordered modal, 90% wide and capped at half the safe area, and snapshots the window.
    private func modal(fit: String) async throws -> Snapshot {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(#"""
        {"version": 1,
         "presentation": {"type": "modal", "placement_selectors": [], "default_placement": {
           "ignore_safe_area": false,
           "size": {"width": "90%", "height": "auto", "max_height": "50%"},
           "position": {"horizontal": "center", "vertical": "center"},
           "background_color": {"default": {"type": "hex", "hex": "#FFFFFF", "alpha": 1}},
           "border": {"stroke_width": 2, "stroke_color": {"default": {"type": "hex", "hex": "#000000", "alpha": 1}}}}},
         "view": \#(Self.page(fit: fit))}
        """#.utf8))
        guard case .modal(let presentation) = layout.presentation else {
            Issue.record("expected a modal presentation")
            throw CancellationError()
        }

        let environment = ThomasEnvironment(
            delegate: TestThomasDelegate(),
            extensions: TestThomasExtensions(imageLoader: PortraitImageLoader())
        )
        let host = UIHostingController(rootView: ModalView(
            presentation: presentation,
            layout: layout,
            thomasEnvironment: environment,
            initialWindowSize: Self.size,
            onDismiss: {}
        ))
        host.additionalSafeAreaInsets = Self.insets
        let window = UIWindow(frame: CGRect(origin: Self.windowOrigin, size: Self.size))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.isHidden = false
        for _ in 0..<30 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
        window.isHidden = true
        window.rootViewController = nil
        return try Self.snapshot(of: try #require(image.cgImage))
    }

    private static func snapshot(of cgImage: CGImage) throws -> Snapshot {
        let width = Int(size.width)
        let height = Int(size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(origin: .zero, size: size))
            return true
        }
        try #require(drawn)
        return Snapshot(pixels: pixels, width: width)
    }

    /// The frame's border rows and columns: top, bottom, left, right.
    private static func frame(_ snapshot: Snapshot) throws -> (top: Int, bottom: Int, left: Int, right: Int) {
        let rows = snapshot.rows(x: 30, black)
        let top = try #require(rows.first)
        let bottom = try #require(rows.last)
        let columns = snapshot.columns(y: (top + bottom) / 2, black)
        return (top, bottom, try #require(columns.first), try #require(columns.last))
    }

    @Test("The frame is capped at max_height")
    func frameIsCapped() async throws {
        let snapshot = try await modal(fit: "center_inside")
        let frame = try Self.frame(snapshot)
        // Half the safe area, less nothing: the stroke sits inside the declared size.
        #expect(abs((frame.bottom - frame.top + 1) - 158) <= 2)
    }

    @Test("center_inside fits the whole image inside the capped frame, letterboxed")
    func centerInsideLetterboxes() async throws {
        let snapshot = try await modal(fit: "center_inside")
        let frame = try Self.frame(snapshot)
        let middle = (frame.top + frame.bottom) / 2
        #expect(snapshot.isColor(frame.left + 6, middle, Self.white))
        #expect(snapshot.isColor(frame.right - 6, middle, Self.white))
        // Whole means as tall as the frame's inside, so as wide as the image's aspect makes that.
        let inside = CGFloat(frame.bottom - frame.top - 3)
        let drawnWidth = CGFloat(snapshot.columns(y: middle, Self.blue).count)
        let expectedWidth = inside * PortraitImageLoader.size.width / PortraitImageLoader.size.height
        #expect(abs(drawnWidth - expectedWidth) <= 3)
    }

    @Test("The page's content stays inside the capped frame", arguments: ["center_inside", "center_crop", "fit_crop"])
    func contentStaysInsideFrame(fit: String) async throws {
        let snapshot = try await modal(fit: fit)
        let frame = try Self.frame(snapshot)
        let green = snapshot.rows(x: 200, Self.green)
        let first = try #require(green.first)
        let last = try #require(green.last)
        #expect(abs(first - (frame.top + 2)) <= 1)
        #expect(abs(last - (frame.bottom - 2)) <= 1)
    }

    @Test("A cropping fit fills the capped frame", arguments: ["center_crop", "fit_crop"])
    func cropFills(fit: String) async throws {
        let snapshot = try await modal(fit: fit)
        let frame = try Self.frame(snapshot)
        let middle = (frame.top + frame.bottom) / 2
        #expect(snapshot.isColor(frame.left + 6, middle, Self.blue))
        #expect(snapshot.isColor(frame.right - 6, middle, Self.blue))
    }
}

#endif
