/* Copyright Airship and Contributors */

import Foundation
import SwiftUI
import Testing

@_spi(AirshipInternal) import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

@MainActor
@Suite("Safe area insets")
struct ThomasSafeAreaInsetsTest {

    private static let insets = EdgeInsets(top: 50, leading: 20, bottom: 34, trailing: 10)

    private func decode<T: Decodable>(_ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func modalPlacement(_ members: String) throws -> ThomasPresentationInfo.Modal.Placement {
        let modal: ThomasPresentationInfo.Modal = try decode(#"{"type": "modal", "default_placement": {\#(members)}}"#)
        return modal.defaultPlacement
    }

    private func bannerPlacement(_ members: String) throws -> ThomasPresentationInfo.Banner.Placement {
        let banner: ThomasPresentationInfo.Banner = try decode(#"{"type": "banner", "default_placement": {\#(members)}}"#)
        return banner.defaultPlacement
    }

    private func item(_ extra: String) throws -> ThomasViewInfo.Container.Item {
        try decode(#"""
        {"position": {"horizontal": "end", "vertical": "top"}, "size": {"width": 48, "height": 48},
         "view": {"type": "empty_view"}, \#(extra)}
        """#)
    }

    private static let full = #""size": {"width": "100%", "height": "100%"}"#

    // MARK: Decoding

    @Test("a placement decodes safe_area_insets and size_relative_to, and one without them decodes as before")
    func placementDecoding() throws {
        let modal: ThomasPresentationInfo.Modal = try decode(#"""
        {"type": "modal",
         "default_placement": {\#(Self.full), "ignore_safe_area": true,
           "safe_area_insets": {"type": "per_edge", "top": "cascade", "bottom": "respect", "start": "respect", "end": "respect"},
           "size_relative_to": {"type": "safe_area"}},
         "placement_selectors": [{"window_size": "large", "placement": {"size": {"width": "60%", "height": "50%"}}}]}
        """#)
        #expect(modal.defaultPlacement.safeAreaInsets == .insets(.perEdge(top: .cascade, bottom: .respect, start: .respect, end: .respect)))
        #expect(modal.defaultPlacement.sizeRelativeTo == .safeArea)
        let selector = try #require(modal.placementSelectors?.first?.placement)
        #expect(selector.safeAreaInsets == nil)
        #expect(selector.sizeRelativeTo == nil)
        #expect(selector.safeArea.modes == .respectAll)
        #expect(selector.safeArea.region == .safeArea)
    }

    @Test("a banner placement decodes safe_area_insets and size_relative_to")
    func bannerPlacementDecoding() throws {
        let placement = try bannerPlacement(#"""
        "size": {"width": "100%", "height": "auto"}, "position": {"horizontal": "center", "vertical": "top"},
        "safe_area_insets": {"type": "per_edge", "top": "ignore", "bottom": "respect", "start": "respect", "end": "respect"}, "size_relative_to": {"type": "window"}
        """#)
        #expect(placement.safeArea.modes == .init(top: .ignore, bottom: .respect, leading: .respect, trailing: .respect))
        #expect(placement.safeArea.region == .window)
    }

    @Test("a container item decodes safe_area_insets and survives an encode and decode")
    func itemDecoding() throws {
        let plain = try item(#""ignore_safe_area": true"#)
        #expect(plain.safeAreaInsets == nil)

        let original = try item(#""safe_area_insets": {"type": "per_edge", "top": "respect", "bottom": "respect", "start": "cascade", "end": "respect"}"#)
        #expect(original.safeAreaInsets == .perEdge(top: .respect, bottom: .respect, start: .cascade, end: .respect))
        let decoded: ThomasViewInfo.Container.Item = try decode(String(decoding: JSONEncoder().encode(original), as: UTF8.self))
        #expect(decoded == original)
    }

    // MARK: Modes

    @Test("without safe_area_insets the boolean applies to all four edges")
    func booleanPath() {
        #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: true, insets: nil) == .cascadeAll)
        #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: false, insets: nil) == .respectAll)
        #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: nil, insets: nil) == .respectAll)
    }

    @Test("all applies its mode to every edge, and a missing mode is respect")
    func allMode() throws {
        for mode in ["respect", "cascade", "ignore"] {
            let insets: ThomasSafeAreaInsets = try decode(#"{"type": "all", "mode": "\#(mode)"}"#)
            #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: nil, insets: insets) == .init(all: .init(rawValue: mode)!))
        }
        let missing: ThomasSafeAreaInsets = try decode(#"{"type": "all"}"#)
        #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: true, insets: missing) == .respectAll)
    }

    @Test("a setting wins over the boolean")
    func settingWinsOverBoolean() throws {
        let top: ThomasSafeAreaInsets = try decode(#"{"type": "per_edge", "top": "cascade", "bottom": "respect", "start": "respect", "end": "respect"}"#)
        let expected = ThomasSafeAreaInsets.Resolved(top: .cascade, bottom: .respect, leading: .respect, trailing: .respect)
        #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: true, insets: top) == expected)
        #expect(ThomasSafeAreaInsets.resolve(ignoreSafeArea: false, insets: top) == expected)
    }

    @Test("respect consumes an edge, cascade hands it down, and ignore does neither")
    func passedDownAndConsumed() {
        let modes = ThomasSafeAreaInsets.Resolved(top: .cascade, bottom: .ignore, leading: .respect, trailing: .ignore)
        #expect(modes.passedDown(Self.insets) == EdgeInsets(top: 50, leading: 0, bottom: 0, trailing: 0))
        #expect(modes.consumed(Self.insets) == EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 0))
    }

    // MARK: Region

    @Test("size_relative_to picks the region, and without it the boolean does for a modal")
    func modalRegion() throws {
        #expect(try modalPlacement(Self.full).safeArea.region == .safeArea)
        #expect(try modalPlacement(#"\#(Self.full), "ignore_safe_area": true"#).safeArea.region == .window)
        #expect(try modalPlacement(#"\#(Self.full), "size_relative_to": {"type": "window"}"#).safeArea.region == .window)
        #expect(try modalPlacement(#"\#(Self.full), "ignore_safe_area": true, "size_relative_to": {"type": "safe_area"}"#).safeArea.region == .safeArea)
    }

    @Test("size_relative_to picks the region, and without it the boolean does for a banner")
    func bannerRegion() throws {
        let position = #""size": {"width": "100%", "height": 60}, "position": {"horizontal": "center", "vertical": "top"}"#
        #expect(try bannerPlacement(position).safeArea.region == .safeArea)
        #expect(try bannerPlacement(#"\#(position), "size_relative_to": {"type": "window"}"#).safeArea.region == .window)
        #expect(try bannerPlacement(#"\#(position), "ignore_safe_area": true"#).safeArea.region == .window)
        #expect(try bannerPlacement(#"\#(position), "size_relative_to": {"type": "safe_area"}"#).safeArea.region == .safeArea)
    }

    @Test("the region extends past the safe area only when it is the window")
    func regionExtension() throws {
        #expect(try modalPlacement(#"\#(Self.full), "ignore_safe_area": true"#).safeArea.regionExtension(Self.insets) == Self.insets)
        #expect(try modalPlacement(Self.full).safeArea.regionExtension(Self.insets) == EdgeInsets())
    }

    @Test("constraints for the window region add the insets to the safe size and hand down what they're given")
    func windowConstraints() {
        let constraints = ViewConstraints(
            size: CGSize(width: 370, height: 316),
            extendedBy: Self.insets,
            safeAreaInsets: EdgeInsets(top: 50, leading: 0, bottom: 0, trailing: 0)
        )
        #expect(constraints.width == 400)
        #expect(constraints.height == 400)
        #expect(constraints.safeAreaInsets == EdgeInsets(top: 50, leading: 0, bottom: 0, trailing: 0))
    }

    @Test("explicit cascade hands down only what the region leaves uncovered, ignoring margins")
    func cascadeHandsDownUncovered() throws {
        let window = try modalPlacement(#"""
        \#(Self.full), "margin": {"top": 20}, "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "all", "mode": "cascade"}
        """#).safeArea
        #expect(window.handedDown(Self.insets, frameDistance: nil) == Self.insets)

        let safeArea = try modalPlacement(#"""
        \#(Self.full), "size_relative_to": {"type": "safe_area"}, "safe_area_insets": {"type": "all", "mode": "cascade"}
        """#).safeArea
        #expect(safeArea.handedDown(Self.insets, frameDistance: nil) == EdgeInsets())
    }

    // MARK: Auto

    @Test("auto on a fullscreen modal reaches every edge and hands down what the region leaves uncovered")
    func autoFullscreen() throws {
        let window = try modalPlacement(#"\#(Self.full), "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#).safeArea
        #expect(window.modes == .cascadeAll)
        #expect(window.handedDown(Self.insets, frameDistance: nil) == Self.insets)

        let safeArea = try modalPlacement(#"\#(Self.full), "safe_area_insets": {"type": "auto"}"#).safeArea
        #expect(safeArea.modes == .cascadeAll)
        #expect(safeArea.handedDown(Self.insets, frameDistance: nil) == EdgeInsets())
    }

    @Test("auto on a centred card hands nothing down until its size is known")
    func autoCentredCard() throws {
        let card = try modalPlacement(#""size": {"width": "60%", "height": "60%"}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#).safeArea
        #expect(card.modes == .cascadeAll)
        #expect(card.handedDown(Self.insets, frameDistance: nil) == EdgeInsets())
    }

    @Test("auto hands down how far the frame reaches into each inset, and is never clipped")
    func autoOverlap() throws {
        let window = CGSize(width: 390, height: 844)
        let insets = EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0)
        func handed(_ height: String) throws -> EdgeInsets {
            let safeArea = try modalPlacement(#"""
            "size": {"width": "100%", "height": "\#(height)"}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
            """#).safeArea
            // Rounded, as `contentConstraints` rounds the length a modal is laid out at.
            let frame = CGSize(width: 390, height: (844 * (Double(height.dropLast())! / 100)).rounded())
            #expect(safeArea.intrusion(frame: frame, window: window, insets: insets, horizontal: .center, vertical: .center) == EdgeInsets())
            return safeArea.handedDown(insets, frameDistance: safeArea.frameDistance(frame: frame, window: window))
        }

        let full = try handed("100%")
        #expect(full == EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0))
        let nearlyFull = try handed("99%")
        #expect(nearlyFull == EdgeInsets(top: 46, leading: 0, bottom: 30, trailing: 0))
        let ninety = try handed("90%")
        #expect(ninety == EdgeInsets(top: 8, leading: 0, bottom: 0, trailing: 0))
        #expect(try handed("50%") == EdgeInsets())
    }

    @Test("auto places the frame by its anchors and margins when measuring its distance")
    func autoFrameDistance() throws {
        let pinned = try modalPlacement(#"""
        "size": {"width": "100%", "height": 300}, "position": {"horizontal": "center", "vertical": "top"},
        "margin": {"top": 10}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
        """#).safeArea
        let distance = pinned.frameDistance(frame: CGSize(width: 390, height: 300), window: CGSize(width: 390, height: 844))
        #expect(distance == EdgeInsets(top: 10, leading: 0, bottom: 534, trailing: 0))
        #expect(pinned.handedDown(EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0), frameDistance: distance)
            == EdgeInsets(top: 40, leading: 0, bottom: 0, trailing: 0))
    }

    @Test("auto on a top-pinned modal reaches the top, and the sides only when it fills them")
    func autoTopPinned() throws {
        let pinned = try modalPlacement(#"""
        "size": {"width": "100%", "height": 100}, "position": {"horizontal": "center", "vertical": "top"},
        "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
        """#).safeArea
        #expect(pinned.modes == .cascadeAll)
        #expect(pinned.handedDown(Self.insets, frameDistance: nil) == EdgeInsets(top: 50, leading: 20, bottom: 0, trailing: 10))

        let narrow = try modalPlacement(#"""
        "size": {"width": "80%", "height": 100}, "position": {"horizontal": "start", "vertical": "top"},
        "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
        """#).safeArea
        #expect(narrow.handedDown(Self.insets, frameDistance: nil) == EdgeInsets(top: 50, leading: 20, bottom: 0, trailing: 0))
    }

    @Test("auto takes the margin out of what a reached edge hands down, and never hands down less than zero")
    func autoMarginSubtraction() throws {
        let margined = try modalPlacement(#"""
        "size": {"width": "100%", "height": 100}, "position": {"horizontal": "center", "vertical": "top"},
        "margin": {"top": 20, "start": 30}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
        """#).safeArea
        #expect(margined.handedDown(Self.insets, frameDistance: nil) == EdgeInsets(top: 30, leading: 0, bottom: 0, trailing: 10))
    }

    @Test("auto respects only the free edges of an axis sized to its content")
    func autoContentSizedAxes() throws {
        func modes(_ size: String, position: String = "") throws -> ThomasSafeAreaInsets.Resolved {
            try modalPlacement(#""size": {\#(size)}\#(position), "safe_area_insets": {"type": "auto"}"#).safeArea.modes
        }
        #expect(try modes(#""width": "100%", "height": "100%", "max_height": "90%""#) == .cascadeAll)
        #expect(try modes(#""width": "100%", "height": "auto", "aspect_ratio": 1"#) == .cascadeAll)
        #expect(try modes(#""width": "100%", "height": "auto""#) == .init(top: .respect, bottom: .respect, leading: .cascade, trailing: .cascade))
        #expect(try modes(#""width": "auto", "height": 100"#, position: #", "position": {"horizontal": "start", "vertical": "center"}"#)
            == .init(top: .cascade, bottom: .cascade, leading: .cascade, trailing: .respect))
    }

    @Test("before its size is known, auto hands down only on edges the frame reaches")
    func autoReachedFallback() throws {
        func handed(_ size: String) throws -> EdgeInsets {
            try modalPlacement(#""size": {\#(size)}, "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}"#)
                .safeArea.handedDown(Self.insets, frameDistance: nil)
        }
        #expect(try handed(#""width": "100%", "height": "100%", "max_height": "120%""#) == Self.insets)
        #expect(try handed(#""width": "100%", "height": "100%", "max_height": "90%""#) == EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 10))
        #expect(try handed(#""width": "100%", "height": "100%", "aspect_ratio": 1"#) == EdgeInsets())
    }

    @Test("auto on a bottom-anchored auto-height modal reaches only the bottom and the sides it fills")
    func autoBottomAnchoredAutoHeight() throws {
        let sheet = try modalPlacement(#"""
        "size": {"width": "100%", "height": "auto"}, "position": {"horizontal": "center", "vertical": "bottom"},
        "ignore_safe_area": true, "safe_area_insets": {"type": "auto"}
        """#).safeArea
        #expect(sheet.modes == .init(top: .respect, bottom: .cascade, leading: .cascade, trailing: .cascade))
        #expect(sheet.handedDown(Self.insets, frameDistance: nil) == EdgeInsets(top: 0, leading: 20, bottom: 34, trailing: 10))
    }

    @Test("auto on a banner with a declared height passes on every edge")
    func autoBanner() throws {
        let banner = try bannerPlacement(#"""
        "size": {"width": "100%", "height": 60}, "position": {"horizontal": "center", "vertical": "bottom"},
        "safe_area_insets": {"type": "auto"}
        """#).safeArea
        #expect(banner.modes == .cascadeAll)
    }

    // MARK: Respect clipping

    @Test("a respected edge moves in only the side of a window-sized frame that reaches its inset")
    func intrusion() throws {
        let window = CGSize(width: 400, height: 400)
        let insets = EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0)

        let full = try modalPlacement(#"\#(Self.full), "size_relative_to": {"type": "window"}"#).safeArea
        #expect(full.intrusion(frame: window, window: window, insets: insets, horizontal: .center, vertical: .center)
            == EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0))

        // A 200-tall centred frame spans 100...300, clear of both insets.
        #expect(full.intrusion(frame: CGSize(width: 400, height: 200), window: window, insets: insets, horizontal: .center, vertical: .center)
            == EdgeInsets())

        // Pinned to the top, the frame's top moves in and its bottom stays.
        #expect(full.intrusion(frame: CGSize(width: 400, height: 100), window: window, insets: insets, horizontal: .center, vertical: .start)
            == EdgeInsets(top: 50, leading: 0, bottom: 0, trailing: 0))

        // A centred 360-tall frame spans 20...380: only its top crosses an inset, so only its top moves in.
        let topOnly = EdgeInsets(top: 50, leading: 0, bottom: 0, trailing: 0)
        #expect(full.intrusion(frame: CGSize(width: 400, height: 360), window: window, insets: topOnly, horizontal: .center, vertical: .center)
            == EdgeInsets(top: 30, leading: 0, bottom: 0, trailing: 0))

        let topCascade = try modalPlacement(#"""
        \#(Self.full), "size_relative_to": {"type": "window"}, "safe_area_insets": {"type": "per_edge", "top": "cascade", "bottom": "respect", "start": "respect", "end": "respect"}
        """#).safeArea
        #expect(topCascade.intrusion(frame: window, window: window, insets: insets, horizontal: .center, vertical: .center)
            == EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0))

        let safeArea = try modalPlacement(Self.full).safeArea
        #expect(safeArea.intrusion(frame: window, window: window, insets: insets, horizontal: .center, vertical: .center) == EdgeInsets())
    }

    // MARK: Item constraints

    @Test("a child consumes respected edges as margin, hands cascade edges down, and drops ignore edges")
    func childConstraintsPerEdge() {
        let parent = ViewConstraints(width: 400, height: 800, safeAreaInsets: Self.insets)
        let size = ThomasSize(width: .percent(100), height: .percent(100))

        let child = parent.childConstraints(
            size,
            margin: nil,
            safeAreaModes: .init(top: .cascade, bottom: .respect, leading: .respect, trailing: .ignore)
        )
        #expect(child.width == 380)
        #expect(child.height == 766)
        #expect(child.safeAreaInsets == EdgeInsets(top: 50, leading: 0, bottom: 0, trailing: 0))

        let respect = parent.childConstraints(size, margin: nil, safeAreaModes: .respectAll)
        #expect(respect.width == 370)
        #expect(respect.height == 716)
        #expect(respect.safeAreaInsets == EdgeInsets())

        let cascade = parent.childConstraints(size, margin: nil, safeAreaModes: .cascadeAll)
        #expect(cascade.width == 400)
        #expect(cascade.safeAreaInsets == Self.insets)

        let ignore = parent.childConstraints(size, margin: nil, safeAreaModes: .ignoreAll)
        #expect(ignore.width == 400)
        #expect(ignore.safeAreaInsets == EdgeInsets())
    }
}
