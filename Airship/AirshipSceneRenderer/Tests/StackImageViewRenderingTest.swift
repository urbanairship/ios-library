/* Copyright Airship and Contributors */

#if !os(macOS) && !os(watchOS)

import SwiftUI
import Testing

@_spi(AirshipInternal) import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

@MainActor
struct StackImageViewRenderingTest {

    private final class StubThomasDelegate: ThomasDelegate {
        func onVisibilityChanged(isVisible: Bool, isForegrounded: Bool) {}
        func onReportingEvent(_ event: ThomasReportingEvent) {}
        func onDismissed(cancel: Bool) {}
        func onStateChanged(_ state: AirshipJSON) {}
    }

    private static let size = CGSize(width: 20, height: 20)

    private static func rectangle(_ hex: String) -> String {
        #"{"type": "shape", "shape": {"type": "rectangle", "color": {"default": {"hex": "\#(hex)", "alpha": 1}}}}"#
    }

    private let info: ThomasViewInfo.StackImageView

    init() throws {
        let json = """
            {
                "type": "stack_image_view",
                "identifier": "stack",
                "items": [\(Self.rectangle("#FF0000"))],
                "view_overrides": {
                    "items": [
                        {
                            "when_state_matches": { "key": "flag", "value": { "equals": true } },
                            "value": [\(Self.rectangle("#00FF00"))]
                        }
                    ]
                }
            }
            """
        guard
            case .stackImageView(let info) = try JSONDecoder().decode(ThomasViewInfo.self, from: Data(json.utf8))
        else {
            throw CocoaError(.coderReadCorrupt)
        }
        self.info = info
    }

    private func centerPixel(state: [String: AirshipJSON]) throws -> (r: Double, g: Double, b: Double, a: Double) {
        let thomasState = ThomasState(
            mutableState: ThomasState.MutableState(initialState: .object(state)),
            onStateChange: { _ in }
        )
        let view = StackImageView(
            info: info,
            constraints: ViewConstraints(width: Self.size.width, height: Self.size.height)
        )
        .environmentObject(ThomasEnvironment(delegate: StubThomasDelegate(), extensions: TestThomasExtensions()))
        .environmentObject(thomasState)

        let buffer = try #require(renderPixels(view, size: Self.size))
        return pixel(buffer, width: Int(Self.size.width), x: Int(Self.size.width) / 2, y: Int(Self.size.height) / 2)
    }

    @Test("renders the default items when no override matches")
    func defaultItems() throws {
        let center = try centerPixel(state: ["flag": false])
        #expect(center.r > 0.9 && center.g < 0.1)
    }

    @Test("renders the overridden items when the state matches")
    func overriddenItems() throws {
        let center = try centerPixel(state: ["flag": true])
        #expect(center.g > 0.9 && center.r < 0.1)
    }

    @Test("a matching localized description override replaces a declared plain one")
    func localizedOverrideReplacesDeclaredDescription() throws {
        let localized = try JSONDecoder().decode(
            [ThomasPropertyOverride<ThomasAccessibleInfo.Localized>].self,
            from: Data(#"[{"when_state_matches": {"key": "flag", "value": {"equals": true}}, "value": {"ref": "missing", "fallback": "On"}}]"#.utf8)
        )
        let declared = ThomasAccessibleInfo(contentDescription: "Off")

        let matched = declared.resolvingDescriptions(
            state: state(["flag": true]), contentDescription: nil, localizedContentDescription: localized
        )
        #expect(matched.contentDescription == nil)
        #expect(matched.localizedContentDescription?.fallback == "On")

        let unmatched = declared.resolvingDescriptions(
            state: state(["flag": false]), contentDescription: nil, localizedContentDescription: localized
        )
        #expect(unmatched.contentDescription == "Off")
    }

    private func state(_ values: [String: AirshipJSON]) -> ThomasState {
        ThomasState(mutableState: ThomasState.MutableState(initialState: .object(values)), onStateChange: { _ in })
    }
}

#endif
