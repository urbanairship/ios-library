/* Copyright Airship and Contributors */

#if !os(macOS) && !os(watchOS) && !os(tvOS)

import Foundation
import SwiftUI
import Testing
import UIKit

@_spi(AirshipInternal) import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

/// Renders containers, modals and banners under safe-area insets and reads where things land off the pixels.
@MainActor
@Suite("Safe area insets rendering", .serialized, .keyboardNotificationIsolation)
struct SafeAreaInsetsRenderingTest {

    private final class StubThomasDelegate: ThomasDelegate {
        func onVisibilityChanged(isVisible: Bool, isForegrounded: Bool) {}
        func onReportingEvent(_ event: ThomasReportingEvent) {}
        func onDismissed(cancel: Bool) {}
        func onStateChanged(_ state: AirshipJSON) {}
    }

    private let thomasEnvironment = ThomasEnvironment(delegate: StubThomasDelegate(), extensions: TestThomasExtensions())

    private static let size = CGSize(width: 400, height: 400)
    private static let red = (255, 0, 0)
    private static let blue = (0, 0, 255)

    /// Clear of the simulator screen's own unsafe areas, so the insets a test sets are the only ones.
    private static let windowFrame = CGRect(origin: CGPoint(x: 0, y: 200), size: size)

    /// The modal tests' unsafe areas: a status bar and a home indicator.
    private static let modalInsets = UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0)

    private static func insets(
        top: CGFloat = 50,
        bottom: CGFloat = 34,
        leading: CGFloat = 0,
        trailing: CGFloat = 0
    ) -> EdgeInsets {
        EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing)
    }

    private struct Snapshot {
        let pixels: [UInt8]
        let width: Int

        func isColor(_ x: Int, _ y: Int, _ color: (Int, Int, Int)) -> Bool {
            let offset = (y * width + x) * 4
            return abs(Int(pixels[offset]) - color.0) < 8
                && abs(Int(pixels[offset + 1]) - color.1) < 8
                && abs(Int(pixels[offset + 2]) - color.2) < 8
        }

        /// The first row down column `x` that is `color`.
        func firstRow(x: Int, _ color: (Int, Int, Int)) -> Int? {
            (0..<(pixels.count / 4 / width)).first { isColor(x, $0, color) }
        }

        /// The last row down column `x` that is `color`.
        func lastRow(x: Int, _ color: (Int, Int, Int)) -> Int? {
            (0..<(pixels.count / 4 / width)).last { isColor(x, $0, color) }
        }

        /// The first column along row `y` that is `color`.
        func firstColumn(y: Int, _ color: (Int, Int, Int)) -> Int? {
            (0..<width).first { isColor($0, y, color) }
        }

        /// The last column along row `y` that is `color`.
        func lastColumn(y: Int, _ color: (Int, Int, Int)) -> Int? {
            (0..<width).last { isColor($0, y, color) }
        }
    }

    private static func fill(_ hex: String) -> String {
        #""background_color": {"default": {"type": "hex", "hex": "\#(hex)", "alpha": 1}}"#
    }

    private static let redBorder = ##""border": {"stroke_width": 2, "stroke_color": {"default": {"type": "hex", "hex": "#FF0000", "alpha": 1}}}"##

    private static let borderedView = #"{"type": "empty_view", \#(redBorder)}"#

    // MARK: Container items

    private func render(
        _ json: String,
        insets: EdgeInsets = SafeAreaInsetsRenderingTest.insets(),
        layoutDirection: LayoutDirection = .leftToRight
    ) async throws -> Snapshot {
        let view = try JSONDecoder().decode(ThomasViewInfo.self, from: Data(json.utf8))
        let constraints = ViewConstraints(width: Self.size.width, height: Self.size.height, safeAreaInsets: insets)
        let content = thomasEnvironment.viewFactory.createView(view, constraints: constraints)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
            .background(Color.white)
            .environment(\.layoutDirection, layoutDirection)
            .environmentObject(thomasEnvironment)
            .environmentObject(ThomasState(onStateChange: { _ in }))

        let renderer = ImageRenderer(content: content)
        renderer.scale = 1
        for _ in 0..<6 {
            _ = renderer.cgImage
            try await Task.sleep(for: .milliseconds(30))
        }
        let cgImage = try #require(renderer.cgImage)
        return try Self.snapshot(of: cgImage)
    }

    private static func snapshot(of cgImage: CGImage, size: CGSize = SafeAreaInsetsRenderingTest.size) throws -> Snapshot {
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

    private func item(_ extra: String, size: String = "48") -> String {
        #"""
        {"type": "container", "items": [
          {"position": {"horizontal": "start", "vertical": "top"}, "size": {"width": \#(size), "height": \#(size)},
           \#(extra),
           "view": {"type": "empty_view", \#(Self.fill("#FF0000"))}}
        ]}
        """#
    }

    @Test("the boolean alone clears every inset or none")
    func booleanPath() async throws {
        let clears = try await render(item(#""ignore_safe_area": false"#))
        #expect(clears.firstRow(x: 10, Self.red) == 50)

        let bleeds = try await render(item(#""ignore_safe_area": true"#))
        #expect(bleeds.firstRow(x: 10, Self.red) == 0)

        let unset = try await render(item(#""margin": {"top": 0}"#))
        #expect(unset.firstRow(x: 10, Self.red) == 50)
    }

    @Test("the boolean clears the start inset on the start side in a right-to-left layout")
    func booleanInRightToLeft() async throws {
        let insets = Self.insets(top: 0, bottom: 0, leading: 20, trailing: 0)
        let clears = try await render(item(#""ignore_safe_area": false"#), insets: insets, layoutDirection: .rightToLeft)
        #expect(clears.firstColumn(y: 10, Self.red) == 400 - 20 - 48)

        let bleeds = try await render(item(#""ignore_safe_area": true"#), insets: insets, layoutDirection: .rightToLeft)
        #expect(bleeds.firstColumn(y: 10, Self.red) == 400 - 48)
    }

    @Test("per_edge applies each mode to its own edge")
    func perEdge() async throws {
        let insets = Self.insets(top: 50, bottom: 34, leading: 20, trailing: 10)

        let topOnly = try await render(item(#""safe_area_insets": {"type": "per_edge", "top": "cascade", "bottom": "respect", "start": "respect", "end": "respect"}"#), insets: insets)
        #expect(topOnly.firstRow(x: 30, Self.red) == 0)
        #expect(topOnly.firstColumn(y: 10, Self.red) == 20)

        let startOnly = try await render(item(#""safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "respect", "start": "ignore", "end": "respect"}"#), insets: insets)
        #expect(startOnly.firstRow(x: 10, Self.red) == 50)
        #expect(startOnly.firstColumn(y: 60, Self.red) == 0)
    }

    @Test("all applies one mode to every edge, and a missing mode is respect")
    func allModes() async throws {
        for mode in ["cascade", "ignore"] {
            let snapshot = try await render(item(#""safe_area_insets": {"type": "all", "mode": "\#(mode)"}"#))
            #expect(snapshot.firstRow(x: 10, Self.red) == 0, "\(mode)")
        }
        let respect = try await render(item(#""ignore_safe_area": true, "safe_area_insets": {"type": "all", "mode": "respect"}"#))
        #expect(respect.firstRow(x: 10, Self.red) == 50)

        let missing = try await render(item(#""ignore_safe_area": true, "safe_area_insets": {"type": "all"}"#))
        #expect(missing.firstRow(x: 10, Self.red) == 50)
    }

    @Test("cascade hands the inset to the item's children and ignore hands them nothing")
    func cascadeVersusIgnore() async throws {
        func nested(_ mode: String) -> String {
            #"""
            {"type": "container", "items": [
              {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "100%"},
               "safe_area_insets": {"type": "all", "mode": "\#(mode)"},
               "view": {"type": "container", "items": [
                 {"position": {"horizontal": "start", "vertical": "top"}, "size": {"width": 48, "height": 48},
                  "view": {"type": "empty_view", \#(Self.fill("#FF0000"))}}
               ]}}
            ]}
            """#
        }
        let cascade = try await render(nested("cascade"))
        #expect(cascade.firstRow(x: 10, Self.red) == 50)

        let ignore = try await render(nested("ignore"))
        #expect(ignore.firstRow(x: 10, Self.red) == 0)
    }

    @Test("cascade below an ancestor that respected or ignored an edge hands nothing down on it")
    func cascadeBelowAnAncestorThatTookTheEdge() async throws {
        func nested(_ parentMode: String) -> String {
            #"""
            {"type": "container", "items": [
              {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "100%"},
               "safe_area_insets": {"type": "per_edge", "top": "\#(parentMode)", "bottom": "cascade", "start": "respect", "end": "respect"},
               "view": {"type": "container", "items": [
                 {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "100%"},
                  "safe_area_insets": {"type": "all", "mode": "cascade"},
                  "view": {"type": "container", "items": [
                    {"position": {"horizontal": "start", "vertical": "top"}, "size": {"width": 48, "height": 48},
                     "safe_area_insets": {"type": "all", "mode": "respect"},
                     "view": {"type": "empty_view", \#(Self.fill("#FF0000"))}}
                  ]}}
               ]}}
            ]}
            """#
        }
        let respected = try await render(nested("respect"))
        #expect(respected.firstRow(x: 10, Self.red) == 50)

        let ignored = try await render(nested("ignore"))
        #expect(ignored.firstRow(x: 10, Self.red) == 0)

        let passed = try await render(nested("cascade"))
        #expect(passed.firstRow(x: 10, Self.red) == 50)
    }

    @Test("the setting wins over the boolean")
    func settingWinsOverBoolean() async throws {
        let snapshot = try await render(item(#""ignore_safe_area": true, "safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "cascade", "start": "respect", "end": "respect"}"#))
        #expect(snapshot.firstRow(x: 10, Self.red) == 50)
    }

    @Test("start is the trailing side in a right-to-left layout")
    func startFlipsInRightToLeft() async throws {
        let insets = Self.insets(top: 0, bottom: 0, leading: 20, trailing: 0)

        let cleared = try await render(item(#""safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "respect", "start": "respect", "end": "cascade"}"#), insets: insets, layoutDirection: .rightToLeft)
        #expect(cleared.firstColumn(y: 10, Self.red) == 400 - 20 - 48)

        let extended = try await render(item(#""safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "respect", "start": "cascade", "end": "respect"}"#), insets: insets, layoutDirection: .rightToLeft)
        #expect(extended.firstColumn(y: 10, Self.red) == 400 - 48)

        let leftToRight = try await render(item(#""safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "respect", "start": "cascade", "end": "respect"}"#), insets: insets)
        #expect(leftToRight.firstColumn(y: 10, Self.red) == 0)
    }

    // MARK: Modals

    /// A size and interface style for the modal's window.
    private struct WindowState {
        var size: CGSize
        var style: UIUserInterfaceStyle = .light
    }

    /// Hosts a modal under `insets` and snapshots the window.
    ///
    /// - Parameters:
    ///   - placement: The default placement's members, as JSON.
    ///   - view: The layout's root view.
    ///   - insets: The unsafe areas the modal is shown under.
    ///   - selectors: The presentation's `placement_selectors`, as JSON.
    ///   - windowStates: The sizes and styles the window takes in turn, settling at each; the snapshot is of the last.
    /// - Returns: The window's pixels and the insets the modal was laid out under.
    private func modal(
        _ placement: String,
        view: String = SafeAreaInsetsRenderingTest.borderedView,
        insets: UIEdgeInsets = SafeAreaInsetsRenderingTest.modalInsets,
        selectors: String = "[]",
        windowStates: [WindowState] = [WindowState(size: SafeAreaInsetsRenderingTest.size)]
    ) async throws -> (snapshot: Snapshot, insets: UIEdgeInsets) {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(#"""
        {"version": 1,
         "presentation": {"type": "modal", "default_placement": {\#(placement)}, "placement_selectors": \#(selectors)},
         "view": \#(view)}
        """#.utf8))
        guard case .modal(let presentation) = layout.presentation else {
            Issue.record("expected a modal presentation")
            throw CancellationError()
        }

        let environment = ThomasEnvironment(delegate: TestThomasDelegate(), extensions: TestThomasExtensions())
        let host = UIHostingController(rootView: ModalView(
            presentation: presentation,
            layout: layout,
            thomasEnvironment: environment,
            initialWindowSize: windowStates[0].size,
            onDismiss: {}
        ))
        host.additionalSafeAreaInsets = insets
        let window = UIWindow(frame: CGRect(origin: Self.windowFrame.origin, size: windowStates[0].size))
        window.overrideUserInterfaceStyle = windowStates[0].style
        window.rootViewController = host
        window.isHidden = false
        for state in windowStates {
            window.frame = CGRect(origin: Self.windowFrame.origin, size: state.size)
            window.overrideUserInterfaceStyle = state.style
            for _ in 0..<15 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(30))
            }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: Self.size, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
        let laidOutInsets = host.view.safeAreaInsets
        window.isHidden = true
        window.rootViewController = nil
        return (try Self.snapshot(of: try #require(image.cgImage)), laidOutInsets)
    }

    /// A container whose one item is `size` at the top, respects every edge, and has a red border.
    private static func respectingChild(size: String = #""width": 48, "height": 48"#, vertical: String = "top") -> String {
        #"""
        {"type": "container", "items": [
          {"position": {"horizontal": "center", "vertical": "\#(vertical)"}, "size": {\#(size)},
           "safe_area_insets": {"type": "all", "mode": "respect"},
           "view": \#(borderedView)}
        ]}
        """#
    }

    private static let fullSize = #""size": {"width": "100%", "height": "100%"}"#

    @Test("ignore_safe_area true sizes a modal to the window and hands its children the insets")
    func modalBooleanTrue() async throws {
        let frame = try await modal(#"\#(Self.fullSize), "ignore_safe_area": true"#)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 0)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 399)

        let child = try await modal(#"\#(Self.fullSize), "ignore_safe_area": true"#, view: Self.respectingChild())
        #expect(child.snapshot.firstRow(x: 200, Self.red) == 50)
    }

    @Test("ignore_safe_area false keeps a modal in the safe area and hands its children nothing")
    func modalBooleanFalse() async throws {
        let frame = try await modal(#"\#(Self.fullSize), "ignore_safe_area": false"#)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 365)

        let child = try await modal(Self.fullSize, view: Self.respectingChild())
        #expect(child.snapshot.firstRow(x: 200, Self.red) == 50)
    }

    @Test("size_relative_to picks what percentages resolve against, whatever the boolean says")
    func modalSizeRelativeTo() async throws {
        let centredHalf = #""size": {"width": "50%", "height": "50%"}"#

        let window = try await modal(#"\#(centredHalf), "size_relative_to": {"type": "window"}"#)
        #expect(window.snapshot.firstRow(x: 200, Self.red) == 100)
        #expect(window.snapshot.lastRow(x: 200, Self.red) == 299)

        // The safe area is 316 tall from 50, so half of it is 158 centred at 208.
        let safeArea = try await modal(#"\#(centredHalf), "ignore_safe_area": true, "size_relative_to": {"type": "safe_area"}"#)
        #expect(safeArea.snapshot.firstRow(x: 200, Self.red) == 129)
        #expect(safeArea.snapshot.lastRow(x: 200, Self.red) == 286)
    }

    @Test("a respected edge keeps a window-sized modal out of its inset while a cascade edge reaches the screen edge")
    func modalRespectClipsWindowRegion() async throws {
        let frame = try await modal(#"""
        \#(Self.fullSize), "size_relative_to": {"type": "window"},
        "safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "cascade", "start": "respect", "end": "respect"}
        """#)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 399)
    }

    @Test("a respected edge moves in only the side that crosses its inset")
    func modalRespectClipsOnlyTheCrossingSide() async throws {
        // 90% of the window is 360, centred over 20...379; only the top crosses the 50pt inset.
        let frame = try await modal(
            #""size": {"width": "100%", "height": "90%"}, "size_relative_to": {"type": "window"}"#,
            insets: UIEdgeInsets(top: 50, left: 0, bottom: 0, right: 0)
        )
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 379)
    }

    @Test("an explicit cascade hands down the whole inset in the window region and nothing in the safe area region")
    func modalCascadeHandsDownWhatTheRegionLeaves() async throws {
        let window = try await modal(
            #"\#(Self.fullSize), "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "cascade"}"#,
            view: Self.respectingChild()
        )
        #expect(window.snapshot.firstRow(x: 200, Self.red) == 50)

        let safeArea = try await modal(
            #"\#(Self.fullSize), "ignore_safe_area": true, "size_relative_to": {"type": "safe_area"}, "safe_area_insets": {"type": "all", "mode": "cascade"}"#,
            view: Self.respectingChild()
        )
        #expect(safeArea.snapshot.firstRow(x: 200, Self.red) == 50)
    }

    @Test("a modal whose edges ignore the safe area reaches the screen edges and hands its children nothing")
    func modalIgnoreReachesScreenEdges() async throws {
        let frame = try await modal(#"\#(Self.fullSize), "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "ignore"}"#)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 0)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 399)

        let child = try await modal(#"\#(Self.fullSize), "ignore_safe_area": true, "safe_area_insets": {"type": "all", "mode": "ignore"}"#, view: Self.respectingChild())
        #expect(child.snapshot.firstRow(x: 200, Self.red) == 0)
    }

    // MARK: Modal auto

    @Test("auto on a fullscreen modal reaches every edge and hands down what the region leaves uncovered")
    func autoFullscreen() async throws {
        let window = try await modal(#"\#(Self.fullSize), "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#, view: Self.respectingChild())
        #expect(window.snapshot.firstRow(x: 200, Self.red) == 50)

        let windowFrame = try await modal(#"\#(Self.fullSize), "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#)
        #expect(windowFrame.snapshot.firstRow(x: 200, Self.red) == 0)
        #expect(windowFrame.snapshot.lastRow(x: 200, Self.red) == 399)

        // Sized to the safe area, the frame already clears the insets, so nothing is handed down.
        let safeArea = try await modal(#"\#(Self.fullSize), "safe_area_insets": {"type": "auto"}"#, view: Self.respectingChild())
        #expect(safeArea.snapshot.firstRow(x: 200, Self.red) == 50)
    }

    @Test("auto on a centred card hands nothing down")
    func autoCentredCard() async throws {
        // 60% of the window is 240, centred from 80.
        let child = try await modal(
            #""size": {"width": "60%", "height": "60%"}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#,
            view: Self.respectingChild()
        )
        #expect(child.snapshot.firstRow(x: 200, Self.red) == 80)
    }

    @Test("auto lays a centred 99% modal out unclipped and hands down how far it reaches into each inset")
    func autoNearlyFull() async throws {
        // 99% of 400 is 396, centred from 2: 48 into the top inset and 32 into the bottom.
        let placement = #""size": {"width": "100%", "height": "99%"}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#
        let frame = try await modal(placement)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 2)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 397)

        let top = try await modal(placement, view: Self.respectingChild())
        #expect(top.snapshot.firstRow(x: 200, Self.red) == 50)
        let bottom = try await modal(placement, view: Self.respectingChild(vertical: "bottom"))
        #expect(bottom.snapshot.lastRow(x: 200, Self.red) == 365)
    }

    @Test("auto hands down only the part of each inset a centred 90% modal covers")
    func autoNinetyPercent() async throws {
        // 90% of 400 is 360, centred from 20 to 380: 30 into the top inset and 14 into the bottom.
        let placement = #""size": {"width": "100%", "height": "90%"}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#
        let frame = try await modal(placement)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 20)

        let bottom = try await modal(placement, view: Self.respectingChild(vertical: "bottom"))
        #expect(bottom.snapshot.lastRow(x: 200, Self.red) == 365)
    }

    @Test("auto on a top-pinned modal hands down only the top inset")
    func autoTopPinned() async throws {
        let child = try await modal(
            #"""
            "size": {"width": "100%", "height": 100}, "position": {"horizontal": "center", "vertical": "top"},
            "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
            """#,
            view: Self.respectingChild(size: #""width": "100%", "height": "100%""#)
        )
        #expect(child.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(child.snapshot.lastRow(x: 200, Self.red) == 99)
    }

    @Test("in the window region a modal's margin counts toward each respected inset")
    func modalMarginCountsTowardRespectedInset() async throws {
        let placement = #"""
        "size": {"width": "100%", "height": 100}, "position": {"horizontal": "center", "vertical": "top"},
        "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "respect"}
        """#

        let inside = try await modal(#"\#(placement), "margin": {"top": 10}"#)
        #expect(inside.snapshot.firstRow(x: 200, Self.red) == Int(inside.insets.top))

        let past = try await modal(#"\#(placement), "margin": {"top": 70}"#)
        #expect(past.snapshot.firstRow(x: 200, Self.red) == 70)
    }

    @Test("auto subtracts the placement's margin from what it hands down")
    func autoSubtractsMargin() async throws {
        let child = try await modal(
            #"""
            "size": {"width": "100%", "height": 100}, "position": {"horizontal": "center", "vertical": "top"},
            "margin": {"top": 20}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
            """#,
            view: Self.respectingChild(size: #""width": "100%", "height": "100%""#)
        )
        #expect(child.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(child.snapshot.lastRow(x: 200, Self.red) == 119)
    }

    /// Content far taller than the window, so an auto height reaches its cap.
    private static let tallContent = #"""
    {"type": "scroll_layout", "direction": "vertical", \#(Self.redBorder),
     "view": {"type": "linear_layout", "direction": "vertical", "items": [
       {"size": {"width": "100%", "height": 1000}, "view": {"type": "empty_view"}}]}}
    """#

    private static func tallContentPlacement(vertical: String) -> String {
        #"""
        "size": {"width": "100%", "height": "auto"}, "position": {"horizontal": "center", "vertical": "\#(vertical)"},
        "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
        """#
    }

    @Test("auto on a centred auto-height modal caps it at the safe area")
    func autoCentredAutoHeightCapped() async throws {
        let frame = try await modal(Self.tallContentPlacement(vertical: "center"), view: Self.tallContent)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 365)
    }

    @Test("auto on a bottom-anchored auto-height modal reaches the bottom edge and stops at the safe top")
    func autoBottomAnchoredAutoHeight() async throws {
        let frame = try await modal(Self.tallContentPlacement(vertical: "bottom"), view: Self.tallContent)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 399)
    }

    /// A vertical linear layout `height` tall, red border included, that takes no inset of its own.
    private static func contentOfHeight(_ height: Int) -> String {
        #"""
        {"type": "linear_layout", "direction": "vertical", \#(Self.redBorder),
         "items": [{"size": {"width": "100%", "height": \#(height - 4)}, "view": {"type": "empty_view"}}]}
        """#
    }

    private static func centredAutoHeightCard(_ safeAreaInsets: String) -> String {
        #"""
        "size": {"width": "90%", "height": "auto"}, "position": {"horizontal": "center", "vertical": "center"},
        "size_relative_to": {"type": "window"}, "safe_area_insets": \#(safeAreaInsets)
        """#
    }

    @Test("a centred auto-height card that reaches no respected inset sits where it would with no insets", arguments: [
        #"{"type": "auto"}"#,
        #"{"type": "per_edge", "top": "respect", "bottom": "cascade", "start": "cascade", "end": "cascade"}"#,
    ])
    func autoHeightCardClearOfInsets(safeAreaInsets: String) async throws {
        let placement = Self.centredAutoHeightCard(safeAreaInsets)
        let inset = try await modal(placement, view: Self.contentOfHeight(82))
        let uninset = try await modal(placement, view: Self.contentOfHeight(82), insets: .zero)
        #expect(uninset.snapshot.firstRow(x: 200, Self.red) == 159)
        #expect(uninset.snapshot.lastRow(x: 200, Self.red) == 240)
        #expect(inset.snapshot.firstRow(x: 200, Self.red) == 159)
        #expect(inset.snapshot.lastRow(x: 200, Self.red) == 240)
    }

    @Test("a centred auto-height card that crosses only the top inset moves only its top in")
    func autoHeightCardCrossingTopInset() async throws {
        // 360 tall centred in the window spans 20...379.
        let frame = try await modal(
            Self.centredAutoHeightCard(#"{"type": "auto"}"#),
            view: Self.contentOfHeight(360),
            insets: UIEdgeInsets(top: 50, left: 0, bottom: 0, right: 0)
        )
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 379)
    }

    // MARK: Modal minimum size

    private static func autoHeightTopRespect(minHeight: String) -> String {
        #"""
        "size": {"width": "100%", "height": "auto", "min_height": \#(minHeight)}, "size_relative_to": {"type": "window"},
        "safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "cascade", "start": "cascade", "end": "cascade"}
        """#
    }

    @Test("a minimum that reaches a respected edge's inset moves in only the side that crosses it", arguments: [
        (#""100%""#, 399),
        ("380", 389),
    ])
    func minHeightCrossingRespectedEdge(minHeight: String, lastRow: Int) async throws {
        let frame = try await modal(Self.autoHeightTopRespect(minHeight: minHeight), view: Self.contentOfHeight(24))
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == lastRow)
    }

    @Test("a minimum taller than the room between two respected insets stops at both")
    func minHeightCrossingBothRespectedEdges() async throws {
        let frame = try await modal(#"""
        "size": {"width": "100%", "height": "auto", "min_height": "100%"}, "size_relative_to": {"type": "window"},
        "safe_area_insets": {"type": "all", "mode": "respect"}
        """#, view: Self.contentOfHeight(24))
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 365)
    }

    @Test("a percentage minimum is a share of the region when a respected edge shortens the room")
    func percentMinHeightIsShareOfRegion() async throws {
        let shortContent = #"""
        {"type": "linear_layout", "direction": "vertical", \#(Self.redBorder),
         "items": [{"size": {"width": "100%", "height": 20}, "view": {"type": "empty_view"}}]}
        """#
        let frame = try await modal(Self.autoHeightTopRespect(minHeight: #""50%""#), view: shortContent)
        let top = try #require(frame.snapshot.firstRow(x: 200, Self.red))
        let bottom = try #require(frame.snapshot.lastRow(x: 200, Self.red))
        #expect(bottom - top + 1 == 200)
    }

    private static func centredMinHeight(height: String, safeArea: String) -> String {
        #"""
        "size": {"width": "100%", "height": \#(height), "min_height": "80%"}, "size_relative_to": {"type": "window"},
        \#(Self.fill("#0000FF")), \#(safeArea)
        """#
    }

    @Test("a minimum on a declared height shortened by a respected edge keeps the background out of the inset", arguments: [
        #""80%""#,
        #""50%""#,
    ], [
        #""ignore_safe_area": false"#,
        #""safe_area_insets": {"type": "all", "mode": "respect"}"#,
        #""ignore_safe_area": true, "safe_area_insets": {"type": "all", "mode": "respect"}"#,
    ])
    func minHeightOnDeclaredHeightCrossingRespectedEdge(height: String, safeArea: String) async throws {
        let frame = try await modal(
            Self.centredMinHeight(height: height, safeArea: safeArea),
            view: #"{"type": "empty_view"}"#
        )
        #expect(frame.snapshot.firstRow(x: 200, Self.blue) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.blue) == 359)
    }

    private static func centredMinWidth(width: String, safeArea: String) -> String {
        #"""
        "size": {"width": \#(width), "height": "100%", "min_width": "80%"}, "size_relative_to": {"type": "window"},
        \#(Self.fill("#0000FF")), \#(safeArea)
        """#
    }

    @Test("a minimum on a declared width shortened by a respected edge keeps the background out of the inset", arguments: [
        #""80%""#,
        #""50%""#,
    ], [
        #""ignore_safe_area": false"#,
        #""safe_area_insets": {"type": "all", "mode": "respect"}"#,
        #""ignore_safe_area": true, "safe_area_insets": {"type": "all", "mode": "respect"}"#,
    ])
    func minWidthOnDeclaredWidthCrossingRespectedEdge(width: String, safeArea: String) async throws {
        let frame = try await modal(
            Self.centredMinWidth(width: width, safeArea: safeArea),
            view: #"{"type": "empty_view"}"#,
            insets: UIEdgeInsets(top: 0, left: 50, bottom: 0, right: 34)
        )
        #expect(frame.snapshot.firstColumn(y: 200, Self.blue) == 50)
        #expect(frame.snapshot.lastColumn(y: 200, Self.blue) == 359)
    }

    @Test("a minimum larger than a declared height that crosses no inset is honoured")
    func minHeightOnDeclaredHeightClearOfInsets() async throws {
        let frame = try await modal(#"""
        "size": {"width": "100%", "height": "50%", "min_height": "70%"}, "size_relative_to": {"type": "window"},
        \#(Self.fill("#0000FF")), "safe_area_insets": {"type": "all", "mode": "respect"}
        """#, view: #"{"type": "empty_view"}"#)
        #expect(frame.snapshot.firstRow(x: 200, Self.blue) == 60)
        #expect(frame.snapshot.lastRow(x: 200, Self.blue) == 339)
    }

    // MARK: Modal placement change

    @Test("a modal takes its new placement's declared size when a placement change makes it shorter")
    func placementChangeToShorterCard() async throws {
        // The simulator's scene fixes orientation, so dark mode stands in for it as the selector that flips.
        let fullscreen = #""size": {"width": "100%", "height": "100%"}, "ignore_safe_area": true"#
        let card = #"""
        [{"dark_mode": true, "placement": {
          "size": {"width": "80%", "height": "60%", "max_width": 480, "max_height": 520},
          "position": {"horizontal": "center", "vertical": "center"}, "ignore_safe_area": true}}]
        """#
        let portrait = WindowState(size: CGSize(width: 300, height: 400))
        let landscape = WindowState(size: CGSize(width: 400, height: 300), style: .dark)

        // 60% of the landscape window is 180, centred from 60.
        let direct = try await modal(fullscreen, insets: .zero, selectors: card, windowStates: [landscape])
        #expect(direct.snapshot.firstRow(x: 200, Self.red) == 60)
        #expect(direct.snapshot.lastRow(x: 200, Self.red) == 239)

        let rotated = try await modal(fullscreen, insets: .zero, selectors: card, windowStates: [portrait, landscape])
        #expect(rotated.snapshot.firstRow(x: 200, Self.red) == 60)
        #expect(rotated.snapshot.lastRow(x: 200, Self.red) == 239)
    }

    // MARK: Modal background

    @Test("a fullscreen modal shows its shade behind a respected edge")
    func fullscreenModalShowsShade() async throws {
        let frame = try await modal(
            ##"\##(Self.fullSize), "shade_color": {"default": {"type": "hex", "hex": "#0000FF", "alpha": 1}}"##,
            view: #"{"type": "empty_view"}"#
        )
        let topIsShade = frame.snapshot.isColor(200, 10, Self.blue)
        let bottomIsShade = frame.snapshot.isColor(200, 390, Self.blue)
        #expect(topIsShade)
        #expect(bottomIsShade)
    }

    @Test("a respecting item's background color stays inside its frame")
    func respectingBackgroundColorStaysInFrame() async throws {
        let child = #"""
        {"type": "container", "items": [
          {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": "100%"},
           "ignore_safe_area": false,
           "view": {"type": "empty_view", \#(Self.fill("#FF0000"))}}
        ]}
        """#
        let frame = try await modal(#"\#(Self.fullSize), "ignore_safe_area": true"#, view: child)
        #expect(frame.snapshot.firstRow(x: 200, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 200, Self.red) == 365)
    }

    // MARK: Banners

    /// Shows a banner in a window with fixed insets and returns its frame, the window's insets, and the window's pixels.
    ///
    /// Anchoring follows the window's own safe area, so the window's insets are set here rather than taken from the simulator's screen.
    ///
    /// - Parameters:
    ///   - placement: The default placement's members, as JSON.
    ///   - presentationExtra: More presentation members, as JSON with a trailing comma.
    ///   - view: The layout's root view.
    ///   - rootInsets: Extra unsafe areas on the root view controller, which reach the banner's content but not its anchors.
    ///   - firstMeasurement: When set, the banner's content reports this size before the banner reaches the window, as a measurement taken without any insets.
    ///   - windowInsets: The window's unsafe areas.
    ///   - keyboardFrame: When set, a software keyboard is reported at this frame, in window coordinates, once the banner is up.
    /// - Returns: The banner view's frame, the window's size, the window's safe area insets, and the window's pixels.
    private func banner(
        _ placement: String,
        presentationExtra: String = "",
        view: String = SafeAreaInsetsRenderingTest.borderedView,
        rootInsets: UIEdgeInsets = .zero,
        firstMeasurement: CGSize? = nil,
        windowInsets: UIEdgeInsets = SafeAreaInsetsRenderingTest.bannerWindowInsets,
        keyboardFrame: CGRect? = nil
    ) async throws -> (frame: CGRect, window: CGSize, insets: UIEdgeInsets, snapshot: Snapshot) {
        let layout = try JSONDecoder().decode(AirshipLayout.self, from: Data(#"""
        {"version": 1,
         "presentation": {"type": "banner", \#(presentationExtra)"default_placement": {\#(placement)}},
         "view": \#(view)}
        """#.utf8))
        guard case .banner(let presentation) = layout.presentation else {
            Issue.record("expected a banner presentation")
            throw CancellationError()
        }

        let root = UIViewController()
        root.additionalSafeAreaInsets = rootInsets
        let window = FixedInsetsWindow(frame: CGRect(origin: .zero, size: Self.bannerWindowSize))
        window.fixedInsets = windowInsets
        window.rootViewController = root
        window.isHidden = false

        let bannerConstraints = ThomasBannerConstraints(windowSize: window.bounds.size)
        if let firstMeasurement {
            bannerConstraints.updateContentSize(
                firstMeasurement,
                constraints: ViewConstraints(),
                placement: presentation.defaultPlacement
            )
        }
        let banner = ThomasBannerViewController(
            rootView: BannerView(
                presentation: presentation,
                layout: layout,
                thomasEnvironment: ThomasEnvironment(delegate: TestThomasDelegate(), extensions: TestThomasExtensions()),
                bannerConstraints: bannerConstraints,
                onDismiss: {}
            ),
            constraints: bannerConstraints
        )
        root.addChild(banner)
        root.view.addSubview(banner.view)
        banner.didMove(toParent: root)

        for _ in 0..<15 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
        if let keyboardFrame {
            NotificationCenter.default.post(
                name: UIResponder.keyboardWillChangeFrameNotification,
                object: nil,
                userInfo: [UIResponder.keyboardFrameEndUserInfoKey: window.convert(keyboardFrame, to: window.screen.coordinateSpace)]
            )
            for _ in 0..<5 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        let frame = banner.view.convert(banner.view.bounds, to: window)
        let insets = window.safeAreaInsets
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { context in
            window.layer.render(in: context.cgContext)
        }
        window.isHidden = true
        window.rootViewController = nil
        return (frame, window.bounds.size, insets, try Self.snapshot(of: try #require(image.cgImage), size: window.bounds.size))
    }

    /// A window whose safe area is set by the test rather than by the simulator's screen.
    private final class FixedInsetsWindow: UIWindow {
        var fixedInsets: UIEdgeInsets = .zero {
            didSet { safeAreaInsetsDidChange() }
        }
        override var safeAreaInsets: UIEdgeInsets { fixedInsets }
    }

    private static let bannerWindowSize = CGSize(width: 400, height: 800)

    /// The banner tests' unsafe areas: uneven top and bottom, so a centred vertical axis can tell the window's midline from the safe area's.
    private static let bannerWindowInsets = UIEdgeInsets(top: 50, left: 0, bottom: 30, right: 0)

    private static let topBanner = #""size": {"width": "100%", "height": 60}, "position": {"horizontal": "center", "vertical": "top"}"#
    private static let bottomBanner = #""size": {"width": "100%", "height": 60}, "position": {"horizontal": "center", "vertical": "bottom"}"#

    @Test("ignore_safe_area false sizes a banner's percentages against the safe area, and true against the window")
    func bannerBooleanPercentHeight() async throws {
        let half = #""size": {"width": "100%", "height": "50%"}, "position": {"horizontal": "center", "vertical": "top"}"#

        let respecting = try await banner(half)
        try #require(respecting.insets.top > 0 && respecting.insets.bottom > 0)
        #expect(respecting.frame.height == ((respecting.window.height - respecting.insets.top - respecting.insets.bottom) / 2).rounded())
        #expect(respecting.frame.minY == respecting.insets.top)

        let ignoring = try await banner(#"\#(half), "ignore_safe_area": true"#)
        #expect(ignoring.frame.height == (ignoring.window.height / 2).rounded())
        #expect(ignoring.frame.minY == 0)
    }

    @Test("a banner's centred axis centres on the window's midline even when the insets on that axis differ")
    func bannerCentredAxisCentresInWindow() async throws {
        let frame = try await banner(#""size": {"width": 100, "height": "80%"}, "position": {"horizontal": "start", "vertical": "center"}"#)
        try #require(frame.insets.top != frame.insets.bottom)
        #expect(frame.frame.midY == frame.window.height / 2)
        #expect(frame.frame.height == ((frame.window.height - frame.insets.top - frame.insets.bottom) * 0.8).rounded())
    }

    @Test("a full-width banner is as wide as the window whichever way the boolean is set")
    func bannerBooleanSizing() async throws {
        let sideInsets = UIEdgeInsets(top: 0, left: 40, bottom: 0, right: 30)

        let respecting = try await banner(Self.topBanner, rootInsets: sideInsets)
        try #require(respecting.insets.top > 0)
        #expect(respecting.frame.width == respecting.window.width)
        #expect(respecting.frame.minY == respecting.insets.top)

        let ignoring = try await banner(#"\#(Self.topBanner), "ignore_safe_area": true"#, rootInsets: sideInsets)
        #expect(ignoring.frame.width == ignoring.window.width)
        #expect(ignoring.frame.minY == 0)
    }

    @Test("a centred full-width banner with horizontal cascade edges is as wide as the window")
    func bannerCascadeKeepsWindowWidth() async throws {
        let frame = try await banner(
            #"\#(Self.topBanner), "safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "respect", "start": "cascade", "end": "cascade"}"#,
            rootInsets: UIEdgeInsets(top: 0, left: 40, bottom: 0, right: 30)
        )
        #expect(frame.frame.width == frame.window.width)
    }

    @Test("a banner sized relative to the safe area takes its percentages of the safe area")
    func bannerSizeRelativeToSafeArea() async throws {
        let full = try await banner(#"""
        "size": {"width": "100%", "height": "100%"}, "position": {"horizontal": "center", "vertical": "top"},
        "size_relative_to": {"type": "safe_area"}
        """#)
        try #require(full.insets.top > 0 && full.insets.bottom > 0)
        #expect(full.frame.minY == full.insets.top)
        #expect(full.frame.height == full.window.height - full.insets.top - full.insets.bottom)
    }

    @Test("a banner keeps clear of the edge it is anchored to only when that edge respects the safe area")
    func bannerAnchoredEdge() async throws {
        let topIgnore = try await banner(
            #"\#(Self.topBanner), "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "per_edge", "top": "ignore", "bottom": "respect", "start": "respect", "end": "respect"}"#
        )
        try #require(topIgnore.insets.top > 0 && topIgnore.insets.bottom > 0)
        #expect(topIgnore.frame.minY == 0)

        let bottomCascade = try await banner(
            #"\#(Self.bottomBanner), "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "cascade", "start": "respect", "end": "respect"}"#
        )

        let defaultRegionIgnore = try await banner(#"\#(Self.topBanner), "safe_area_insets": {"type": "per_edge", "top": "ignore", "bottom": "respect", "start": "respect", "end": "respect"}"#)
        #expect(defaultRegionIgnore.frame.minY == defaultRegionIgnore.insets.top)
        #expect(bottomCascade.frame.maxY == bottomCascade.window.height)

        let bottomRespect = try await banner(
            #"\#(Self.bottomBanner), "ignore_safe_area": true, "safe_area_insets": {"type": "per_edge", "top": "cascade", "bottom": "respect", "start": "respect", "end": "respect"}"#
        )
        #expect(bottomRespect.frame.maxY == bottomRespect.window.height - bottomRespect.insets.bottom)
    }

    @Test("a full-width banner keeps clear of respected side insets", arguments: [
        #""ignore_safe_area": false"#,
        #""size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "respect"}"#
    ])
    func fullWidthBannerKeepsClearOfSides(safeArea: String) async throws {
        let insets = UIEdgeInsets(top: 50, left: 40, bottom: 30, right: 30)
        let frame = try await banner(#"\#(Self.topBanner), \#(safeArea)"#, windowInsets: insets)
        #expect(frame.frame.minX == insets.left)
        #expect(frame.frame.maxX == frame.window.width - insets.right)
    }

    @Test("in the window region a banner's margin counts toward each respected inset it reaches")
    func bannerMarginCountsTowardRespectedInset() async throws {
        let insets = UIEdgeInsets(top: 50, left: 40, bottom: 30, right: 30)
        let respect = #""size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "respect"}"#

        let top = try await banner(#"\#(Self.topBanner), \#(respect), "margin": {"top": 10, "start": 10, "end": 50}"#, windowInsets: insets)
        #expect(top.frame.minY == insets.top)
        #expect(top.frame.minX == insets.left)
        #expect(top.frame.maxX == top.window.width - 50)

        let pastInset = try await banner(#"\#(Self.topBanner), \#(respect), "margin": {"top": 70}"#, windowInsets: insets)
        #expect(pastInset.frame.minY == 70)

        let bottom = try await banner(#"\#(Self.bottomBanner), \#(respect), "margin": {"bottom": 10}"#, windowInsets: insets)
        #expect(bottom.frame.maxY == bottom.window.height - insets.bottom)

        let start = try await banner(
            #""size": {"width": 100, "height": 60}, "position": {"horizontal": "start", "vertical": "center"}, \#(respect), "margin": {"start": 10}"#,
            windowInsets: insets
        )
        #expect(start.frame.minX == insets.left)

        let fullHeight = try await banner(
            #""size": {"width": "100%", "height": "100%"}, "position": {"horizontal": "center", "vertical": "top"}, \#(respect), "margin": {"top": 10}"#,
            windowInsets: insets
        )
        #expect(fullHeight.frame.minY == insets.top)
        #expect(fullHeight.frame.maxY == fullHeight.window.height - insets.bottom)
    }

    @Test("a respecting bottom banner in the window region sits above the keyboard by its margin, and never below the safe area")
    func respectingBottomBannerWithKeyboard() async throws {
        let placement = #"\#(Self.bottomBanner), "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "respect"}, "margin": {"bottom": 10}"#
        let width = Self.bannerWindowSize.width
        let height = Self.bannerWindowSize.height

        let keyboard = CGRect(x: 0, y: 500, width: width, height: height - 500)
        let lifted = try await banner(placement, keyboardFrame: keyboard)
        #expect(lifted.frame.maxY == keyboard.minY - 10)

        let shortKeyboard = CGRect(x: 0, y: height - 15, width: width, height: 15)
        let floored = try await banner(placement, keyboardFrame: shortKeyboard)
        #expect(floored.frame.maxY == floored.window.height - floored.insets.bottom)
    }

    @Test("in the safe area region a banner's margin is measured from the safe area")
    func bannerMarginInSafeAreaRegion() async throws {
        let frame = try await banner(#"\#(Self.topBanner), "ignore_safe_area": false, "margin": {"top": 10}"#)
        #expect(frame.frame.minY == frame.insets.top + 10)
    }

    @Test("a centred banner that doesn't fill its width centres in the window")
    func centredPartialWidthBannerCentresInWindow() async throws {
        let frame = try await banner(
            #""size": {"width": "60%", "height": 60}, "position": {"horizontal": "center", "vertical": "top"}, "size_relative_to": {"type": "window"}"#,
            windowInsets: UIEdgeInsets(top: 50, left: 40, bottom: 30, right: 30)
        )
        #expect(frame.frame.width == frame.window.width * 0.6)
        #expect(frame.frame.midX == frame.window.width / 2)
    }

    @Test("a top banner keeps clear of the top inset but not the bottom one")
    func topBannerDoesNotKeepClearOfBottom() async throws {
        let frame = try await banner(
            #""size": {"width": "100%", "height": "92%"}, "position": {"horizontal": "center", "vertical": "top"}, "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "respect"}"#
        )
        #expect(frame.frame.minY == frame.insets.top)
        #expect(frame.frame.height == (frame.window.height * 0.92).rounded())
        #expect(frame.frame.maxY > frame.window.height - frame.insets.bottom)
    }

    @Test("a bottom banner sits above the software keyboard unless it slides over the top", arguments: [
        #""ignore_safe_area": false"#,
        #""size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "auto"}"#
    ])
    func bottomBannerClearsKeyboard(safeArea: String) async throws {
        let keyboard = CGRect(x: 0, y: 500, width: Self.bannerWindowSize.width, height: 300)

        let lifted = try await banner(#"\#(Self.bottomBanner), \#(safeArea)"#, keyboardFrame: keyboard)
        #expect(lifted.frame.maxY == keyboard.minY)

        let top = try await banner(#"\#(Self.topBanner), \#(safeArea)"#, keyboardFrame: keyboard)
        #expect(top.frame.minY == (safeArea.contains("auto") ? 0 : top.insets.top))
    }

    @Test("a bottom banner set to let the keyboard slide over the top stays at the bottom edge")
    func bottomBannerOverTheTop() async throws {
        let keyboard = CGRect(x: 0, y: 500, width: Self.bannerWindowSize.width, height: 300)
        let frame = try await banner(Self.bottomBanner, presentationExtra: #""ios": {"keyboard_avoidance": "over_the_top"}, "#, keyboardFrame: keyboard)
        #expect(frame.frame.maxY == frame.window.height - frame.insets.bottom)
    }

    /// A container with a red item at its top start corner and a blue one at its bottom end corner, both respecting the safe area.
    private static let cornerItems = #"""
    {"type": "container", "items": [
      {"position": {"horizontal": "start", "vertical": "top"}, "size": {"width": 20, "height": 20},
       "view": {"type": "empty_view", \#(Self.fill("#FF0000"))}},
      {"position": {"horizontal": "end", "vertical": "bottom"}, "size": {"width": 20, "height": 20},
       "view": {"type": "empty_view", \#(Self.fill("#0000FF"))}}
    ]}
    """#

    @Test("a banner's cascade edges hand down the window's insets whether or not the banner reaches them")
    func bannerHandsDownWindowInsets() async throws {
        let insets = UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0)
        let tall = #""size": {"width": "100%", "height": 200}, "position": {"horizontal": "center", "vertical": "top"}, "ignore_safe_area": true"#

        let frame = try await banner(tall, view: Self.cornerItems, windowInsets: insets)
        #expect(frame.frame.minY == 0)
        #expect(frame.snapshot.firstRow(x: 10, Self.red) == 50)
        #expect(frame.snapshot.lastRow(x: 390, Self.blue) == 200 - 34 - 1)

        let margin = try await banner(#"\#(tall), "margin": {"top": 20}"#, view: Self.cornerItems, windowInsets: insets)
        #expect(margin.frame.minY == 20)
        #expect(margin.snapshot.firstRow(x: 10, Self.red) == 20 + 50)
    }

    @Test("a centred partial-width banner hands down the side insets it doesn't reach")
    func partialWidthBannerHandsDownSideInsets() async throws {
        let frame = try await banner(
            #""size": {"width": "80%", "height": 100}, "position": {"horizontal": "center", "vertical": "top"}, "ignore_safe_area": true"#,
            view: Self.cornerItems,
            windowInsets: UIEdgeInsets(top: 50, left: 20, bottom: 34, right: 10)
        )
        #expect(frame.frame.minX == 40)
        #expect(frame.frame.maxX == 360)
        #expect(frame.snapshot.firstColumn(y: 60, Self.red) == 40 + 20)
        #expect(frame.snapshot.lastColumn(y: 55, Self.blue) == 360 - 10 - 1)
    }

    @Test("a top banner whose view lies wholly inside the top inset still hands that inset down and fills it with its background")
    func autoTopBannerInsideItsInset() async throws {
        let content = #"""
        {"type": "container", "items": [
          {"position": {"horizontal": "center", "vertical": "center"}, "size": {"width": "100%", "height": 48},
           "safe_area_insets": {"type": "all", "mode": "respect"},
           "view": {"type": "empty_view", \#(Self.fill("#FF0000"))}}
        ]}
        """#
        let frame = try await banner(
            #"""
            "size": {"width": "100%", "height": "auto"}, "position": {"horizontal": "center", "vertical": "top"},
            "ignore_safe_area": true, "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "auto"},
            \#(Self.fill("#0000FF"))
            """#,
            view: content,
            firstMeasurement: CGSize(width: Self.bannerWindowSize.width, height: 48)
        )
        let top = Int(frame.insets.top)
        let x = Int(frame.window.width / 2)
        try #require(top > 0)
        #expect(frame.frame.minY == 0)
        let insetIsBackground = (0..<top).allSatisfy { frame.snapshot.isColor(x, $0, Self.blue) }
        #expect(insetIsBackground)
        #expect(frame.snapshot.firstRow(x: x, Self.red) == top)
        #expect(frame.snapshot.lastRow(x: x, Self.red) == top + 47)
    }

    @Test("the keyboard tracker forgets the keyboard's frame once it hides")
    func keyboardTrackerForgetsHiddenKeyboard() async throws {
        let tracker = ThomasKeyboardTracker()
        tracker.start()
        let keyboard = CGRect(x: 0, y: 500, width: 400, height: 300)

        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: keyboard]
        )
        await Task.yield()
        #expect(tracker.frame == keyboard)

        NotificationCenter.default.post(name: UIResponder.keyboardDidHideNotification, object: nil)
        await Task.yield()
        #expect(tracker.frame == nil)
    }
}

#endif
