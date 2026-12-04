/* Copyright Airship and Contributors */

import SwiftUI
import Foundation
@_spi(AirshipInternal) import AirshipBasement

indirect enum ThomasViewInfo: ThomasSerializable {
    case container(Container)
    case linearLayout(LinearLayout)
    case gridLayout(GridLayout)
    #if !os(tvOS) && !os(watchOS)
    case webView(WebView)
    #endif
    case customView(CustomView)
    case scrollLayout(ScrollLayout)
    case media(Media)
    case label(Label)
    case labelButton(LabelButton)
    case imageButton(ImageButton)
    case stackImageButton(StackImageButton)
    case stackImageView(StackImageView)
    case emptyView(EmptyView)
    case pager(Pager)
    case pagerIndicator(PagerIndicator)
    case storyIndicator(StoryIndicator)
    case pagerController(PagerController)
    case formController(FormController)
    case checkbox(Checkbox)
    case checkboxController(CheckboxController)
    case radioInput(RadioInput)
    case radioInputController(RadioInputController)
    case dropdownInput(DropdownInput)
    case textInput(TextInput)
    case score(Score)
    case npsController(NPSController)
    case toggle(Toggle)
    case stateController(StateController)
    case buttonLayout(ButtonLayout)
    case basicToggleLayout(BasicToggleLayout)
    case checkboxToggleLayout(CheckboxToggleLayout)
    case radioInputToggleLayout(RadioInputToggleLayout)
    case iconView(IconView)
    case scoreController(ScoreController)
    case scoreToggleLayout(ScoreToggleLayout)
    case asyncViewController(AsyncViewController)
    case videoController(VideoController)
    case subscriptionsController(SubscriptionsController)

    enum ViewType: String, Codable {
        case container
        case linearLayout = "linear_layout"
        case gridLayout = "grid_layout"
        case webView = "web_view"
        case customView = "custom_view"
        case scrollLayout = "scroll_layout"
        case media
        case label
        case labelButton = "label_button"
        case imageButton = "image_button"
        case stackImageButton = "stack_image_button"
        case stackImageView = "stack_image_view"
        case buttonLayout = "button_layout"
        case emptyView = "empty_view"
        case pager
        case pagerIndicator = "pager_indicator"
        case storyIndicator = "story_indicator"
        case pagerController = "pager_controller"
        case formController = "form_controller"
        case checkbox
        case checkboxController = "checkbox_controller"
        case radioInput = "radio_input"
        case radioInputController = "radio_input_controller"
        case dropdownInput = "dropdown_input"
        case textInput = "text_input"
        case score
        case npsController = "nps_form_controller"
        case toggle
        case basicToggleLayout = "basic_toggle_layout"
        case checkboxToggleLayout = "checkbox_toggle_layout"
        case radioInputToggleLayout = "radio_input_toggle_layout"
        case stateController = "state_controller"
        case iconView = "icon_view"
        case scoreController = "score_controller"
        case scoreToggleLayout = "score_toggle_layout"
        case asyncViewController = "async_view_controller"
        case videoController = "video_controller"
        case subscriptionsController = "subscriptions_controller"
    }

    protocol BaseInfo: ThomasSerializable {
        var commonProperties: CommonViewProperties { get }
        var commonOverrides: CommonViewOverrides? { get }
    }

    private enum CodingKeys: String, CodingKey {
        case type
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(ViewType.self, forKey: .type)

        self = try Self.decodeViewType(type, from: decoder)
    }

    // Separate decoding into smaller focused methods to reduce type-checking overhead
    @inline(never)
    private static func decodeViewType(_ type: ViewType, from decoder: any Decoder) throws -> ThomasViewInfo {
        return switch type {
        case .container: .container(try Container(from: decoder))
        case .linearLayout: .linearLayout(try LinearLayout(from: decoder))
        case .gridLayout: .gridLayout(try GridLayout(from: decoder))

        case .webView:
#if os(tvOS) || os(watchOS)
            throw AirshipErrors.error("Webview not available on tvOS and watchOS")
#else
            .webView(try WebView(from: decoder))
#endif

        case .scrollLayout: .scrollLayout(try ScrollLayout(from: decoder))
        case .media: .media(try Media(from: decoder))
        case .label: .label(try Label(from: decoder))
        case .labelButton: .labelButton(try LabelButton(from: decoder))
        case .imageButton: .imageButton(try ImageButton(from: decoder))
        case .stackImageButton: .stackImageButton(try StackImageButton(from: decoder))
        case .stackImageView: .stackImageView(try StackImageView(from: decoder))
        case .emptyView: .emptyView(try EmptyView(from: decoder))
        case .pager: .pager(try Pager(from: decoder))
        case .pagerIndicator: .pagerIndicator(try PagerIndicator(from: decoder))
        case .storyIndicator: .storyIndicator(try StoryIndicator(from: decoder))
        case .pagerController: .pagerController(try PagerController(from: decoder))
        case .formController: .formController(try FormController(from: decoder))
        case .checkbox: .checkbox(try Checkbox(from: decoder))
        case .checkboxController: .checkboxController(try CheckboxController(from: decoder))
        case .radioInput: .radioInput(try RadioInput(from: decoder))
        case .radioInputController: .radioInputController(try RadioInputController(from: decoder))
        case .dropdownInput: .dropdownInput(try DropdownInput(from: decoder))
        case .textInput: .textInput(try TextInput(from: decoder))
        case .score: .score(try Score(from: decoder))
        case .npsController: .npsController(try NPSController(from: decoder))
        case .toggle: .toggle(try Toggle(from: decoder))
        case .stateController: .stateController(try StateController(from: decoder))
        case .customView: .customView(try CustomView(from: decoder))
        case .buttonLayout: .buttonLayout(try ButtonLayout(from: decoder))
        case .basicToggleLayout: .basicToggleLayout(try BasicToggleLayout(from: decoder))
        case .checkboxToggleLayout: .checkboxToggleLayout(try CheckboxToggleLayout(from: decoder))
        case .radioInputToggleLayout: .radioInputToggleLayout(try RadioInputToggleLayout(from: decoder))
        case .iconView: .iconView(try IconView(from: decoder))
        case .scoreController: .scoreController(try ScoreController(from: decoder))
        case .scoreToggleLayout: .scoreToggleLayout(try ScoreToggleLayout(from: decoder))
        case .asyncViewController: .asyncViewController(try AsyncViewController(from: decoder))
        case .videoController: .videoController(try VideoController(from: decoder))
        case .subscriptionsController: .subscriptionsController(try SubscriptionsController(from: decoder))
        }
    }

    func encode(to encoder: any Encoder) throws {
        try Self.encodeViewInfo(self, to: encoder)
    }

    // Separate encoding into smaller focused methods to reduce type-checking overhead
    @inline(never)
    private static func encodeViewInfo(_ viewInfo: ThomasViewInfo, to encoder: any Encoder) throws {
        switch viewInfo {
        case .container(let info): try info.encode(to: encoder)
        case .linearLayout(let info): try info.encode(to: encoder)
        case .gridLayout(let info): try info.encode(to: encoder)
        #if !os(tvOS) && !os(watchOS)
        case .webView(let info): try info.encode(to: encoder)
        #endif
        case .customView(let info): try info.encode(to: encoder)
        case .scrollLayout(let info): try info.encode(to: encoder)
        case .media(let info): try info.encode(to: encoder)
        case .label(let info): try info.encode(to: encoder)
        case .labelButton(let info): try info.encode(to: encoder)
        case .imageButton(let info): try info.encode(to: encoder)
        case .stackImageButton(let info): try info.encode(to: encoder)
        case .stackImageView(let info): try info.encode(to: encoder)
        case .emptyView(let info): try info.encode(to: encoder)
        case .pager(let info): try info.encode(to: encoder)
        case .pagerIndicator(let info): try info.encode(to: encoder)
        case .storyIndicator(let info): try info.encode(to: encoder)
        case .pagerController(let info): try info.encode(to: encoder)
        case .formController(let info): try info.encode(to: encoder)
        case .checkbox(let info): try info.encode(to: encoder)
        case .checkboxController(let info): try info.encode(to: encoder)
        case .radioInput(let info): try info.encode(to: encoder)
        case .radioInputController(let info): try info.encode(to: encoder)
        case .dropdownInput(let info): try info.encode(to: encoder)
        case .textInput(let info): try info.encode(to: encoder)
        case .score(let info): try info.encode(to: encoder)
        case .npsController(let info): try info.encode(to: encoder)
        case .toggle(let info): try info.encode(to: encoder)
        case .stateController(let info): try info.encode(to: encoder)
        case .buttonLayout(let info): try info.encode(to: encoder)
        case .basicToggleLayout(let info): try info.encode(to: encoder)
        case .checkboxToggleLayout(let info): try info.encode(to: encoder)
        case .radioInputToggleLayout(let info): try info.encode(to: encoder)
        case .iconView(let info): try info.encode(to: encoder)
        case .scoreController(let info): try info.encode(to: encoder)
        case .scoreToggleLayout(let info): try info.encode(to: encoder)
        case .asyncViewController(let info): try info.encode(to: encoder)
        case .videoController(let info): try info.encode(to: encoder)
        case .subscriptionsController(let info): try info.encode(to: encoder)
        }
    }

    struct Container: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .container
            let items: [Item]
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case type
                case items
                case backgrounds
            }
        }

        struct Item: ThomasSerializable {
            var position: ThomasPosition
            var margin: ThomasMargin?
            var size: ThomasSize
            var view: ThomasViewInfo
            var ignoreSafeArea: Bool?
            var safeAreaInsets: ThomasSafeAreaInsets?

            private enum CodingKeys: String, CodingKey {
                case position
                case margin
                case size
                case view
                case ignoreSafeArea = "ignore_safe_area"
                case safeAreaInsets = "safe_area_insets"
            }

            /// Each edge's safe area mode.
            var resolvedSafeArea: ThomasSafeAreaInsets.Resolved {
                ThomasSafeAreaInsets.resolve(ignoreSafeArea: ignoreSafeArea, insets: safeAreaInsets)
            }
        }
    }

    struct LinearLayout: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .linearLayout
            /// Tells a `randomize_children` shuffle apart from others with the same item count.
            var identifier: String?
            var direction: ThomasDirection
            /// The space between neighbouring items along `direction`, in points. Defaults to 0.
            var spacing: Double?
            var randomizeChildren: Bool?
            var items: [Item]
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case type
                case identifier
                case direction
                case spacing
                case randomizeChildren = "randomize_children"
                case items
                case backgrounds
            }
        }

        struct Item: ThomasSerializable {
            var size: ThomasSize
            var margin: ThomasMargin?
            var view: ThomasViewInfo
            var position: ThomasPosition?
            /// Where the item falls among its siblings.
            var config: ItemConfig?
            /// Changes to the item's properties with state: per property, the first match replaces it whole.
            var overrides: ItemOverrides?
        }

        /// How one item is placed among its siblings.
        struct ItemConfig: ThomasSerializable {
            /// Items lay out, and are read, in ascending `order`, list order among equal ones. Defaults to 0.
            ///
            /// With `randomize_children` the shuffle comes first and mixes only items of one `order`,
            /// so a "None of these" at `order: 1` stays last.
            var order: Double?
        }

        /// An item's overrides: the same shape as `view_overrides`, for an item that isn't a view.
        struct ItemOverrides: ThomasSerializable {
            var config: [ThomasPropertyOverride<ItemConfig>]?
        }
    }

    /// Rows of equal-width cells whose column count comes from the grid's own width, never its items.
    ///
    /// `view_overrides.config` changes the config with state. Its `grid_state.conditions`, chosen from
    /// its width, are at `$grids.current.conditions` for the grid itself, its items' `overrides` and
    /// everything inside it, until a nested grid takes over.
    struct GridLayout: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var overrides: Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        struct Overrides: ThomasSerializable {
            var config: [ThomasPropertyOverride<Config>]?
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .gridLayout
            var identifier: String
            var config: Config
            var items: [Item]
            /// A view above the cells, as wide as the block of columns.
            var header: Edge?
            /// A view below the cells, as wide as the block of columns.
            var footer: Edge?
            /// Named breakpoints on the grid's width, at `$grids.current.conditions` inside it.
            var gridState: ThomasGridStateInfo?
            /// Shuffle the items once, when the grid first appears; the header and footer never move.
            var randomizeChildren: Bool?
            var backgrounds: [ThomasBackground]?
            var accessibilityRole: AccessibilityRole?

            private enum CodingKeys: String, CodingKey {
                case type
                case identifier
                case config
                case items
                case header
                case footer
                case gridState = "grid_state"
                case randomizeChildren = "randomize_children"
                case backgrounds
                case accessibilityRole = "accessibility_role"
            }
        }

        struct Config: ThomasSerializable {
            var columns: Columns
            /// The space between columns. Defaults to a fixed 0.
            var columnSpacing: Spacing?
            /// The space between rows. Defaults to a fixed 0.
            var rowSpacing: Spacing?
            /// Where a short row sits among the columns above it.
            var partialRowPosition: ThomasPosition.Horizontal?
            /// Where the block of cells sits when the grid is wider or taller than it. Defaults to start and top.
            var contentPosition: ThomasPosition?
            var cellAspectRatio: Double?
            /// What a cell's percentage height is a share of. Defaults to its own row.
            var percentHeightBasis: PercentHeightBasis?

            private enum CodingKeys: String, CodingKey {
                case columns
                case columnSpacing = "column_spacing"
                case rowSpacing = "row_spacing"
                case partialRowPosition = "partial_row_position"
                case contentPosition = "content_position"
                case cellAspectRatio = "cell_aspect_ratio"
                case percentHeightBasis = "percent_height_basis"
            }
        }

        enum PercentHeightBasis: String, ThomasSerializable {
            /// The cell's own row, as a percentage across a horizontal stack is.
            case row
            /// The tallest of the rows holding a percentage cell, which all take that height.
            ///
            /// `100%` on every item gives equal-height cards. Rows of only `auto` and fixed cells keep
            /// their own heights, and the grid's own height never counts. No effect with
            /// `cell_aspect_ratio`, which already sets every row's height.
            case tallestRow = "tallest_row"
        }

        /// How many columns a grid has: always `count`, or as many of at least `minWidth` as fit, up to `max`.
        ///
        /// `fixed` suits span layouts, since a span keeps its share of the row at every width. A `fit`
        /// column stops growing at `maxWidth`, and the grid's `content_position` places the columns.
        enum Columns: ThomasSerializable {
            case fixed(count: Double)
            case fit(max: Double, minWidth: ColumnWidth, maxWidth: ColumnWidth?)

            private enum CodingKeys: String, CodingKey {
                case type
                case count
                case max
                case minWidth = "min_width"
                case maxWidth = "max_width"
            }

            private enum ColumnsType: String, Codable {
                case fixed
                case fit
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                switch try container.decode(ColumnsType.self, forKey: .type) {
                case .fixed:
                    self = .fixed(count: try container.decode(Double.self, forKey: .count))
                case .fit:
                    self = .fit(
                        max: try container.decode(Double.self, forKey: .max),
                        minWidth: try container.decode(ColumnWidth.self, forKey: .minWidth),
                        maxWidth: try container.decodeIfPresent(ColumnWidth.self, forKey: .maxWidth)
                    )
                }
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .fixed(let count):
                    try container.encode(ColumnsType.fixed, forKey: .type)
                    try container.encode(count, forKey: .count)
                case .fit(let max, let minWidth, let maxWidth):
                    try container.encode(ColumnsType.fit, forKey: .type)
                    try container.encode(max, forKey: .max)
                    try container.encode(minWidth, forKey: .minWidth)
                    try container.encodeIfPresent(maxWidth, forKey: .maxWidth)
                }
            }
        }

        /// How one item is placed among its grid's columns.
        struct ItemConfig: ThomasSerializable {
            /// Columns the cell covers, capped at the column count. Defaults to 1.
            var columnSpan: Double?
            /// Where the item falls among its siblings: ascending, list order among equal ones. Defaults to 0.
            var order: Double?
            /// The column the item starts at, from 0 at the start edge, instead of the next free one.
            ///
            /// Clamped so the span fits. `column_span: 8, column_start: 2` centres a card in 12 columns.
            var columnStart: Double?

            private enum CodingKeys: String, CodingKey {
                case columnSpan = "column_span"
                case order
                case columnStart = "column_start"
            }
        }

        /// A bound on `fit` columns' width. `text_scaled` follows the text size.
        struct ColumnWidth: ThomasSerializable {
            var type: ColumnWidthType
            var size: Double
        }

        /// The space between columns or rows: always `space`, or at least `minSpace` and widened into
        /// room the columns or rows leave over, up to `maxSpace`.
        enum Spacing: ThomasSerializable {
            case fixed(space: Double)
            case spread(minSpace: Double, maxSpace: Double?)

            private enum CodingKeys: String, CodingKey {
                case type
                case space
                case minSpace = "min_space"
                case maxSpace = "max_space"
            }

            private enum SpacingType: String, Codable {
                case fixed
                case spread
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                switch try container.decode(SpacingType.self, forKey: .type) {
                case .fixed:
                    self = .fixed(space: try container.decode(Double.self, forKey: .space))
                case .spread:
                    self = .spread(
                        minSpace: try container.decode(Double.self, forKey: .minSpace),
                        maxSpace: try container.decodeIfPresent(Double.self, forKey: .maxSpace)
                    )
                }
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .fixed(let space):
                    try container.encode(SpacingType.fixed, forKey: .type)
                    try container.encode(space, forKey: .space)
                case .spread(let minSpace, let maxSpace):
                    try container.encode(SpacingType.spread, forKey: .type)
                    try container.encode(minSpace, forKey: .minSpace)
                    try container.encodeIfPresent(maxSpace, forKey: .maxSpace)
                }
            }
        }

        enum ColumnWidthType: String, ThomasSerializable {
            case fixed
            case textScaled = "text_scaled"
        }

        struct AccessibilityRole: ThomasSerializable {
            var type: RoleType

            enum RoleType: String, ThomasSerializable {
                case listView = "list_view"
            }
        }

        /// A view above or below the cells, exactly as wide as the block of columns and placed with it.
        ///
        /// It takes no part in placement and isn't one of the items `list_view` announces. `size`
        /// resolves against its row, as an item's does against its cell.
        struct Edge: ThomasSerializable {
            var identifier: String?
            var size: ThomasSize?
            var margin: ThomasMargin?
            var view: ThomasViewInfo
            var position: ThomasPosition?

            var resolvedSize: ThomasSize { size ?? Item.defaultSize }
            var resolvedPosition: ThomasPosition { position ?? Item.defaultPosition }
        }

        struct Item: ThomasSerializable {
            static let defaultSize: ThomasSize = ThomasSize(width: .percent(100), height: .auto)
            static let defaultPosition: ThomasPosition = ThomasPosition(horizontal: .center, vertical: .center)

            var identifier: String?
            var size: ThomasSize?
            /// Where the item sits among its grid's columns.
            var config: ItemConfig?
            /// Changes to the item's properties with state: per property, the first match replaces it whole.
            var overrides: ItemOverrides?
            var margin: ThomasMargin?
            var view: ThomasViewInfo
            var position: ThomasPosition?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case size
                case config
                case overrides
                case margin
                case view
                case position
            }

            var resolvedSize: ThomasSize { size ?? Self.defaultSize }
            var resolvedPosition: ThomasPosition { position ?? Self.defaultPosition }
        }

        /// An item's overrides: the same shape as `view_overrides`, for an item that isn't a view.
        struct ItemOverrides: ThomasSerializable {
            var config: [ThomasPropertyOverride<ItemConfig>]?
        }
    }

    struct ScrollLayout: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .scrollLayout
            var direction: ThomasDirection
            var view: ThomasViewInfo
            var backgrounds: [ThomasParallaxBackgroundLayer]?

            private enum CodingKeys: String, CodingKey {
                case type
                case direction
                case view
                case backgrounds
            }
        }
    }

    struct WebView: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .webView
            var url: String

            private enum CodingKeys: String, CodingKey {
                case url
                case type
            }
        }
    }

    struct CustomView: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .customView
            let name: String
            let properties: AirshipJSON?

            private enum CodingKeys: String, CodingKey {
                case type
                case name
                case properties
            }
        }
    }

    struct Label: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?

        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var overrides: Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        struct Overrides: ThomasSerializable {
            var text: [ThomasPropertyOverride<String>]?
            var ref: [ThomasPropertyOverride<String>]?
            var refs: [ThomasPropertyOverride<[String]>]?
            var iconStart: [ThomasPropertyOverride<LabelIcon>]?
            var iconEnd: [ThomasPropertyOverride<LabelIcon>]?
            var textAppearance: [ThomasPropertyOverride<ThomasTextAppearance>]?

            private enum CodingKeys: String, CodingKey {
                case text
                case ref
                case refs
                case iconStart = "icon_start"
                case iconEnd = "icon_end"
                case textAppearance = "text_appearance"
            }
        }

        enum IconType: String, Codable {
            case type = "floating"
        }

        struct LabelIcon: ThomasSerializable {
            var type: IconType
            var icon: ThomasIconInfo
            var space: Double
        }

        struct LabelAssociation: ThomasSerializable {
            enum LabelAssociationTypes: String, ThomasSerializable {
                case labels
                case describes
            }

            var viewID: String
            var type: LabelAssociationTypes
            var viewType: ViewType

            enum CodingKeys: String, CodingKey {
                case viewID = "view_id"
                case type
                case viewType = "view_type"
            }
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .label
            var text: String
            var ref: String?
            var refs: [String]?
            var textAppearance: ThomasTextAppearance
            var markdown: ThomasMarkDownOptions?
            var accessibilityRole: AccessibilityRole?
            var iconStart: LabelIcon?
            var iconEnd: LabelIcon?
            var labels: LabelAssociation?
            var isAccessibilityAlert: Bool?

            private enum CodingKeys: String, CodingKey {
                case type
                case text
                case ref
                case refs
                case textAppearance = "text_appearance"
                case markdown
                case accessibilityRole = "accessibility_role"
                case iconStart = "icon_start"
                case iconEnd = "icon_end"
                case labels
                case isAccessibilityAlert = "is_accessibility_alert"
            }
        }

        enum AccessibilityRole: Codable, Equatable, Sendable {
            case heading(level: Int)

            private enum AccessibilityRoleType: String, Codable {
                case heading
            }

            private enum CodingKeys: String, CodingKey {
                case type
                case level
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .heading(let level):
                    try container.encode(AccessibilityRoleType.heading, forKey: .type)
                    try container.encode(level, forKey: .level)
                }
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(AccessibilityRoleType.self, forKey: .type)
                switch type {
                case .heading:
                    self = .heading(level: try container.decode(Int.self, forKey: .level))
                }
            }
        }
    }

    struct Media: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var overrides: Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        struct Overrides: ThomasSerializable {
            var url: [ThomasPropertyOverride<String>]?
            var urlSelectors: [ThomasPropertyOverride<[ThomasMediaUrlSelector]>]?

            private enum CodingKeys: String, CodingKey {
                case url
                case urlSelectors = "url_selectors"
            }
        }

        enum MediaType: String, ThomasSerializable {
            case image
            case video
            case youtube
            case vimeo
        }

        struct Video: ThomasSerializable {
            var aspectRatio: Double?
            var showControls: Bool?
            var autoplay: Bool?
            var muted: Bool?
            var loop: Bool?
            var autoResetPosition: Bool?

            enum CodingKeys: String, CodingKey {
                case aspectRatio = "aspect_ratio"
                case showControls = "show_controls"
                case autoplay
                case muted
                case loop
                case autoResetPosition = "auto_reset_position"
            }
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .media
            var url: String
            var urlSelectors: [ThomasMediaUrlSelector]?
            var mediaType: MediaType
            var mediaFit: ThomasMediaFit
            var video: Video?
            var cropPosition: ThomasPosition?
            var identifier: String?
            /// Whether to download the media before display. Defaults to true for images and
            /// false for video, so a long video streams instead of delaying the message.
            var prefetch: Bool?

            private enum CodingKeys: String, CodingKey {
                case mediaType = "media_type"
                case url
                case urlSelectors = "url_selectors"
                case mediaFit = "media_fit"
                case video
                case cropPosition = "position"
                case type
                case identifier
                case prefetch
            }
        }
    }

    struct LabelButton: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .labelButton
            var identifier: String
            var clickBehaviors: [ThomasButtonClickBehavior]?
            var actions: ThomasActionsPayload?
            /// If defined, `clickBehaviors` and `actions` will be ignored.
            var outcomes: [ThomasOutcome]?
            var label: ThomasViewInfo.Label
            var reportingMetadata: AirshipJSON?
            var tapEffect: ThomasButtonTapEffect?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case clickBehaviors = "button_click"
                case actions
                case outcomes
                case label
                case type
                case tapEffect = "tap_effect"
                case reportingMetadata = "reporting_metadata"
            }
        }
    }

    struct ButtonLayout: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .buttonLayout
            var identifier: String
            var clickBehaviors: [ThomasButtonClickBehavior]?
            var actions: ThomasActionsPayload?
            /// If defined, `clickBehaviors` and `actions` will be ignored.
            var outcomes: [ThomasOutcome]?
            var reportingMetadata: AirshipJSON?
            var tapEffect: ThomasButtonTapEffect?
            var accessibilityRole: AccessibilityRole?
            var view: ThomasViewInfo
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case clickBehaviors = "button_click"
                case actions
                case outcomes
                case type
                case tapEffect = "tap_effect"
                case view
                case accessibilityRole = "accessibility_role"
                case reportingMetadata = "reporting_metadata"
                case backgrounds
            }
        }

        private enum AccessibilityRoleType: String, Codable {
            case button
            case container
        }

        enum AccessibilityRole: Codable, Equatable, Sendable {
            case container
            case button

            private enum CodingKeys: String, CodingKey {
                case type
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .button:
                    try container.encode(AccessibilityRoleType.button, forKey: .type)
                case .container:
                    try container.encode(AccessibilityRoleType.container, forKey: .type)
                }
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(AccessibilityRoleType.self, forKey: .type)
                self = switch type {
                case .button: .button
                case .container: .container
                }
            }
        }
    }

    struct StackImageButton: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var overrides: Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .stackImageButton
            var identifier: String
            var clickBehaviors: [ThomasButtonClickBehavior]?
            var actions: ThomasActionsPayload?
            /// If defined, `clickBehaviors` and `actions` will be ignored.
            var outcomes: [ThomasOutcome]?
            var reportingMetadata: AirshipJSON?
            var tapEffect: ThomasButtonTapEffect?
            var items: [Item]

            private enum CodingKeys: String, CodingKey {
                case identifier
                case clickBehaviors = "button_click"
                case actions
                case outcomes
                case type
                case tapEffect = "tap_effect"
                case items
                case reportingMetadata = "reporting_metadata"
            }
        }

        struct Overrides: ThomasSerializable {
            var items: [ThomasPropertyOverride<[Item]>]?
            var contentDescription: [ThomasPropertyOverride<String>]?
            var localizedContentDescription: [ThomasPropertyOverride<ThomasAccessibleInfo.Localized>]?

            enum CodingKeys: String, CodingKey {
                case items
                case contentDescription = "content_description"
                case localizedContentDescription = "localized_content_description"
            }
        }

        enum ItemType: String, Codable, Equatable, Sendable {
            case icon
            case shape
            case imageURL = "image_url"
        }

        enum Item: Codable, Equatable, Sendable {
            case imageURL(ImageURLItem)
            case icon(IconItem)
            case shape(ShapeItem)

            private enum CodingKeys: String, CodingKey {
                case type = "type"
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(ItemType.self, forKey: .type)

                self = switch type {
                case .imageURL: .imageURL(try ImageURLItem(from: decoder))
                case .shape: .shape(try ShapeItem(from: decoder))
                case .icon: .icon(try IconItem(from: decoder))
                }
            }

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .icon(let info): try info.encode(to: encoder)
                case .imageURL(let info): try info.encode(to: encoder)
                case .shape(let info): try info.encode(to: encoder)
                }
            }

            struct ImageURLItem: ThomasSerializable {
                let type: ItemType = .imageURL
                var url: String
                var urlSelectors: [ThomasMediaUrlSelector]?
                var mediaFit: ThomasMediaFit
                var cropPosition: ThomasPosition?
                var scale: Double?

                enum CodingKeys: String, CodingKey {
                    case url
                    case urlSelectors = "url_selectors"
                    case type
                    case cropPosition = "position"
                    case mediaFit = "media_fit"
                    case scale
                }
            }

            struct ShapeItem: ThomasSerializable {
                let type: ItemType = .shape
                var shape: ThomasShapeInfo

                enum CodingKeys: String, CodingKey {
                    case type
                    case shape
                }
            }

            struct IconItem: ThomasSerializable {
                let type: ItemType = .icon
                var icon: ThomasIconInfo

                enum CodingKeys: String, CodingKey {
                    case type
                    case icon
                }
            }
        }
    }

    /// Non-interactive counterpart to `StackImageButton`. Used for decorative
    /// elements, such as a banner nub.
    struct StackImageView: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var overrides: StackImageButton.Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .stackImageView
            var identifier: String
            var items: [StackImageButton.Item]
            var accessibilityActions: [ThomasAccessibilityAction]?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case type
                case items
                case accessibilityActions = "accessibility_actions"
            }
        }
    }

    struct ImageButton: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var overrides: Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        struct Overrides: ThomasSerializable {
            var image: [ThomasPropertyOverride<ButtonImage>]?

            private enum CodingKeys: String, CodingKey {
                case image
            }
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .imageButton
            var identifier: String
            var clickBehaviors: [ThomasButtonClickBehavior]?
            var actions: ThomasActionsPayload?
            /// If defined, `clickBehaviors` and `actions` will be ignored.
            var outcomes: [ThomasOutcome]?
            var reportingMetadata: AirshipJSON?
            var tapEffect: ThomasButtonTapEffect?
            var image: ButtonImage

            private enum CodingKeys: String, CodingKey {
                case identifier
                case clickBehaviors = "button_click"
                case actions
                case outcomes
                case type
                case tapEffect = "tap_effect"
                case image
                case reportingMetadata = "reporting_metadata"
            }
        }

        enum ButtonImageType: String, Codable, Equatable, Sendable {
            case url
            case icon
        }

        enum ButtonImage: Codable, Equatable, Sendable {
            case url(ImageURL)
            case icon(ThomasIconInfo)

            private enum CodingKeys: String, CodingKey {
                case type = "type"
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(ButtonImageType.self, forKey: .type)

                self = switch type {
                case .url: .url(try ImageURL(from: decoder))
                case .icon: .icon(try ThomasIconInfo(from: decoder))
                }
            }

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .icon(let info): try info.encode(to: encoder)
                case .url(let info): try info.encode(to: encoder)
                }
            }

            struct ImageURL: ThomasSerializable {
                let type: ButtonImageType = .url
                var url: String
                var urlSelectors: [ThomasMediaUrlSelector]?
                var mediaFit: ThomasMediaFit?
                var cropPosition: ThomasPosition?

                enum CodingKeys: String, CodingKey {
                    case url
                    case urlSelectors = "url_selectors"
                    case type
                    case cropPosition = "position"
                    case mediaFit = "media_fit"
                }
            }
        }
    }

    struct EmptyView: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }


        init(commonProperties: CommonViewProperties, commonOverrides: CommonViewOverrides? = nil, properties: Properties) {
            self.commonProperties = commonProperties
            self.commonOverrides = commonOverrides
            self.properties = properties
        }


        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .emptyView

            private enum CodingKeys: String, CodingKey {
                case type
            }
        }
    }

    struct Pager: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .pager
            let disableSwipe: Bool?
            let items: [Item]
            let gestures: [Gesture]?
            let disableSwipePredicate: [DisableSwipeSelector]?
            var identifier: String? // Added later so its treated as optional.
            var backgrounds: [ThomasParallaxBackgroundLayer]?

            enum CodingKeys: String, CodingKey {
                case identifier
                case items
                case disableSwipe = "disable_swipe"
                case gestures
                case type
                case disableSwipePredicate = "disable_swipe_when"
                case backgrounds
            }
        }

        struct Item: ThomasSerializable, Identifiable {
            let identifier: String
            let view: ThomasViewInfo
            let displayActions: ThomasActionsPayload?
            let automatedActions: [ThomasAutomatedAction]?
            let accessibilityActions: [ThomasAccessibilityAction]?
            let stateActions: [ThomasStateAction]?
            /// If defined, `displayActions` and `stateActions` will be ignored.
            let displayOutcomes: [ThomasOutcome]?
            let branching: ThomasPageBranching?

            enum CodingKeys: String, CodingKey {
                case identifier = "identifier"
                case view = "view"
                case displayActions = "display_actions"
                case automatedActions = "automated_actions"
                case accessibilityActions = "accessibility_actions"
                case stateActions = "state_actions"
                case displayOutcomes = "display_outcomes"
                case branching
            }

            var id: String { return identifier }
        }
        
        struct DisableSwipeSelector: ThomasSerializable {
            let predicate: JSONPredicate?
            let direction: Direction
            
            enum CodingKeys: String, CodingKey {
                case predicate = "when_state_matches"
                case direction = "directions"
            }
            
            private enum DirectionCodingKeys: String, CodingKey {
                case type
            }
            
            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                predicate = try container.decodeIfPresent(JSONPredicate.self, forKey: .predicate)
                
                let directionContainer = try container.nestedContainer(keyedBy: DirectionCodingKeys.self, forKey: .direction)
                direction = try directionContainer.decode(Direction.self, forKey: .type)
            }
            
            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encodeIfPresent(predicate, forKey: .predicate)
                
                var nested = container.nestedContainer(keyedBy: DirectionCodingKeys.self, forKey: .direction)
                try nested.encode(direction, forKey: .type)
            }
        }
        
        enum Direction: String, ThomasSerializable {
            case horizontal = "horizontal"
        }

        indirect enum Gesture: ThomasSerializable {
            case swipeGesture(Swipe)
            case tapGesture(Tap)
            case holdGesture(Hold)

            private enum CodingKeys: String, CodingKey {
                case type
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(GestureType.self, forKey: .type)

                self = switch type {
                case .tap: .tapGesture(try Tap(from: decoder))
                case .swipe: .swipeGesture(try Swipe(from: decoder))
                case .hold: .holdGesture(try Hold(from: decoder))
                }
            }

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .swipeGesture(let gesture): try gesture.encode(to: encoder)
                case .tapGesture(let gesture): try gesture.encode(to: encoder)
                case .holdGesture(let gesture): try gesture.encode(to: encoder)
                }
            }

            enum GestureLocation: String, Codable, Equatable, Sendable {
                case top
                case bottom
                case start
                case end
                case left
                case right
                case any
            }

            enum GestureDirection: String, ThomasSerializable {
                case up
                case down
            }

            enum GestureType: String, Codable, Equatable, Sendable {
                case tap
                case swipe
                case hold
            }

            protocol Info: ThomasSerializable {
                var reportingMetadata: AirshipJSON? { get }
                var type: GestureType { get }
                var identifier: String { get }
            }

            struct GestureBehavior: ThomasSerializable {
                var actions: [ThomasActionsPayload]?
                var behaviors: [ThomasButtonClickBehavior]?
            }

            struct Swipe: Info {
                let type: GestureType = .swipe
                var identifier: String
                var reportingMetadata: AirshipJSON?
                var direction: GestureDirection
                var behavior: GestureBehavior?
                /// If defined, `behavior` will be ignored.
                var outcomes: [ThomasOutcome]?

                enum CodingKeys: String, CodingKey {
                    case identifier
                    case reportingMetadata = "reporting_metadata"
                    case direction
                    case behavior
                    case outcomes
                    case type
                }
            }

            struct Tap: Info {
                let type: GestureType = .tap
                var identifier: String
                var reportingMetadata: AirshipJSON?
                var location: GestureLocation
                var behavior: GestureBehavior?
                /// If defined, `behavior` will be ignored.
                var outcomes: [ThomasOutcome]?

                enum CodingKeys: String, CodingKey {
                    case identifier
                    case location
                    case behavior
                    case outcomes
                    case type
                }
            }

            struct Hold: Info {
                let type: GestureType = .hold
                var identifier: String
                var reportingMetadata: AirshipJSON?
                var pressBehavior: GestureBehavior?
                var releaseBehavior: GestureBehavior?
                /// If defined, `pressBehavior` will be ignored.
                var pressOutcomes: [ThomasOutcome]?
                /// If defined, `releaseBehavior` will be ignored.
                var releaseOutcomes: [ThomasOutcome]?

                enum CodingKeys: String, CodingKey {
                    case identifier = "identifier"
                    case pressBehavior = "press_behavior"
                    case releaseBehavior = "release_behavior"
                    case pressOutcomes = "press_outcomes"
                    case releaseOutcomes = "release_outcomes"
                    case type
                }
            }
        }
    }

    enum ProgressType: String, Decodable {
        case linear = "linear"
    }

    struct Progress: Decodable, Equatable, Sendable {
        var type: ProgressType
        var color: ThomasColor

        enum CodingKeys: String, CodingKey {
            case type = "type"
            case color = "color"
        }
    }

    struct PagerIndicator: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .pagerIndicator
            var bindings: Bindings
            var spacing: Double
            var automatedAccessibilityActions: [ThomasAutomatedAccessibilityAction]?

            enum CodingKeys: String, CodingKey {
                case bindings = "bindings"
                case spacing = "spacing"
                case type
                case automatedAccessibilityActions = "automated_accessibility_actions"
            }

            struct Bindings: Codable, Equatable, Sendable {
                var selected: Binding
                var unselected: Binding
            }

            struct Binding: Codable, Equatable, Sendable {
                var shapes: [ThomasShapeInfo]?
                var icon: ThomasIconInfo?
            }
        }
    }

    struct StoryIndicator: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .storyIndicator
            var source: Source
            var style: Style
            var automatedAccessibilityActions: [ThomasAutomatedAccessibilityAction]?

            enum CodingKeys: String, CodingKey {
                case source = "source"
                case style = "style"
                case type
                case automatedAccessibilityActions = "automated_accessibility_actions"
            }
        }

        struct Source: ThomasSerializable {
            let type: IndicatorType

            enum IndicatorType: String, ThomasSerializable {
                case pager = "pager"
                case currentPage = "current_page"
            }
        }

        enum Style: ThomasSerializable {
            case linearProgress(LinearProgress)

            enum StyleType: String, Codable, Equatable, Sendable {
                case linearProgress = "linear_progress"
            }

            private enum CodingKeys: String, CodingKey {
                case type
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(StyleType.self, forKey: .type)

                self = switch type {
                case .linearProgress: .linearProgress(try LinearProgress(from: decoder))
                }
            }

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .linearProgress(let style): try style.encode(to: encoder)
                }
            }

            enum LayoutDirection: String, ThomasSerializable {
                case vertical = "vertical"
                case horizontal = "horizontal"
            }

            enum ProgressSizingType: String, Codable, Equatable, Sendable {
                case equal
                case pageDuration = "page_duration"
            }

            struct LinearProgress: ThomasSerializable {
                let type: StyleType = .linearProgress
                var direction: LayoutDirection
                var sizing: ProgressSizingType?
                var spacing: Double?
                var progressColor: ThomasColor
                var trackColor: ThomasColor
                var inactiveSegmentScaler: Double?

                private enum CodingKeys: String, CodingKey {
                    case type
                    case direction
                    case sizing
                    case spacing
                    case progressColor = "progress_color"
                    case trackColor = "track_color"
                    case inactiveSegmentScaler = "inactive_segment_scaler"
                }
            }
        }
    }

    struct PagerController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .pagerController
            var view: ThomasViewInfo
            var identifier: String
            let branching: ThomasPagerControllerBranching?

            enum CodingKeys: String, CodingKey {
                case view = "view"
                case identifier = "identifier"
                case type
                case branching
            }
        }
    }

    struct VideoController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct GroupInfo: ThomasSerializable {
            var identifier: String
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .videoController
            var view: ThomasViewInfo
            var identifier: String
            var videoScope: [String]?
            var muteGroup: GroupInfo?
            var playGroup: GroupInfo?

            enum CodingKeys: String, CodingKey {
                case view
                case identifier
                case type
                case videoScope = "video_scope"
                case muteGroup = "mute_group"
                case playGroup = "play_group"
            }
        }
    }

    struct SubscriptionsController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .subscriptionsController
            var view: ThomasViewInfo
            var identifier: String

            enum CodingKeys: String, CodingKey {
                case view
                case identifier
                case type
            }
        }
    }

    struct FormController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .formController
            var identifier: String
            var submit: ThomasFormSubmitBehavior?
            var view: ThomasViewInfo
            var responseType: String?
            var formEnableBehaviors: [ThomasEnableBehavior]?
            var validationMode: ThomasFormValidationMode?
            var registrationOverrides: ThomasFormRegistrationOverrides?

            enum CodingKeys: String, CodingKey {
                case identifier = "identifier"
                case submit = "submit"
                case view = "view"
                case responseType = "response_type"
                case formEnableBehaviors = "form_enabled"
                case type
                case validationMode = "validation_mode"
                case registrationOverrides = "registration_overrides"
            }
        }
    }

    struct StateController: BaseInfo {
        private static let defaultIdentifier: String = "default"
        
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        
        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }
        
        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }
        
        struct Properties: ThomasSerializable {
            let type: ViewType = .stateController
            var view: ThomasViewInfo
            var initialState: AirshipJSON?
            var identifier: String?
            
            enum CodingKeys: String, CodingKey {
                case view
                case type
                case initialState = "initial_state"
                case identifier
            }
        }
        
        var identifier: String {
            return properties.identifier ?? Self.defaultIdentifier
        }
    }

    struct NPSController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .npsController
            var identifier: String
            var submit: ThomasFormSubmitBehavior?
            var npsIdentifier: String
            var view: ThomasViewInfo
            var responseType: String?
            var formEnableBehaviors: [ThomasEnableBehavior]?
            var validationMode: ThomasFormValidationMode?
            var registrationOverrides: ThomasFormRegistrationOverrides?

            enum CodingKeys: String, CodingKey {
                case identifier
                case submit
                case view
                case npsIdentifier = "nps_identifier"
                case responseType = "response_type"
                case formEnableBehaviors = "form_enabled"
                case type
                case validationMode = "validation_mode"
                case registrationOverrides = "registration_overrides"
            }
        }
    }

    struct CheckboxController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?

        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .checkboxController
            var identifier: String
            var view: ThomasViewInfo
            var minSelection: Int?
            var maxSelection: Int?

            enum CodingKeys: String, CodingKey {
                case identifier
                case view
                case type
                case minSelection = "min_selection"
                case maxSelection = "max_selection"
            }
        }
    }

    struct RadioInputController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?

        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .radioInputController
            var identifier: String
            var view: ThomasViewInfo
            var attributeName: ThomasAttributeName?

            enum CodingKeys: String, CodingKey {
                case identifier
                case view
                case attributeName = "attribute_name"
                case type
            }
        }
    }

    /// A single-selection form input that shows its options in a drop down menu.
    /// Reports its selection the same way a radio input controller does.
    struct DropdownInput: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Option: ThomasSerializable, Hashable {
            /// Reported when the option is picked. Must be unique among the options.
            var reportingValue: AirshipJSON
            /// Shown in the menu and when selected. Used when no `ref` or `refs` key resolves.
            var label: String
            /// A localization key for the label.
            var ref: String?
            /// Localization keys for the label, the first that resolves is used. Takes
            /// precedence over `ref`.
            var refs: [String]?
            var attributeValue: ThomasAttributeValue?

            /// Where the option falls among the others: options appear, and are read, in ascending
            /// `order`, list order among equal ones. Defaults to 0.
            var order: Int?

            enum CodingKeys: String, CodingKey {
                case reportingValue = "reporting_value"
                case label
                case ref
                case refs
                case attributeValue = "attribute_value"
                case order
            }
        }

        enum SelectionMode: String, ThomasSerializable {
            case single
            /// Reserved for a multi-select variant. It is not drawn yet, so it behaves as `single`.
            case multiple
        }

        /// Where a dropdown's options come from.
        enum Options: ThomasSerializable {
            /// The options are listed inline.
            case `default`([Option])
            /// A built-in list the host resolves by name, e.g. `us_states`.
            case preset(String)

            private enum CodingKeys: String, CodingKey {
                case type
                case options
                case preset
            }

            private enum SourceType: String, Codable {
                case `default`
                case preset
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                switch try container.decode(SourceType.self, forKey: .type) {
                case .default:
                    self = .default(try container.decode([Option].self, forKey: .options))
                case .preset:
                    self = .preset(try container.decode(String.self, forKey: .preset))
                }
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                switch self {
                case .default(let options):
                    try container.encode(SourceType.default, forKey: .type)
                    try container.encode(options, forKey: .options)
                case .preset(let preset):
                    try container.encode(SourceType.preset, forKey: .type)
                    try container.encode(preset, forKey: .preset)
                }
            }
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .dropdownInput
            var identifier: String
            var attributeName: ThomasAttributeName?

            /// Shown while nothing is selected.
            var placeholder: String?
            var textAppearance: ThomasTextAppearance

            /// Defaults to `single`.
            var selectionMode: SelectionMode?
            var options: Options

            /// Shows the options in a seeded-random order. `order` still applies on top of the
            /// shuffle, so an option at a higher `order` stays after the rest.
            var randomizeOptions: Bool?

            /// The `reporting_value` of the option that starts selected. Ignored when
            /// it matches no option or when a previous selection is restored.
            var defaultValue: AirshipJSON?

            enum CodingKeys: String, CodingKey {
                case identifier
                case attributeName = "attribute_name"
                case placeholder = "place_holder"
                case textAppearance = "text_appearance"
                case selectionMode = "selection_mode"
                case options
                case randomizeOptions = "randomize_options"
                case defaultValue = "default_value"
                case type
            }
        }
    }

    struct ScoreController: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?

        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .radioInputController
            var identifier: String
            var view: ThomasViewInfo
            var attributeName: ThomasAttributeName?

            enum CodingKeys: String, CodingKey {
                case identifier
                case view
                case attributeName = "attribute_name"
                case type
            }
        }
    }


    struct ScoreToggleLayout: BaseInfo {
        let properties: Properties
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.properties = try decoder.decodeProperties()
            self.commonProperties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .scoreToggleLayout
            var identifier: String
            var attributeValue: ThomasAttributeValue?
            var onToggleOn: ToggleActions
            var onToggleOff: ToggleActions
            var view: ThomasViewInfo
            var reportingValue: AirshipJSON
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case attributeValue = "attribute_value"
                case onToggleOn = "on_toggle_on"
                case onToggleOff = "on_toggle_off"
                case view
                case reportingValue = "reporting_value"
                case type
                case backgrounds
            }
        }
    }


    struct TextInput: BaseInfo {
        var commonProperties: CommonViewProperties
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo
        var commonOverrides: CommonViewOverrides?
        var overrides: Overrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides, overrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        enum IconEndType: String, Codable {
            case floating = "floating"
        }

        struct IconEndInfo: ThomasSerializable {
            var type: IconEndType = .floating
            var icon: ThomasIconInfo
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .textInput
            var identifier: String
            var attributeName: ThomasAttributeName?
            var placeholder: String?
            var textAppearance: ThomasTextAppearance
            var inputType: TextInputType
            var iconEnd: IconEndInfo?
            var emailRegistration: ThomasEmailRegistrationOption?
            var smsLocales: [ThomasSMSLocale]?
            var aiInference: ThomasAIInferenceInfo?
            var redactInput: Bool?

            enum CodingKeys: String, CodingKey {
                case attributeName = "attribute_name"
                case textAppearance = "text_appearance"
                case identifier
                case placeholder = "place_holder"
                case inputType = "input_type"
                case type
                case iconEnd = "icon_end"
                case emailRegistration = "email_registration"
                case smsLocales = "locales"
                case aiInference = "ai_inference"
                case redactInput = "redact_input"
            }
        }

        struct Overrides: ThomasSerializable {
            var iconEnd: [ThomasPropertyOverride<IconEndInfo>]?

            enum CodingKeys: String, CodingKey {
                case iconEnd = "icon_end"
            }
        }

        enum TextInputType: String, ThomasSerializable {
            case email
            case number
            case text
            case textMultiline = "text_multiline"
            case sms
        }
    }


    struct Toggle: BaseInfo {
        var commonProperties: CommonViewProperties
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo
        var commonOverrides: CommonViewOverrides?

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .toggle
            var identifier: String
            var style: ThomasToggleStyleInfo
            var attributeName: ThomasAttributeName?
            var attributeValue: ThomasAttributeValue?

            enum CodingKeys: String, CodingKey {
                case style
                case identifier
                case attributeName = "attribute_name"
                case attributeValue = "attribute_value"
                case type
            }
        }
    }

    struct ToggleActions: ThomasSerializable {
        var stateActions: [ThomasStateAction]?
        //TODO: add outcome?

        enum CodingKeys: String, CodingKey {
            case stateActions = "state_actions"
        }
    }

    struct BasicToggleLayout: BaseInfo {
        let properties: Properties
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.properties = try decoder.decodeProperties()
            self.commonProperties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .basicToggleLayout
            var identifier: String
            var attributeName: ThomasAttributeName?
            var attributeValue: ThomasAttributeValue?
            var onToggleOn: ToggleActions
            var onToggleOff: ToggleActions
            var view: ThomasViewInfo
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case attributeName = "attribute_name"
                case attributeValue = "attribute_value"
                case onToggleOn = "on_toggle_on"
                case onToggleOff = "on_toggle_off"
                case view
                case type
                case backgrounds
            }
        }
    }

    struct CheckboxToggleLayout: BaseInfo {
        let properties: Properties
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.properties = try decoder.decodeProperties()
            self.commonProperties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .checkboxToggleLayout
            var identifier: String
            var onToggleOn: ToggleActions
            var onToggleOff: ToggleActions
            var view: ThomasViewInfo
            var reportingValue: AirshipJSON
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case onToggleOn = "on_toggle_on"
                case onToggleOff = "on_toggle_off"
                case view
                case reportingValue = "reporting_value"
                case type
                case backgrounds
            }
        }
    }

    struct RadioInputToggleLayout: BaseInfo {
        let properties: Properties
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.properties = try decoder.decodeProperties()
            self.commonProperties = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .radioInputToggleLayout
            var identifier: String
            var attributeValue: ThomasAttributeValue?
            var onToggleOn: ToggleActions
            var onToggleOff: ToggleActions
            var view: ThomasViewInfo
            var reportingValue: AirshipJSON
            var backgrounds: [ThomasBackground]?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case attributeValue = "attribute_value"
                case onToggleOn = "on_toggle_on"
                case onToggleOff = "on_toggle_off"
                case view
                case reportingValue = "reporting_value"
                case type
                case backgrounds
            }
        }
    }
    
    struct Checkbox: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .checkbox
            var reportingValue: AirshipJSON
            var style: ThomasToggleStyleInfo
            var identifier: String? // Added later so its treated as optional.

            enum CodingKeys: String, CodingKey {
                case style
                case reportingValue = "reporting_value"
                case type
                case identifier
            }
        }
    }

    struct RadioInput: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?
        var properties: Properties
        var accessible: ThomasAccessibleInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .radioInput
            var reportingValue: AirshipJSON
            var style: ThomasToggleStyleInfo
            var attributeValue: ThomasAttributeValue?
            var identifier: String? // Added later so its treated as optional.

            enum CodingKeys: String, CodingKey {
                case style
                case identifier
                case reportingValue = "reporting_value"
                case attributeValue = "attribute_value"
                case type
            }
        }
    }

    struct Score: BaseInfo {
        var commonProperties: CommonViewProperties
        var commonOverrides: CommonViewOverrides?

        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var validation: ThomasValidationInfo

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible, validation,
                overrides: commonOverrides
            )
        }

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.validation = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .score
            var identifier: String
            var style: ScoreStyle
            var attributeName: ThomasAttributeName?

            private enum CodingKeys: String, CodingKey {
                case identifier
                case style
                case attributeName = "attribute_name"
                case type
            }
        }

        enum ScoreStyle: ThomasSerializable {
            case numberRange(NumberRange)

            enum ScoreStyleType: String, ThomasSerializable {
                case numberRange = "number_range"
            }

            private enum CodingKeys: String, CodingKey {
                case type
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(ScoreStyleType.self, forKey: .type)

                self = switch type {
                case .numberRange: .numberRange(try NumberRange(from: decoder))
                }
            }

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .numberRange(let info): try info.encode(to: encoder)
                }
            }

            struct NumberRange: ThomasSerializable {
                let type: ScoreStyleType = .numberRange
                var spacing: Double?
                var bindings: Bindings
                var start: Int
                var end: Int
                let wrapping: Wrapping?

                struct Wrapping: ThomasSerializable {
                    let lineSpacing: Double?
                    let maxItemsPerLine: Int?

                    enum CodingKeys: String, CodingKey {
                        case lineSpacing = "line_spacing"
                        case maxItemsPerLine = "max_items_per_line"
                    }
                }

                enum CodingKeys: String, CodingKey {
                    case spacing
                    case bindings
                    case start
                    case end
                    case type
                    case wrapping
                }

                struct Bindings: ThomasSerializable {
                    var selected: Binding
                    var unselected: Binding
                }

                struct Binding: ThomasSerializable {
                    var shapes: [ThomasShapeInfo]?
                    var textAppearance: ThomasTextAppearance?

                    private enum CodingKeys: String, CodingKey {
                        case shapes
                        case textAppearance = "text_appearance"
                    }
                }
            }

        }
    }

    struct AsyncViewController: BaseInfo {
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var commonProperties: ThomasViewInfo.CommonViewProperties
        var commonOverrides: ThomasViewInfo.CommonViewOverrides?

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
        }

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides
            )
        }

        struct RetryingConfig: ThomasSerializable {
            /// Max retries after failures; if the key is omitted, defaults to `Defaults.maxRetries`. If set to `<= 0`, no retries.
            var maxRetries: Int
            /// First backoff delay; `Defaults.initialBackoffSeconds` if omitted.
            var initialBackoff: TimeInterval
            /// Upper bound for backoff; `Defaults.maxBackoffSeconds` if omitted.
            var maxBackoff: TimeInterval

            private enum CodingKeys: String, CodingKey {
                case maxRetries = "max_retries"
                case initialBackoff = "initial_backoff_seconds"
                case maxBackoff = "max_backoff_seconds"
            }

            private enum Defaults {
                static let maxRetries: Int = 3
                static let initialBackoffSeconds: TimeInterval = 1.0
                static let maxBackoffSeconds: TimeInterval = 10.0
            }

            /// Defaults when the `retry` object or individual fields are omitted from JSON.
            static let defaultRetryConfiguration: RetryingConfig = RetryingConfig(
                maxRetries: Defaults.maxRetries,
                initialBackoff: Defaults.initialBackoffSeconds,
                maxBackoff: Defaults.maxBackoffSeconds
            )

            init(
                maxRetries: Int,
                initialBackoff: TimeInterval,
                maxBackoff: TimeInterval
            ) {
                self.maxRetries = maxRetries
                self.initialBackoff = initialBackoff
                self.maxBackoff = maxBackoff
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.maxRetries = try container.decodeIfPresent(Int.self, forKey: .maxRetries) ?? Defaults.maxRetries
                self.initialBackoff = try container.decodeIfPresent(TimeInterval.self, forKey: .initialBackoff)
                    ?? Defaults.initialBackoffSeconds
                self.maxBackoff = try container.decodeIfPresent(TimeInterval.self, forKey: .maxBackoff)
                    ?? Defaults.maxBackoffSeconds
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(maxRetries, forKey: .maxRetries)
                try container.encode(initialBackoff, forKey: .initialBackoff)
                try container.encode(maxBackoff, forKey: .maxBackoff)
            }
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .asyncViewController
            var retry: RetryingConfig
            var request: Request
            var placeholder: ThomasViewInfo
            var identifier: String

            private enum CodingKeys: String, CodingKey {
                case type
                case retry
                case request
                case placeholder
                case identifier
            }

            init(
                retry: RetryingConfig = .defaultRetryConfiguration,
                request: Request,
                placeholder: ThomasViewInfo,
                identifier: String
            ) {
                self.retry = retry
                self.request = request
                self.placeholder = placeholder
                self.identifier = identifier
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                _ = try container.decode(ViewType.self, forKey: .type)
                self.retry = try container.decodeIfPresent(RetryingConfig.self, forKey: .retry)
                    ?? .defaultRetryConfiguration
                self.request = try container.decode(Request.self, forKey: .request)
                self.placeholder = try container.decode(ThomasViewInfo.self, forKey: .placeholder)
                self.identifier = try container.decode(String.self, forKey: .identifier)
            }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(type, forKey: .type)
                try container.encode(retry, forKey: .retry)
                try container.encode(request, forKey: .request)
                try container.encode(placeholder, forKey: .placeholder)
                try container.encode(identifier, forKey: .identifier)
            }
        }


        enum RequestType: String, ThomasSerializable {
            case content
        }

        enum Request: ThomasSerializable {
            case content(ContentRequest)

            enum Auth: ThomasSerializable {
                case app
                case contact
                case channel
            }

            private enum CodingKeys: String, CodingKey {
                case type
            }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                let type = try container.decode(RequestType.self, forKey: .type)

                self = switch type {
                case .content: .content(try ContentRequest(from: decoder))
                }
            }

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .content(let info): try info.encode(to: encoder)
                }
            }

            struct ContentRequest: ThomasSerializable {
                let type: RequestType = .content
                var url: URL
                var auth: Auth?

                private enum CodingKeys: String, CodingKey {
                    case type
                    case url
                    case auth
                }
            }
        }
    }

    struct IconView: BaseInfo {
        var properties: Properties
        var accessible: ThomasAccessibleInfo
        var commonProperties: ThomasViewInfo.CommonViewProperties
        var commonOverrides: ThomasViewInfo.CommonViewOverrides?
        var overrides: Overrides?

        init(from decoder: any Decoder) throws {
            self.commonProperties = try decoder.decodeProperties()
            self.properties = try decoder.decodeProperties()
            self.accessible = try decoder.decodeProperties()
            self.commonOverrides = try decoder.decodeOverrides()
            self.overrides = try decoder.decodeOverrides()
        }

        func encode(to encoder: any Encoder) throws {
            try encoder.encode(
                properties: commonProperties, properties, accessible,
                overrides: commonOverrides, overrides
            )
        }

        struct Properties: ThomasSerializable {
            let type: ViewType = .iconView
            var icon: ThomasIconInfo

            private enum CodingKeys: String, CodingKey {
                case type
                case icon
            }
        }

        struct Overrides: ThomasSerializable {
            var icon: [ThomasPropertyOverride<ThomasIconInfo>]?
        }
    }

    struct CommonViewOverrides: ThomasSerializable {
        var border: [ThomasPropertyOverride<ThomasBorder>]?
        var backgroundColor: [ThomasPropertyOverride<ThomasColor>]?
        var shadow: [ThomasPropertyOverride<ThomasShadow>]?

        enum CodingKeys: String, CodingKey {
            case border
            case backgroundColor = "background_color"
            case shadow
        }
    }

    struct CommonViewProperties: ThomasSerializable {
        var border: ThomasBorder?
        var backgroundColor: ThomasColor?
        var shadow: ThomasShadow?
        var visibility: ThomasVisibilityInfo?
        var eventHandlers: [ThomasEventHandler]?
        var enabled: [ThomasEnableBehavior]?
        var stateTriggers: [ThomasStateTriggers]?

        enum CodingKeys: String, CodingKey {
            case border
            case backgroundColor = "background_color"
            case shadow
            case visibility
            case eventHandlers = "event_handlers"
            case enabled
            case stateTriggers = "state_triggers"
        }
    }
}

fileprivate extension Encoder {
    func encode(properties: (any Encodable)?..., overrides: (any Encodable)?...) throws {
        try properties.forEach { codable in
            try codable?.encode(to: self)
        }

        let overrides = overrides.compactMap { $0 }
        if !overrides.isEmpty {
            try ViewOverridesEncodable(overrides: overrides).encode(to: self)
        }
    }
}

fileprivate extension Decoder {
    func decodeProperties<T: Decodable>() throws -> T {
        return try T(from: self)
    }

    func decodeOverrides<T: Decodable>() throws -> T? {
        return try ViewOverridesDecodable<T>(from: self).overrides
    }
}

fileprivate struct ViewOverridesEncodable: Encodable {
    private let wrapper: Wrapper?

    init(overrides: [any Encodable]) {
        self.wrapper = Wrapper(overrides: overrides)
    }

    enum CodingKeys: String, CodingKey {
        case wrapper = "view_overrides"
    }

    struct Wrapper: Encodable {
        fileprivate var overrides: [any Encodable]
        func encode(to encoder: any Encoder) throws {
            try overrides.forEach {
                try $0.encode(to: encoder)
            }
        }
    }
}

fileprivate struct ViewOverridesDecodable<T: Decodable>: Decodable {
    fileprivate var overrides: T?
    enum CodingKeys: String, CodingKey {
        case overrides = "view_overrides"
    }
}
