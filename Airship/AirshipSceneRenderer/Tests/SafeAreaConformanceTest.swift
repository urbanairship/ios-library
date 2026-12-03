/* Copyright Airship and Contributors */

#if !os(macOS) && !os(watchOS) && !os(tvOS)

import Foundation
import SwiftUI
import Testing
import UIKit

@_spi(AirshipInternal) import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

/// Places modals, banners and container items under fixed safe-area insets and checks them against the safe-area conformance cases shared with Android and web.
///
/// A placement's content is a green container holding a 10pt red probe at its top start and a 10pt blue probe at
/// its bottom end. The probes set no `safe_area_insets`, so they respect what the placement hands down: the green,
/// red and blue pixels together are the placement's frame, and the probes' distance from its edges is what it handed down.
@MainActor
@Suite("Safe area conformance", .serialized, .keyboardNotificationIsolation)
struct SafeAreaConformanceTest {

    // MARK: Fixtures

    /// A window size and the safe-area insets it reports.
    struct Fixture: Sendable {
        let size: CGSize
        let insets: UIEdgeInsets

        static let portrait = Fixture(
            size: CGSize(width: 400, height: 800),
            insets: UIEdgeInsets(top: 50, left: 20, bottom: 34, right: 10)
        )

        static let landscape = Fixture(
            size: CGSize(width: 800, height: 400),
            insets: UIEdgeInsets(top: 0, left: 48, bottom: 21, right: 0)
        )

        /// Returns a software keyboard's frame, docked to the window's bottom edge.
        ///
        /// - Parameter height: The keyboard's height.
        /// - Returns: The keyboard's frame, in window coordinates.
        func keyboard(height: CGFloat) -> CGRect {
            CGRect(x: 0, y: size.height - height, width: size.width, height: height)
        }

        /// A keyboard that has slid off the bottom of the window.
        var hiddenKeyboard: CGRect {
            CGRect(x: 0, y: size.height, width: size.width, height: 300)
        }
    }

    /// A rect in window points.
    struct Rect: Equatable, Sendable, CustomStringConvertible {
        let x: Int
        let y: Int
        let width: Int
        let height: Int

        init(_ x: Int, _ y: Int, _ width: Int, _ height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        var maxX: Int { x + width }
        var maxY: Int { y + height }

        /// Returns whether `other` lies wholly inside this rect.
        ///
        /// - Parameter other: The rect to test.
        /// - Returns: `true` when every edge of `other` is on or inside this rect's.
        func contains(_ other: Rect) -> Bool {
            other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
        }

        var description: String { "(\(x), \(y), \(width), \(height))" }
    }

    /// Insets in physical terms: `left` is the left edge whatever the layout direction.
    struct Insets: Equatable, Sendable, CustomStringConvertible {
        let left: Int
        let top: Int
        let right: Int
        let bottom: Int

        init(_ left: Int, _ top: Int, _ right: Int, _ bottom: Int) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }

        static let zero = Insets(0, 0, 0, 0)

        var description: String { "(\(left), \(top), \(right), \(bottom))" }
    }

    /// A placement's frame and the insets it handed its content.
    struct Placed: Equatable, Sendable, CustomStringConvertible {
        let frame: Rect?
        let handed: Insets?

        var description: String {
            "frame \(frame.map(String.init(describing:)) ?? "none") handed \(handed.map(String.init(describing:)) ?? "none")"
        }
    }

    // MARK: Pixels

    private struct RGB {
        let red: Int
        let green: Int
        let blue: Int

        static let red = RGB(red: 255, green: 0, blue: 0)
        static let green = RGB(red: 0, green: 255, blue: 0)
        static let blue = RGB(red: 0, green: 0, blue: 255)
    }

    private struct Pixels {
        let bytes: [UInt8]
        let width: Int
        let height: Int

        /// Returns whether a pixel is within a small tolerance of `color`.
        ///
        /// - Parameters:
        ///   - x: The pixel's column.
        ///   - y: The pixel's row.
        ///   - color: The color to match.
        /// - Returns: `true` when each channel is within 8 of `color`'s.
        func isColor(_ x: Int, _ y: Int, _ color: RGB) -> Bool {
            let offset = (y * width + x) * 4
            return abs(Int(bytes[offset]) - color.red) < 8
                && abs(Int(bytes[offset + 1]) - color.green) < 8
                && abs(Int(bytes[offset + 2]) - color.blue) < 8
        }

        /// Returns the smallest rect holding every pixel that is one of `colors`.
        ///
        /// - Parameter colors: The colors to look for.
        /// - Returns: The rect, or nil when no pixel matches.
        func bounds(of colors: [RGB]) -> Rect? {
            var minX = width, minY = height, maxX = -1, maxY = -1
            for y in 0..<height {
                for x in 0..<width where colors.contains(where: { isColor(x, y, $0) }) {
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
            return maxX < 0 ? nil : Rect(minX, minY, maxX - minX + 1, maxY - minY + 1)
        }

        /// The placement's frame and handed insets, read off the probed content.
        var placed: Placed {
            let frame = bounds(of: [.green, .red, .blue])
            let probes = bounds(of: [.red, .blue])
            let handed = frame.flatMap { frame in
                probes.map { Insets($0.x - frame.x, $0.y - frame.y, frame.maxX - $0.maxX, frame.maxY - $0.maxY) }
            }
            return Placed(frame: frame, handed: handed)
        }
    }

    /// Renders a window at 1x into RGBA pixels.
    ///
    /// - Parameter window: The window to render.
    /// - Returns: The window's pixels, one per point.
    private static func render(_ window: UIWindow) throws -> Pixels {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
        let cgImage = try #require(image.cgImage)
        let width = Int(window.bounds.width)
        let height = Int(window.bounds.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cgImage, in: CGRect(origin: .zero, size: window.bounds.size))
            return true
        }
        try #require(drawn)
        return Pixels(bytes: bytes, width: width, height: height)
    }

    /// Lays out a window repeatedly, pausing between passes, so SwiftUI's deferred updates land.
    ///
    /// - Parameters:
    ///   - window: The window to lay out.
    ///   - passes: How many layout passes to run, 30ms apart.
    private static func settle(_ window: UIWindow, passes: Int = 15) async throws {
        for _ in 0..<passes {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    /// A window whose safe area is set by the test rather than by the simulator's screen.
    private final class FixedInsetsWindow: UIWindow {
        var fixedInsets: UIEdgeInsets = .zero {
            didSet { safeAreaInsetsDidChange() }
        }
        override var safeAreaInsets: UIEdgeInsets { fixedInsets }
    }

    /// Returns a window of `fixture`'s size that reports `fixture`'s insets.
    ///
    /// - Parameter fixture: The window's size and insets.
    /// - Returns: The window, hidden and without a root view controller.
    private static func window(_ fixture: Fixture) -> FixedInsetsWindow {
        let window = FixedInsetsWindow(frame: CGRect(origin: .zero, size: fixture.size))
        window.fixedInsets = fixture.insets
        return window
    }

    // MARK: Content

    /// Returns a `background_color` member for an opaque hex color.
    ///
    /// - Parameter hex: The color, as `#RRGGBB`.
    /// - Returns: The member, as JSON.
    nonisolated private static func fill(_ hex: String) -> String {
        #""background_color": {"default": {"type": "hex", "hex": "\#(hex)", "alpha": 1}}"#
    }

    nonisolated private static let fullItem = #"""
    {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "100%"},
     "view": {"type": "empty_view"}}
    """#

    /// Returns a green container holding `item` and the two probes.
    ///
    /// - Parameter item: The container's first item, as JSON.
    /// - Returns: The container view, as JSON.
    nonisolated private static func probed(_ item: String = fullItem) -> String {
        #"""
        {"type": "container", \#(fill("#00FF00")), "items": [
          \#(item),
          {"position": {"horizontal": "start", "vertical": "top"}, "size": {"width": 10, "height": 10},
           "view": {"type": "empty_view", \#(fill("#FF0000"))}},
          {"position": {"horizontal": "end", "vertical": "bottom"}, "size": {"width": 10, "height": 10},
           "view": {"type": "empty_view", \#(fill("#0000FF"))}}
        ]}
        """#
    }

    nonisolated private static let full = #""size": {"width": "100%", "height": "100%"}"#
    nonisolated private static let inWindow = #""size_relative_to": {"type": "window"}"#
    nonisolated private static let inSafeArea = #""size_relative_to": {"type": "safe_area"}"#
    nonisolated private static let auto = #""safe_area_insets": {"type": "auto"}"#
    /// A modal filling the window that hands its content no insets, so only sizes and margins place it.
    nonisolated private static let bare = "\(full), \(inWindow), \(all("ignore"))"

    /// Returns a `safe_area_insets` member that applies one mode to every edge.
    ///
    /// - Parameter mode: `respect`, `cascade` or `ignore`.
    /// - Returns: The member, as JSON.
    nonisolated private static func all(_ mode: String) -> String {
        #""safe_area_insets": {"type": "all", "mode": "\#(mode)"}"#
    }

    /// Returns a `size` member.
    ///
    /// - Parameters:
    ///   - width: The width, as JSON: a quoted percentage or `"auto"`, or a bare number of points.
    ///   - height: The height, in the same form.
    /// - Returns: The member, as JSON.
    nonisolated private static func size(_ width: String, _ height: String) -> String {
        #""size": {"width": \#(width), "height": \#(height)}"#
    }

    /// Returns a `position` member.
    ///
    /// - Parameters:
    ///   - horizontal: `start`, `center` or `end`.
    ///   - vertical: `top`, `center` or `bottom`.
    /// - Returns: The member, as JSON.
    nonisolated private static func position(_ horizontal: String, _ vertical: String) -> String {
        #""position": {"horizontal": "\#(horizontal)", "vertical": "\#(vertical)"}"#
    }

    // MARK: Modals

    /// Shows a modal in `fixture`'s window and returns the window's pixels.
    ///
    /// - Parameters:
    ///   - placement: The default placement's members, as JSON.
    ///   - view: The layout's root view, as JSON.
    ///   - fixture: The window's size and insets.
    /// - Returns: The window's pixels once the modal has settled.
    private func showModal(_ placement: String, view: String, fixture: Fixture) async throws -> Pixels {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(#"""
        {"version": 1, "presentation": {"type": "modal", "default_placement": {\#(placement)}}, "view": \#(view)}
        """#.utf8))
        return try await showModal(layout, fixture: fixture)
    }

    /// Shows a modal layout in `fixture`'s window and returns the window's pixels.
    ///
    /// - Parameters:
    ///   - layout: A layout with a modal presentation.
    ///   - fixture: The window's size and insets.
    /// - Returns: The window's pixels once the modal has settled.
    private func showModal(_ layout: AirshipLayout, fixture: Fixture) async throws -> Pixels {
        guard case .modal(let presentation) = layout.presentation else {
            Issue.record("expected a modal presentation")
            throw CancellationError()
        }
        let host = UIHostingController(rootView: ModalView(
            presentation: presentation,
            layout: layout,
            thomasEnvironment: ThomasEnvironment(delegate: TestThomasDelegate(), extensions: TestThomasExtensions()),
            initialWindowSize: fixture.size,
            onDismiss: {}
        ))
        let window = Self.window(fixture)
        window.rootViewController = host
        window.isHidden = false
        try await Self.settle(window)

        #expect(host.view.safeAreaInsets == fixture.insets, "the modal must see the fixture's insets and no others")
        let pixels = try Self.render(window)
        window.isHidden = true
        window.rootViewController = nil
        return pixels
    }

    struct ModalCase: Sendable, CustomTestStringConvertible {
        let id: String
        let placement: String
        var view: String = SafeAreaConformanceTest.probed()
        var fixture: Fixture = .portrait
        let frame: Rect
        let handed: Insets

        var testDescription: String { id }
    }

    nonisolated static let modalCases: [ModalCase] = [
        ModalCase(id: "M1", placement: #"\#(full), "ignore_safe_area": false"#, frame: Rect(20, 50, 370, 716), handed: .zero),
        ModalCase(id: "M2", placement: #"\#(full), "ignore_safe_area": true"#, frame: Rect(0, 0, 400, 800), handed: Insets(20, 50, 10, 34)),
        ModalCase(id: "M3", placement: "\(full), \(inWindow), \(auto)", frame: Rect(0, 0, 400, 800), handed: Insets(20, 50, 10, 34)),
        ModalCase(id: "M4", placement: #"\#(size(#""80%""#, #""50%""#)), \#(inWindow), \#(auto)"#, frame: Rect(40, 200, 320, 400), handed: .zero),
        ModalCase(id: "M5", placement: #"\#(size(#""90%""#, #""90%""#)), \#(inWindow), \#(all("respect"))"#, frame: Rect(20, 50, 360, 710), handed: .zero),
        ModalCase(
            id: "M6",
            placement: #"\#(full), \#(inWindow), "safe_area_insets": {"type": "per_edge", "top": "cascade", "bottom": "respect", "start": "ignore", "end": "respect"}"#,
            frame: Rect(0, 0, 390, 766),
            handed: Insets(0, 50, 0, 0)
        ),
        ModalCase(id: "M7", placement: #"\#(size(#""80%""#, #""50%""#)), \#(inWindow), \#(all("cascade"))"#, frame: Rect(40, 200, 320, 400), handed: Insets(20, 50, 10, 34)),
        ModalCase(id: "M8", placement: "\(full), \(inSafeArea), \(all("cascade"))", frame: Rect(20, 50, 370, 716), handed: .zero),
        ModalCase(id: "M9", placement: #"\#(full), \#(inWindow), \#(auto), "margin": {"top": 10}"#, frame: Rect(0, 10, 400, 790), handed: Insets(20, 40, 10, 34)),
        ModalCase(
            id: "M10",
            placement: #""size": {"width": "80%", "height": "10%", "min_height": "100%"}, \#(inWindow), \#(all("respect"))"#,
            frame: Rect(40, 50, 320, 716),
            handed: .zero
        ),
        ModalCase(
            id: "M11",
            placement: #"\#(size(#""100%""#, #""auto""#)), \#(position("center", "bottom")), \#(inWindow), \#(auto)"#,
            view: probed(#"""
            {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": 200},
             "safe_area_insets": {"type": "all", "mode": "ignore"}, "view": {"type": "empty_view"}}
            """#),
            frame: Rect(0, 600, 400, 200),
            handed: Insets(20, 0, 10, 34)
        ),
        ModalCase(
            id: "M13",
            placement: #"\#(size(#""80%""#, "200")), \#(inWindow), \#(all("ignore")), \#(startMargin)"#,
            frame: Rect(70, 300, 290, 200),
            handed: .zero
        ),
        ModalCase(
            id: "M14",
            placement: #""size": {"width": "100%", "height": "10%", "min_height": "50%"}, \#(inWindow), \#(all("ignore")), "margin": {"top": 20, "bottom": 20}"#,
            frame: Rect(0, 220, 400, 360),
            handed: .zero
        ),
        ModalCase(
            id: "M15",
            placement: #""size": {"width": "100%", "height": 300, "max_height": "25%"}, \#(inWindow), \#(all("ignore")), "margin": {"top": 20, "bottom": 20}"#,
            frame: Rect(0, 320, 400, 160),
            handed: .zero
        ),
        ModalCase(
            id: "M16",
            placement: #""size": {"width": "10%", "height": 200, "min_width": "50%"}, \#(inWindow), \#(all("ignore")), "margin": {"start": 30, "end": 10}"#,
            frame: Rect(130, 300, 160, 200),
            handed: .zero
        ),
        // A ratio frame's percentage width leaves out its side margins.
        ModalCase(
            id: "M18",
            placement: #""size": {"width": "100%", "height": "auto", "aspect_ratio": 1}, \#(inWindow), \#(all("ignore")), "margin": {"start": 20, "end": 20}"#,
            frame: Rect(20, 220, 360, 360),
            handed: .zero
        ),
        // A percentage maximum on a resolved width takes the margins out once.
        ModalCase(
            id: "M19",
            placement: #""size": {"width": "90%", "height": "auto", "max_width": "100%"}, \#(inWindow), \#(all("ignore")), "margin": {"start": 20, "end": 20}"#,
            view: probed(#"{"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": 100}, "view": {"type": "empty_view"}}"#),
            frame: Rect(40, 350, 320, 100),
            handed: .zero
        ),
        ModalCase(id: "L1", placement: #"\#(full), "ignore_safe_area": false"#, fixture: .landscape, frame: Rect(48, 0, 752, 379), handed: .zero),
        ModalCase(
            id: "L5",
            placement: #"\#(size(#""50%""#, #""50%""#)), \#(position("start", "top")), \#(inWindow), \#(all("respect"))"#,
            fixture: .landscape,
            frame: Rect(48, 0, 352, 200),
            handed: .zero
        ),
        // A ratio frame is fitted to a short window less its margins.
        ModalCase(
            id: "L6",
            placement: #""size": {"width": "100%", "height": "auto", "aspect_ratio": 1}, \#(inWindow), \#(all("ignore")), "margin": {"start": 20, "end": 20}"#,
            fixture: Fixture(size: CGSize(width: 400, height: 380), insets: .zero),
            frame: Rect(20, 10, 360, 360),
            handed: .zero
        ),
    ]

    @Test("a modal's frame and handed insets", arguments: modalCases)
    func modal(_ modalCase: ModalCase) async throws {
        let placed = try await showModal(modalCase.placement, view: modalCase.view, fixture: modalCase.fixture).placed
        #expect(placed == Placed(frame: modalCase.frame, handed: modalCase.handed), "\(modalCase.id)")
    }

    @Test("an auto-height bottom modal taller than the window shows its bottom bar inside its frame without scrolling")
    func autoHeightModalBottomBar() async throws {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(Self.safeAreaAutoHeightScene.utf8))
        let fixture = Fixture(size: CGSize(width: 402, height: 874), insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))
        let pixels = try await showModal(layout, fixture: fixture)

        let frame = try #require(pixels.bounds(of: [RGB(red: 0xFF, green: 0xE0, blue: 0xB2)]))
        // The bar is the only dark fill at the frame's left edge; its label sits in the middle.
        let bar = RGB(red: 0x33, green: 0x33, blue: 0x33)
        let barRows = (0..<pixels.height).filter { pixels.isColor(2, $0, bar) }
        let top = try #require(barRows.first)
        let bottom = try #require(barRows.last)
        let barColumns = (0..<pixels.width).filter { pixels.isColor($0, (top + bottom) / 2, bar) }
        let barRect = Rect(try #require(barColumns.first), top, try #require(barColumns.last) - barColumns[0] + 1, bottom - top + 1)

        #expect(frame.y >= 62)
        #expect(frame.maxY == 874)
        #expect(barRect.height == 32)
        #expect(frame.contains(barRect))
        #expect(barRect.maxY <= 874 - 34)
    }

    /// An auto-height bottom modal taller than the window, with a scrolling body and a fixed bottom bar.
    nonisolated private static let safeAreaAutoHeightScene: String = {
        let lines = (1...80).map { "Line \($0)" }.joined(separator: "\\n")
        let orange = ##"{"default": {"type": "hex", "hex": "#FFE0B2", "alpha": 1}}"##
        return #"""
        {"version": 1,
         "presentation": {"type": "modal", "default_placement": {
           "size": {"width": "100%", "height": "auto", "max_height": "100%"},
           "position": {"horizontal": "center", "vertical": "bottom"},
           "ignore_safe_area": true, "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "auto"},
           "shade_color": {"default": {"type": "hex", "hex": "#000000", "alpha": 0.4}},
           "background_color": \#(orange)}},
         "view": {"type": "container", "background_color": \#(orange), "items": [
           {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "auto"},
            "ignore_safe_area": false,
            "view": {"type": "linear_layout", "direction": "vertical", "items": [
              {"size": {"width": "100%", "height": "auto"}, "margin": {"top": 8, "start": 16, "end": 16},
               "view": {"type": "label", "text": "Taller than the screen",
                        "text_appearance": {"font_size": 16, "alignment": "center",
                                            "color": {"default": {"type": "hex", "hex": "#000000", "alpha": 1}}}}},
              {"size": {"width": "100%", "height": "auto"}, "margin": {"start": 16, "end": 16, "bottom": 8},
               "view": {"type": "scroll_layout", "direction": "vertical",
                        "view": {"type": "label", "text": "\#(lines)",
                                 "text_appearance": {"font_size": 14, "alignment": "center",
                                                     "color": {"default": {"type": "hex", "hex": "#333333", "alpha": 1}}}}}},
              {"size": {"width": "100%", "height": 32},
               "view": {"type": "container", "background_color": {"default": {"type": "hex", "hex": "#333333", "alpha": 1}}, "items": [
                 {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "auto"},
                  "view": {"type": "label", "text": "bottom bar",
                           "text_appearance": {"font_size": 12, "alignment": "center",
                                               "color": {"default": {"type": "hex", "hex": "#FFFFFF", "alpha": 1}}}}}]}}]}}]}}
        """#
    }()

    // MARK: Container items

    /// Returns a container whose one item holds `view`.
    ///
    /// - Parameters:
    ///   - safeArea: The item's `safe_area_insets` member, as JSON.
    ///   - view: The item's view, as JSON.
    ///   - size: The item's `size` member, as JSON.
    /// - Returns: The container view, as JSON.
    nonisolated private static func itemContainer(_ safeArea: String, view: String, size: String = full) -> String {
        #"""
        {"type": "container", "items": [
          {"position": {"horizontal": "center", "vertical": "center"}, \#(size), \#(safeArea), "view": \#(view)}
        ]}
        """#
    }

    nonisolated private static let blueView = #"{"type": "empty_view", \#(fill("#0000FF"))}"#

    /// A red container holding a blue item that respects every edge.
    nonisolated private static let redHoldingRespect = #"""
    {"type": "container", \#(fill("#FF0000")), "items": [
      {"position": {"horizontal": "center", "vertical": "center"}, \#(full), \#(all("respect")), "view": \#(blueView)}
    ]}
    """#

    struct ItemCase: Sendable, CustomTestStringConvertible {
        let id: String
        var placement: String = #"\#(SafeAreaConformanceTest.full), "ignore_safe_area": true"#
        let view: String
        /// The item under test; the blue one, or the red one when it holds a blue inner item.
        let item: Rect
        let inner: Rect?

        var testDescription: String { id }
    }

    nonisolated static let itemCases: [ItemCase] = [
        ItemCase(id: "I1", view: itemContainer(all("respect"), view: blueView), item: Rect(20, 50, 370, 716), inner: nil),
        ItemCase(id: "I2", view: itemContainer(all("cascade"), view: redHoldingRespect), item: Rect(0, 0, 400, 800), inner: Rect(20, 50, 370, 716)),
        ItemCase(id: "I3", view: itemContainer(all("ignore"), view: redHoldingRespect), item: Rect(0, 0, 400, 800), inner: Rect(0, 0, 400, 800)),
        ItemCase(
            id: "I4",
            placement: #"\#(full), "ignore_safe_area": false"#,
            view: itemContainer(all("respect"), view: blueView),
            item: Rect(20, 50, 370, 716),
            inner: nil
        ),
        ItemCase(
            id: "I5",
            view: itemContainer(#""safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "ignore", "start": "ignore", "end": "ignore"}"#, view: blueView),
            item: Rect(0, 50, 400, 750),
            inner: nil
        ),
        ItemCase(
            id: "I6",
            view: #"""
            {"type": "linear_layout", "direction": "vertical", "items": [
              {\#(full), "view": \#(redHoldingRespect)}
            ]}
            """#,
            item: Rect(0, 0, 400, 800),
            inner: Rect(0, 0, 400, 800)
        ),
        // A container item takes its margins out of its share on both axes.
        ItemCase(
            id: "I7",
            placement: bare,
            view: ##"{"type": "container", "items": [{"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "50%", "height": "50%"}, "margin": {"top": 10, "bottom": 10, "start": 20, "end": 10}, "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#0000FF", "alpha": 1}}}}]}"##,
            item: Rect(120, 210, 170, 380),
            inner: nil
        ),
        // Two 50% linear items with margins fill their row exactly.
        ItemCase(
            id: "I8",
            placement: bare,
            view: ##"{"type": "linear_layout", "direction": "horizontal", "items": [{"size": {"width": "50%", "height": "100%"}, "margin": {"start": 10, "end": 10}, "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#FF0000", "alpha": 1}}}}, {"size": {"width": "50%", "height": "100%"}, "margin": {"start": 10, "end": 10}, "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#0000FF", "alpha": 1}}}}]}"##,
            item: Rect(10, 0, 380, 800),
            inner: Rect(210, 0, 180, 800)
        ),
        // A grid item takes its margins out of its share of the cell.
        ItemCase(
            id: "I9",
            placement: bare,
            view: ##"{"type": "container", "items": [{"position": {"horizontal": "start", "vertical": "top"}, "size": {"width": "100%", "height": "auto"}, "view": {"type": "grid_layout", "identifier": "grid", "config": {"columns": {"type": "fixed", "count": 2}}, "items": [{"size": {"width": "100%", "height": 40}, "margin": {"start": 20, "end": 20}, "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#FF0000", "alpha": 1}}}}, {"size": {"width": "50%", "height": 40}, "margin": {"start": 20, "end": 20}, "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#0000FF", "alpha": 1}}}}]}}]}"##,
            item: Rect(20, 0, 310, 40),
            inner: Rect(270, 0, 60, 40)
        ),
        // A hugging frame hands its content the floor less its margins.
        ItemCase(
            id: "M17",
            placement: #""size": {"width": "100%", "height": "auto", "min_height": "50%"}, \#(inWindow), \#(all("ignore")), "margin": {"top": 20, "bottom": 20}"#,
            view: itemContainer(all("ignore"), view: ##"{"type": "container", "background_color": {"default": {"type": "hex", "hex": "#0000FF", "alpha": 1}}, "items": [{"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": 100}, "view": {"type": "empty_view"}}]}"##),
            item: Rect(0, 220, 400, 360),
            inner: nil
        ),
        // A container item's percentage height leaves out its top and bottom margins.
        ItemCase(
            id: "I12",
            placement: bare,
            view: ##"{"type": "container", "items": [{"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "50%"}, "margin": {"top": 30, "bottom": 10}, "view": {"type": "empty_view", "background_color": {"default": {"type": "hex", "hex": "#0000FF", "alpha": 1}}}}]}"##,
            item: Rect(0, 230, 400, 360),
            inner: nil
        ),
    ]

    @Test("a container item's rect in the window", arguments: itemCases)
    func item(_ itemCase: ItemCase) async throws {
        let pixels = try await showModal(itemCase.placement, view: itemCase.view, fixture: .portrait)
        if let inner = itemCase.inner {
            #expect(pixels.bounds(of: [.red, .blue]) == itemCase.item, "\(itemCase.id) item")
            #expect(pixels.bounds(of: [.blue]) == inner, "\(itemCase.id) inner item")
        } else {
            #expect(pixels.bounds(of: [.blue]) == itemCase.item, "\(itemCase.id) item")
        }
    }

    // MARK: Banners

    struct BannerCase: Sendable, CustomTestStringConvertible {
        let id: String
        let placement: String
        var presentationExtra: String = ""
        var fixture: Fixture = .portrait
        var isRightToLeft = false
        /// A keyboard already up when the banner is shown.
        var keyboardBeforeShowing: CGRect? = nil
        /// Keyboard frames reported in turn once the banner is up.
        var keyboardFrames: [CGRect] = []
        let frame: Rect
        let handed: Insets

        var testDescription: String { id }
    }

    /// Shows a banner in `bannerCase`'s window, reports its keyboard frames, and returns the window's pixels.
    ///
    /// - Parameter bannerCase: The placement, window, layout direction and keyboard frames to show the banner with.
    /// - Returns: The window's pixels once the banner and its last keyboard frame have settled.
    private func showBanner(_ bannerCase: BannerCase) async throws -> Pixels {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(#"""
        {"version": 1,
         "presentation": {"type": "banner", \#(bannerCase.presentationExtra)"default_placement": {\#(bannerCase.placement)}},
         "view": \#(Self.probed())}
        """#.utf8))
        guard case .banner(let presentation) = layout.presentation else {
            Issue.record("expected a banner presentation")
            throw CancellationError()
        }

        let window = Self.window(bannerCase.fixture)
        if bannerCase.isRightToLeft {
            guard #available(iOS 17.0, *) else {
                Issue.record("right-to-left cases need iOS 17 trait overrides")
                throw CancellationError()
            }
            window.traitOverrides.layoutDirection = .rightToLeft
        }
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false

        func reportKeyboard(_ frame: CGRect) async throws {
            NotificationCenter.default.post(
                name: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                userInfo: [UIResponder.keyboardFrameEndUserInfoKey: window.convert(frame, to: window.screen.coordinateSpace)]
            )
            try await Self.settle(window, passes: 5)
        }

        // Its own tracker, so a keyboard another test left up can't leak into this one.
        let keyboardTracker = ThomasKeyboardTracker()
        keyboardTracker.start()
        if let keyboard = bannerCase.keyboardBeforeShowing {
            try await reportKeyboard(keyboard)
        }

        let bannerConstraints = ThomasBannerConstraints(windowSize: window.bounds.size)
        let banner = ThomasBannerViewController(
            rootView: BannerView(
                presentation: presentation,
                layout: layout,
                thomasEnvironment: ThomasEnvironment(delegate: TestThomasDelegate(), extensions: TestThomasExtensions()),
                bannerConstraints: bannerConstraints,
                onDismiss: {}
            ),
            constraints: bannerConstraints,
            keyboardTracker: keyboardTracker
        )
        root.addChild(banner)
        root.view.addSubview(banner.view)
        banner.didMove(toParent: root)
        try await Self.settle(window)

        for keyboard in bannerCase.keyboardFrames {
            try await reportKeyboard(keyboard)
        }

        let pixels = try Self.render(window)
        window.isHidden = true
        window.rootViewController = nil
        return pixels
    }

    nonisolated private static let top100 = #"\#(size(#""100%""#, "100")), \#(position("center", "top"))"#
    nonisolated private static let bottom100 = #"\#(size(#""100%""#, "100")), \#(position("center", "bottom"))"#
    nonisolated private static let startMargin = #""margin": {"top": 0, "bottom": 0, "start": 30, "end": 0}"#
    nonisolated private static let sideMargins = #""margin": {"top": 10, "start": 30, "end": 5}"#

    nonisolated static let bannerCases: [BannerCase] = [
        BannerCase(id: "B1", placement: #"\#(top100), "ignore_safe_area": false"#, frame: Rect(20, 50, 370, 100), handed: .zero),
        BannerCase(id: "B2", placement: #"\#(top100), "ignore_safe_area": true"#, frame: Rect(0, 0, 400, 100), handed: Insets(20, 50, 10, 34)),
        BannerCase(id: "B3", placement: "\(top100), \(inWindow), \(all("respect")), \(sideMargins)", frame: Rect(30, 50, 360, 100), handed: .zero),
        BannerCase(id: "B4", placement: "\(top100), \(inSafeArea), \(all("respect")), \(sideMargins)", frame: Rect(50, 60, 335, 100), handed: .zero),
        BannerCase(
            id: "B5",
            placement: #"\#(size(#""80%""#, "100")), \#(position("center", "bottom")), "ignore_safe_area": false"#,
            frame: Rect(52, 666, 296, 100),
            handed: .zero
        ),
        BannerCase(id: "B6", placement: "\(bottom100), \(inWindow), \(auto)", frame: Rect(0, 700, 400, 100), handed: Insets(20, 0, 10, 34)),
        BannerCase(id: "B7", placement: #"\#(bottom100), \#(inWindow), \#(auto), "margin": {"bottom": 16}"#, frame: Rect(0, 684, 400, 100), handed: Insets(20, 0, 10, 18)),
        BannerCase(
            id: "B8",
            placement: "\(top100), \(inWindow), \(all("respect")), \(sideMargins)",
            isRightToLeft: true,
            frame: Rect(20, 50, 350, 100),
            handed: .zero
        ),
        BannerCase(
            id: "B9",
            placement: #"\#(bottom100), "ignore_safe_area": false, "margin": {"bottom": 16}"#,
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(20, 384, 370, 100),
            handed: .zero
        ),
        BannerCase(
            id: "B10",
            placement: #"\#(size(#""96%""#, "100")), \#(position("center", "bottom")), \#(inWindow), \#(all("respect"))"#,
            frame: Rect(8, 666, 384, 100),
            handed: .zero
        ),
        BannerCase(
            id: "B11",
            placement: #"\#(size(#""80%""#, "100")), \#(position("center", "top")), \#(inWindow), \#(auto)"#,
            frame: Rect(40, 0, 320, 100),
            handed: Insets(0, 50, 0, 0)
        ),
        BannerCase(
            id: "B12",
            placement: #"\#(size(#""80%""#, "100")), \#(position("center", "top")), \#(inWindow), \#(auto), \#(startMargin)"#,
            frame: Rect(70, 0, 290, 100),
            handed: Insets(0, 50, 0, 0)
        ),
        BannerCase(
            id: "B13",
            placement: #"\#(size(#""80%""#, "100")), \#(position("center", "top")), \#(inWindow), \#(auto), \#(startMargin)"#,
            isRightToLeft: true,
            frame: Rect(40, 0, 290, 100),
            handed: Insets(0, 50, 0, 0)
        ),
        BannerCase(
            id: "K1",
            placement: #"\#(bottom100), "ignore_safe_area": true"#,
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(0, 400, 400, 100),
            handed: Insets(20, 50, 10, 0)
        ),
        BannerCase(
            id: "K2",
            placement: "\(bottom100), \(inWindow), \(auto)",
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(0, 400, 400, 100),
            handed: Insets(20, 0, 10, 0)
        ),
        BannerCase(
            id: "K3",
            placement: "\(bottom100), \(inWindow), \(all("respect"))",
            keyboardFrames: [Fixture.portrait.keyboard(height: 20)],
            frame: Rect(20, 666, 370, 100),
            handed: .zero
        ),
        BannerCase(
            id: "K4",
            placement: "\(bottom100), \(inWindow), \(all("ignore"))",
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(0, 400, 400, 100),
            handed: .zero
        ),
        BannerCase(
            id: "K5",
            placement: #"\#(top100), "ignore_safe_area": false"#,
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(20, 50, 370, 100),
            handed: .zero
        ),
        BannerCase(
            id: "K6",
            placement: #"\#(bottom100), "ignore_safe_area": false"#,
            presentationExtra: #""ios": {"keyboard_avoidance": "over_the_top"}, "#,
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(20, 666, 370, 100),
            handed: .zero
        ),
        BannerCase(
            id: "K7",
            placement: #"\#(bottom100), "ignore_safe_area": false"#,
            keyboardFrames: [Fixture.portrait.keyboard(height: 300), Fixture.portrait.hiddenKeyboard],
            frame: Rect(20, 666, 370, 100),
            handed: .zero
        ),
        BannerCase(
            id: "K8",
            placement: #"\#(bottom100), "ignore_safe_area": false"#,
            keyboardBeforeShowing: Fixture.portrait.keyboard(height: 300),
            frame: Rect(20, 400, 370, 100),
            handed: .zero
        ),
        // Over the top hands the content the bottom inset whatever the keyboard covers.
        BannerCase(
            id: "K10",
            placement: "\(bottom100), \(inWindow), \(auto)",
            presentationExtra: #""ios": {"keyboard_avoidance": "over_the_top"}, "#,
            keyboardFrames: [Fixture.portrait.keyboard(height: 300)],
            frame: Rect(0, 700, 400, 100),
            handed: Insets(20, 0, 10, 34)
        ),
        // The bottom inset is handed back once the keyboard hides.
        BannerCase(
            id: "K11",
            placement: "\(bottom100), \(inWindow), \(auto)",
            keyboardFrames: [Fixture.portrait.keyboard(height: 300), Fixture.portrait.hiddenKeyboard],
            frame: Rect(0, 700, 400, 100),
            handed: Insets(20, 0, 10, 34)
        ),
        BannerCase(id: "L2", placement: #"\#(bottom100), "ignore_safe_area": false"#, fixture: .landscape, frame: Rect(48, 279, 752, 100), handed: .zero),
        BannerCase(id: "L3", placement: "\(bottom100), \(inWindow), \(auto)", fixture: .landscape, frame: Rect(0, 300, 800, 100), handed: Insets(48, 0, 0, 21)),
        BannerCase(
            id: "L4",
            placement: "\(bottom100), \(inWindow), \(auto)",
            fixture: .landscape,
            isRightToLeft: true,
            frame: Rect(0, 300, 800, 100),
            handed: Insets(48, 0, 0, 21)
        ),
    ]

    @Test("a banner's frame and handed insets", arguments: bannerCases)
    func banner(_ bannerCase: BannerCase) async throws {
        let placed = try await showBanner(bannerCase).placed
        #expect(placed == Placed(frame: bannerCase.frame, handed: bannerCase.handed), "\(bannerCase.id)")
    }
}

#endif
