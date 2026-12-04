/* Copyright Airship and Contributors */

import Foundation
import SwiftUI

/// A container item's `safe_area_insets` setting: how it treats the device's unsafe areas, for all
/// edges at once or per edge.
enum ThomasSafeAreaInsets: ThomasSerializable {

    /// What an edge does with its unsafe area.
    enum Mode: String, Codable, Sendable {
        /// The frame stays out of the unsafe area and children receive no inset.
        case respect
        /// The frame is left where it is placed and children receive the inset.
        case cascade
        /// The frame is left where it is placed and children receive no inset.
        case ignore
    }

    case all(Mode)
    case perEdge(top: Mode, bottom: Mode, start: Mode, end: Mode)

    private enum CodingKeys: String, CodingKey {
        case type
        case mode
        case top
        case bottom
        case start
        case end
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        func mode(_ key: CodingKeys) throws -> Mode? {
            try container.decodeIfPresent(Mode.self, forKey: key)
        }

        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "all":
            self = .all(try mode(.mode) ?? .respect)
        case "per_edge":
            self = .perEdge(
                top: try container.decode(Mode.self, forKey: .top),
                bottom: try container.decode(Mode.self, forKey: .bottom),
                start: try container.decode(Mode.self, forKey: .start),
                end: try container.decode(Mode.self, forKey: .end)
            )
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Invalid safe_area_insets type: \(type)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .all(let mode):
            try container.encode("all", forKey: .type)
            try container.encode(mode.rawValue, forKey: .mode)
        case .perEdge(let top, let bottom, let start, let end):
            try container.encode("per_edge", forKey: .type)
            try container.encode(top.rawValue, forKey: .top)
            try container.encode(bottom.rawValue, forKey: .bottom)
            try container.encode(start.rawValue, forKey: .start)
            try container.encode(end.rawValue, forKey: .end)
        }
    }

    /// Every edge's mode. `leading` and `trailing` are `start` and `end`.
    struct Resolved: Equatable, Sendable {
        var top: Mode
        var bottom: Mode
        var leading: Mode
        var trailing: Mode

        static let respectAll = Resolved(all: .respect)
        static let cascadeAll = Resolved(all: .cascade)
        static let ignoreAll = Resolved(all: .ignore)

        init(top: Mode, bottom: Mode, leading: Mode, trailing: Mode) {
            self.top = top
            self.bottom = bottom
            self.leading = leading
            self.trailing = trailing
        }

        init(all mode: Mode) {
            self.init(top: mode, bottom: mode, leading: mode, trailing: mode)
        }

        /// Returns `insets` with every edge that is not `cascade` zeroed: what children receive.
        ///
        /// - Parameter insets: The insets received.
        /// - Returns: The insets handed down.
        func passedDown(_ insets: EdgeInsets) -> EdgeInsets {
            EdgeInsets(
                top: top == .cascade ? insets.top : 0,
                leading: leading == .cascade ? insets.leading : 0,
                bottom: bottom == .cascade ? insets.bottom : 0,
                trailing: trailing == .cascade ? insets.trailing : 0
            )
        }

        /// Returns `insets` with every edge that is not `respect` zeroed: what the frame keeps clear of.
        ///
        /// - Parameter insets: The insets received.
        /// - Returns: The insets kept clear of.
        func consumed(_ insets: EdgeInsets) -> EdgeInsets {
            EdgeInsets(
                top: top == .respect ? insets.top : 0,
                leading: leading == .respect ? insets.leading : 0,
                bottom: bottom == .respect ? insets.bottom : 0,
                trailing: trailing == .respect ? insets.trailing : 0
            )
        }
    }

    /// Resolves an item's modes, or a placement's when its setting isn't `auto`.
    ///
    /// `all` or `per_edge` wins over the boolean. Without a setting, the
    /// boolean applies to all four edges: true is `cascade`, false is `respect`.
    ///
    /// - Parameters:
    ///   - ignoreSafeArea: The `ignore_safe_area` boolean.
    ///   - insets: The `safe_area_insets` setting, if any.
    /// - Returns: The resolved modes.
    static func resolve(ignoreSafeArea: Bool?, insets: ThomasSafeAreaInsets?) -> Resolved {
        switch insets {
        case .all(let mode):
            return Resolved(all: mode)
        case .perEdge(let top, let bottom, let start, let end):
            return Resolved(top: top, bottom: bottom, leading: start, trailing: end)
        case nil:
            return ignoreSafeArea == true ? .cascadeAll : .respectAll
        }
    }
}

/// A modal or banner placement's `safe_area_insets` setting: an item's setting, or `auto` to decide
/// each edge from the placement's geometry.
enum ThomasPlacementSafeAreaInsets: ThomasSerializable {
    case insets(ThomasSafeAreaInsets)
    case auto

    private enum CodingKeys: String, CodingKey {
        case type
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if try container.decode(String.self, forKey: .type) == "auto" {
            self = .auto
        } else {
            self = .insets(try ThomasSafeAreaInsets(from: decoder))
        }
    }

    func encode(to encoder: any Encoder) throws {
        switch self {
        case .insets(let insets):
            try insets.encode(to: encoder)
        case .auto:
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode("auto", forKey: .type)
        }
    }
}

/// The `size_relative_to` setting: what a placement's percentages, position and margins resolve inside.
enum ThomasSizeRelativeTo: ThomasSerializable {
    case window
    case safeArea

    private enum CodingKeys: String, CodingKey {
        case type
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "window": self = .window
        case "safe_area": self = .safeArea
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Invalid size_relative_to type: \(type)")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .window: try container.encode("window", forKey: .type)
        case .safeArea: try container.encode("safe_area", forKey: .type)
        }
    }
}

/// A modal or banner placement's resolved safe area: the region it is sized in and each edge's mode.
struct ThomasPlacementSafeArea: Equatable, Sendable {

    /// The space a placement's percentages, position and margins resolve inside.
    enum Region: Equatable, Sendable {
        case window
        case safeArea
    }

    /// Where a placement sits along one axis.
    enum Anchor: Equatable, Sendable {
        case start
        case center
        case end
    }

    let region: Region
    /// Each edge's mode, with an `auto` edge already resolved to `cascade` or `respect`.
    let modes: ThomasSafeAreaInsets.Resolved
    let isAuto: Bool
    /// Where the placement sits horizontally.
    let horizontal: Anchor
    /// Where the placement sits vertically.
    let vertical: Anchor
    /// Whether the declared width fills its axis: exactly `100%`, no smaller maximum, and no aspect ratio.
    let fillsWidth: Bool
    /// Whether the declared height fills its axis: exactly `100%`, no smaller maximum, and no aspect ratio.
    let fillsHeight: Bool
    /// The placement's margins, which an `auto` edge takes out of what it hands down.
    let margin: EdgeInsets

    /// Resolves a placement's region and edge modes.
    ///
    /// Without `size_relative_to`, the region is `defaultRegion`. Under `auto` every edge is `cascade`,
    /// except the free edges of an axis sized to its content (`auto`, not set by an aspect ratio), which are
    /// `respect`: padding there would grow the frame further into the inset.
    ///
    /// - Parameters:
    ///   - ignoreSafeArea: The `ignore_safe_area` boolean.
    ///   - insets: The `safe_area_insets` setting, if any.
    ///   - sizeRelativeTo: The `size_relative_to` setting, if any.
    ///   - defaultRegion: The region when `size_relative_to` doesn't name one.
    ///   - horizontal: Where the placement sits horizontally.
    ///   - vertical: Where the placement sits vertically.
    ///   - size: The placement's declared size.
    ///   - margin: The placement's margins.
    init(
        ignoreSafeArea: Bool?,
        insets: ThomasPlacementSafeAreaInsets?,
        sizeRelativeTo: ThomasSizeRelativeTo?,
        defaultRegion: Region,
        horizontal: Anchor,
        vertical: Anchor,
        size: ThomasConstrainedSize,
        margin: ThomasMargin?
    ) {
        switch sizeRelativeTo {
        case .window: self.region = .window
        case .safeArea: self.region = .safeArea
        case nil: self.region = defaultRegion
        }

        self.margin = EdgeInsets(
            top: margin?.top ?? 0,
            leading: margin?.start ?? 0,
            bottom: margin?.bottom ?? 0,
            trailing: margin?.end ?? 0
        )

        self.horizontal = horizontal
        self.vertical = vertical
        self.fillsWidth = Self.fills(size.width, max: size.maxWidth, aspectRatio: size.aspectRatio)
        self.fillsHeight = Self.fills(size.height, max: size.maxHeight, aspectRatio: size.aspectRatio)

        switch insets {
        case .insets(let insets):
            self.modes = ThomasSafeAreaInsets.resolve(ignoreSafeArea: ignoreSafeArea, insets: insets)
            self.isAuto = false
            return
        case nil:
            self.modes = ThomasSafeAreaInsets.resolve(ignoreSafeArea: ignoreSafeArea, insets: nil)
            self.isAuto = false
            return
        case .auto:
            break
        }

        let fitsRatio = size.aspectRatio != nil && Self.isAuto(size.width) != Self.isAuto(size.height)
        let autoWidth = Self.isAuto(size.width) && !fitsRatio
        let autoHeight = Self.isAuto(size.height) && !fitsRatio
        func mode(growsWithContent: Bool, anchored: Bool) -> ThomasSafeAreaInsets.Mode {
            growsWithContent && !anchored ? .respect : .cascade
        }
        self.modes = ThomasSafeAreaInsets.Resolved(
            top: mode(growsWithContent: autoHeight, anchored: vertical == .start),
            bottom: mode(growsWithContent: autoHeight, anchored: vertical == .end),
            leading: mode(growsWithContent: autoWidth, anchored: horizontal == .start),
            trailing: mode(growsWithContent: autoWidth, anchored: horizontal == .end)
        )
        self.isAuto = true
    }

    private static func isAuto(_ length: ThomasSizeConstraint) -> Bool {
        if case .auto = length { return true }
        return false
    }

    /// Whether a declared length fills its axis: exactly `100%`, any maximum at least `100%`, and no aspect ratio.
    private static func fills(
        _ length: ThomasSizeConstraint,
        max: ThomasSizeConstraint?,
        aspectRatio: Double?
    ) -> Bool {
        guard aspectRatio == nil, case .percent(let percent) = length, percent == 100 else { return false }
        switch max {
        case nil: return true
        case .percent(let maxPercent): return maxPercent >= 100
        case .points, .auto: return false
        }
    }

    /// Returns the insets the placement hands its content.
    ///
    /// A `cascade` edge hands down what the region leaves uncovered, `max(0, inset − regionOffset)`: the whole
    /// inset in the window region and nothing in the safe area region.
    ///
    /// Under `auto` each `cascade` edge hands down how far the frame reaches into its inset,
    /// `max(0, inset − frameDistance)`: a centred 99%-tall modal in an 844pt window is 836pt tall once rounded,
    /// so with a 50pt notch it sits 4pt from the top and hands down 46pt. Until the frame's size is known, only the edges it reaches
    /// (anchored to, or filling that axis) hand down, `max(0, inset − regionOffset − margin)`.
    ///
    /// - Parameters:
    ///   - insets: The window's safe area insets.
    ///   - frameDistance: The frame's distance from each window edge, if its size is known; read only under `auto`.
    /// - Returns: The insets handed down.
    func handedDown(_ insets: EdgeInsets, frameDistance: EdgeInsets?) -> EdgeInsets {
        func less(_ inset: CGFloat, _ amount: CGFloat) -> CGFloat { max(0, inset - amount) }
        if isAuto, let frameDistance {
            return modes.passedDown(EdgeInsets(
                top: less(insets.top, frameDistance.top),
                leading: less(insets.leading, frameDistance.leading),
                bottom: less(insets.bottom, frameDistance.bottom),
                trailing: less(insets.trailing, frameDistance.trailing)
            ))
        }
        func uncovered(_ inset: CGFloat, _ margin: CGFloat, reached: Bool) -> CGFloat {
            guard reached else { return 0 }
            let regionOffset = region == .window ? 0 : inset
            return less(inset, regionOffset + (isAuto ? margin : 0))
        }
        return modes.passedDown(EdgeInsets(
            top: uncovered(insets.top, margin.top, reached: !isAuto || vertical == .start || fillsHeight),
            leading: uncovered(insets.leading, margin.leading, reached: !isAuto || horizontal == .start || fillsWidth),
            bottom: uncovered(insets.bottom, margin.bottom, reached: !isAuto || vertical == .end || fillsHeight),
            trailing: uncovered(insets.trailing, margin.trailing, reached: !isAuto || horizontal == .end || fillsWidth)
        ))
    }

    /// Returns a frame's distance from each window edge, placed by its anchors within its margins.
    ///
    /// - Parameters:
    ///   - frame: The frame's size, margins excluded.
    ///   - window: The window's size.
    /// - Returns: The distance on each edge.
    func frameDistance(frame: CGSize, window: CGSize) -> EdgeInsets {
        let top = Self.origin(length: frame.height, window: window.height, margins: (margin.top, margin.bottom), anchor: vertical)
        let leading = Self.origin(length: frame.width, window: window.width, margins: (margin.leading, margin.trailing), anchor: horizontal)
        return EdgeInsets(
            top: top,
            leading: leading,
            bottom: window.height - top - frame.height,
            trailing: window.width - leading - frame.width
        )
    }

    /// Returns where a frame of `length` starts along an axis of `window`, within its margins.
    private static func origin(
        length: CGFloat,
        window: CGFloat,
        margins: (start: CGFloat, end: CGFloat),
        anchor: Anchor
    ) -> CGFloat {
        switch anchor {
        case .start: margins.start
        case .end: window - margins.end - length
        case .center: margins.start + (window - margins.start - margins.end - length) / 2
        }
    }

    /// Returns `insets` with every edge zeroed that the placement doesn't keep clear of.
    ///
    /// A placement keeps clear of each `respect` edge it reaches: the edge it is anchored to, and both
    /// sides of an axis it fills. A centred axis that doesn't fill reaches neither side.
    ///
    /// - Parameters:
    ///   - insets: The window's safe area insets.
    ///   - horizontal: Where the placement sits horizontally.
    ///   - vertical: Where the placement sits vertically.
    /// - Returns: The insets kept clear of.
    func keptClear(_ insets: EdgeInsets, horizontal: Anchor, vertical: Anchor) -> EdgeInsets {
        modes.consumed(EdgeInsets(
            top: vertical == .start || fillsHeight ? insets.top : 0,
            leading: horizontal == .start || fillsWidth ? insets.leading : 0,
            bottom: vertical == .end || fillsHeight ? insets.bottom : 0,
            trailing: horizontal == .end || fillsWidth ? insets.trailing : 0
        ))
    }

    /// Returns how far the region reaches past the safe area on each edge.
    ///
    /// - Parameter insets: The window's safe area insets.
    /// - Returns: `insets` for the window region, else zero.
    func regionExtension(_ insets: EdgeInsets) -> EdgeInsets {
        region == .window ? insets : EdgeInsets()
    }

    /// Returns how far a frame placed in the region reaches into the inset of each `respect` edge.
    ///
    /// Only the side that crosses an inset moves in, so the frame shrinks on that side alone. A region
    /// that is already the safe area never reaches an inset.
    ///
    /// - Parameters:
    ///   - frame: The frame's size, margins excluded.
    ///   - window: The window's size.
    ///   - insets: The window's safe area insets.
    ///   - horizontal: Where the frame sits horizontally.
    ///   - vertical: Where the frame sits vertically.
    /// - Returns: The amount each edge reaches into its inset.
    func intrusion(
        frame: CGSize,
        window: CGSize,
        insets: EdgeInsets,
        horizontal: Anchor,
        vertical: Anchor
    ) -> EdgeInsets {
        guard region == .window else { return EdgeInsets() }
        let vertical = Self.intrusion(
            length: frame.height,
            window: window.height,
            insets: (insets.top, insets.bottom),
            margins: (margin.top, margin.bottom),
            anchor: vertical,
            keepsClear: (modes.top == .respect, modes.bottom == .respect)
        )
        let horizontal = Self.intrusion(
            length: frame.width,
            window: window.width,
            insets: (insets.leading, insets.trailing),
            margins: (margin.leading, margin.trailing),
            anchor: horizontal,
            keepsClear: (modes.leading == .respect, modes.trailing == .respect)
        )
        return EdgeInsets(top: vertical.start, leading: horizontal.start, bottom: vertical.end, trailing: horizontal.end)
    }

    private static func intrusion(
        length: CGFloat,
        window: CGFloat,
        insets: (start: CGFloat, end: CGFloat),
        margins: (start: CGFloat, end: CGFloat),
        anchor: Anchor,
        keepsClear: (start: Bool, end: Bool)
    ) -> (start: CGFloat, end: CGFloat) {
        let origin = Self.origin(length: length, window: window, margins: margins, anchor: anchor)
        let start = keepsClear.start ? max(0, insets.start - origin) : 0
        let end = keepsClear.end ? max(0, origin + length - (window - insets.end)) : 0
        let shrink = min(length, start + end)
        return start + end > 0 ? (start * shrink / (start + end), end * shrink / (start + end)) : (0, 0)
    }
}

extension ThomasPlacementSafeArea.Anchor {
    init(_ horizontal: ThomasPosition.Horizontal?) {
        switch horizontal {
        case .start: self = .start
        case .end: self = .end
        case .center, nil: self = .center
        }
    }

    init(_ vertical: ThomasPosition.Vertical?) {
        switch vertical {
        case .top: self = .start
        case .bottom: self = .end
        case .center, nil: self = .center
        }
    }
}
