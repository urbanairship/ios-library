/* Copyright Airship and Contributors */

import Foundation
import Testing

@testable import AirshipBasement
@testable @_spi(AirshipInternal) import AirshipSceneRenderer

@Suite(.timeLimit(.minutes(1)))
struct LayoutModelsTest {

    @Test
    func size() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": {
                            "width": "60%",
                            "height": "60%"
                        },
                        "placement": {
                            "horizontal": "center",
                            "vertical": "center"
                        }
                    }
                },
                "version": 1,
                "view": {
                  "type": "container",
                  "items": [
                    {
                      "position": {
                        "horizontal": "center",
                        "vertical": "center"
                      },
                      "size": {
                        "height": "auto",
                        "width": "75%"
                      },
                      "view": {
                        "type": "empty_view"
                      }
                    }
                  ]
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        guard case .container(let container) = layout.view else {
            Issue.record("Expected container view")
            return
        }

        let size = container.properties.items.first?.size

        #expect(ThomasSizeConstraint.auto == size?.height)
        #expect(ThomasSizeConstraint.percent(75) == size?.width)
    }

    @Test
    func contentDescriptionDropsMalformedContextItems() throws {
        let json = """
            {
                "presentation": {
                    "type": "embedded",
                    "embedded_id": "home",
                    "default_placement": { "size": { "width": "100%", "height": "auto" } }
                },
                "version": 1,
                "content_description": {
                    "description": "Free shipping this weekend",
                    "additional_context": [
                        { "priority": -5 },
                        "not an object",
                        { "content": "Cart abandoned in the last 48 hours", "priority": -2 }
                    ]
                },
                "view": { "type": "empty_view" }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        #expect(layout.contentDescription?.description == "Free shipping this weekend")
        #expect(layout.contentDescription?.additionalContext == [
            ThomasAIContextItemInfo(content: "Cart abandoned in the last 48 hours", priority: -2)
        ])
    }

    @Test
    func backgroundsOnContainer() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "80%", "height": "auto" },
                        "placement": { "horizontal": "center", "vertical": "center" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "container",
                    "items": [],
                    "backgrounds": [
                        {
                            "type": "color",
                            "color": { "default": { "hex": "#0B1B33", "alpha": 1 } }
                        },
                        {
                            "type": "gradient",
                            "gradient": {
                                "style": "linear",
                                "angle": 180,
                                "stops": [
                                    { "color": { "default": { "hex": "#000000", "alpha": 0 } }, "position": 0 },
                                    { "color": { "default": { "hex": "#000000", "alpha": 0.6 } }, "position": 1 }
                                ]
                            },
                            "blend_mode": "multiply"
                        },
                        {
                            "type": "media",
                            "media_type": "image",
                            "url": "https://example.com/hero.jpg",
                            "media_fit": "fit_crop",
                            "opacity": 0.9
                        }
                    ]
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        guard case .container(let container) = layout.view else {
            Issue.record("Expected container view")
            return
        }

        let backgrounds = container.properties.backgrounds
        #expect(backgrounds?.count == 3)

        guard case .color(let colorLayer) = backgrounds?[0] else {
            Issue.record("Expected a color background")
            return
        }
        #expect(colorLayer.blendMode == nil)

        guard case .gradient(let gradientLayer) = backgrounds?[1] else {
            Issue.record("Expected a gradient background")
            return
        }
        #expect(gradientLayer.gradient.style == .linear)
        #expect(gradientLayer.gradient.stops.count == 2)
        #expect(gradientLayer.blendMode == .multiply)

        guard case .media(let mediaLayer) = backgrounds?[2] else {
            Issue.record("Expected a media background")
            return
        }
        #expect(mediaLayer.mediaFit == .fitCrop)
        #expect(mediaLayer.opacity == 0.9)

        // Round trip
        let encoded = try JSONEncoder().encode(layout)
        let restored = try JSONDecoder().decode(AirshipLayout.self, from: encoded)
        #expect(restored == layout)
    }

    @Test
    func parallaxOnlyOnScrollLayoutAndPager() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "80%", "height": "80%" },
                        "placement": { "horizontal": "center", "vertical": "center" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "scroll_layout",
                    "direction": "vertical",
                    "view": { "type": "empty_view" },
                    "backgrounds": [
                        {
                            "type": "media",
                            "media_type": "image",
                            "url": "https://example.com/hero.jpg",
                            "media_fit": "fit_crop",
                            "parallax": { "factor": 0.4 }
                        },
                        {
                            "type": "color",
                            "color": { "default": { "hex": "#000000", "alpha": 0.5 } }
                        }
                    ]
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        guard case .scrollLayout(let scrollLayout) = layout.view else {
            Issue.record("Expected scroll_layout view")
            return
        }

        let backgrounds = scrollLayout.properties.backgrounds
        #expect(backgrounds?.count == 2)
        #expect(backgrounds?[0].parallax == ThomasParallax(factor: 0.4))
        // A layer that leaves parallax out (e.g. a static color) simply has none.
        #expect(backgrounds?[1].parallax == nil)

        guard case .media(let mediaLayer) = backgrounds?[0].background else {
            Issue.record("Expected a media background")
            return
        }
        #expect(mediaLayer.mediaFit == .fitCrop)

        // `Container`'s `backgrounds` is `[ThomasBackground]?`, which has no `parallax`
        // case at all -- putting one there is a compile error, not a decode failure,
        // so there is nothing to exercise here at runtime.

        // Round trip
        let encoded = try JSONEncoder().encode(layout)
        let restored = try JSONDecoder().decode(AirshipLayout.self, from: encoded)
        #expect(restored == layout)
    }

    @Test
    func complexExample() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": {
                            "width": "60%",
                            "height": "60%"
                        },
                        "placement": {
                            "horizontal": "center",
                            "vertical": "center"
                        }
                    }
                },
                "version": 1,
                "view": {
                  "type": "container",
                  "items": [
                    {
                      "position": {
                        "horizontal": "center",
                        "vertical": "center"
                      },
                      "size": {
                        "height": "100%",
                        "width": "100%"
                      },
                      "view": {
                        "type": "linear_layout",
                        "direction": "vertical",
                        "items": [
                          {
                            "position": {
                              "horizontal": "center",
                              "vertical": "center"
                            },
                            "margin": {
                              "top": 0,
                              "bottom": 0,
                              "start": 16,
                              "end": 16
                            },
                            "size": {
                              "width": "100%",
                              "height": "auto"
                            },
                            "view": {
                              "type": "label_button",
                              "identifier": "BUTTON",
                              "background_color": { "default": { "hex": "#FF00FF" } },
                              "label": {
                                "type": "label",
                                "text_appearance": {
                                    "font_size": 24,
                                    "alignment": "center",
                                    "text_styles": [
                                      "bold",
                                      "italic",
                                      "underlined"
                                    ],
                                    "font_families": [
                                      "permanent_marker"
                                    ],
                                    "color": { "default": { "hex": "#FF00FF"} }
                                },
                                "text": "NO"
                              }
                            }
                          }
                        ]
                      }
                    }
                  ]
                }
            }
            """

        _ = try decode(json.data(using: .utf8)!)
    }

    @Test
    func stackImageView() throws {
        let json = """
            {
                "presentation": {
                    "type": "banner",
                    "default_placement": {
                        "size": {
                            "width": "100%",
                            "height": "auto"
                        },
                        "position": {
                            "horizontal": "center",
                            "vertical": "bottom"
                        }
                    }
                },
                "version": 1,
                "view": {
                  "type": "container",
                  "items": [
                    {
                      "position": {
                        "horizontal": "center",
                        "vertical": "top"
                      },
                      "size": {
                        "height": 4,
                        "width": 36
                      },
                      "view": {
                        "type": "stack_image_view",
                        "identifier": "nub",
                        "content_description": "Nub",
                        "items": [
                          {
                            "type": "shape",
                            "shape": {
                              "type": "rectangle",
                              "color": { "default": { "hex": "#000000", "alpha": 0.42 } },
                              "border": { "radius": 2 }
                            }
                          },
                          {
                            "type": "image_url",
                            "url": "https://example.com/nub.png",
                            "media_fit": "center_inside"
                          }
                        ]
                      }
                    }
                  ]
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        guard
            case .container(let container) = layout.view,
            case .stackImageView(let stackImageView) = container.properties.items.first?.view
        else {
            Issue.record("Expected container with a stack_image_view item")
            return
        }

        #expect(stackImageView.properties.identifier == "nub")
        #expect(stackImageView.properties.items.count == 2)
        #expect(stackImageView.accessible.contentDescription == "Nub")

        // image_url items should be prefetched
        #expect(layout.urlInfos == [.image(url: "https://example.com/nub.png")])

        // Round trip
        let encoded = try JSONEncoder().encode(layout)
        let restored = try JSONDecoder().decode(AirshipLayout.self, from: encoded)
        #expect(restored == layout)
    }

    @Test
    func stackImageViewOverrides() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "100%", "height": "100%" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "stack_image_view",
                    "identifier": "nub",
                    "content_description": "Nub",
                    "items": [
                        { "type": "icon", "icon": { "type": "icon", "icon": "close", "color": { "default": { "type": "hex", "hex": "#000000", "alpha": 1 } } } }
                    ],
                    "view_overrides": {
                        "items": [
                            {
                                "when_state_matches": { "key": "flag", "value": { "equals": true } },
                                "value": [
                                    { "type": "image_url", "url": "https://example.com/override.png", "media_fit": "center_inside" }
                                ]
                            }
                        ],
                        "content_description": [
                            { "when_state_matches": { "key": "flag", "value": { "equals": true } }, "value": "Override" }
                        ],
                        "localized_content_description": [
                            { "value": { "ref": "nub_ref", "fallback": "Localized" } }
                        ]
                    }
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        guard case .stackImageView(let stackImageView) = layout.view else {
            Issue.record("Expected a stack_image_view")
            return
        }

        let overrides = try #require(stackImageView.overrides)
        #expect(overrides.items?.first?.value?.count == 1)
        #expect(overrides.contentDescription?.first?.value == "Override")
        #expect(overrides.localizedContentDescription?.first?.value?.ref == "nub_ref")

        // image_url items inside overrides should be prefetched
        #expect(layout.urlInfos == [.image(url: "https://example.com/override.png")])

        // Round trip
        let encoded = try JSONEncoder().encode(layout)
        let restored = try JSONDecoder().decode(AirshipLayout.self, from: encoded)
        #expect(restored == layout)
    }

    @Test
    func stackImageURLItemScale() throws {
        let json = """
            { "type": "image_url", "url": "https://example.com/icon.png", "media_fit": "center_inside", "scale": 0.5 }
            """
        let item = try JSONDecoder().decode(ThomasViewInfo.StackImageButton.Item.self, from: Data(json.utf8))
        guard case .imageURL(let info) = item else {
            Issue.record("Expected an image_url item")
            return
        }
        #expect(info.scale == 0.5)

        let encoded = try JSONEncoder().encode(item)
        let encodedJSON = try JSONDecoder().decode(AirshipJSON.self, from: encoded)
        #expect(encodedJSON.object?["scale"] == .number(0.5))
        #expect(try JSONDecoder().decode(ThomasViewInfo.StackImageButton.Item.self, from: encoded) == item)
    }

    @Test
    func stackImageURLItemWithoutScale() throws {
        let json = """
            { "type": "image_url", "url": "https://example.com/icon.png", "media_fit": "center_inside" }
            """
        let item = try JSONDecoder().decode(ThomasViewInfo.StackImageButton.Item.self, from: Data(json.utf8))
        guard case .imageURL(let info) = item else {
            Issue.record("Expected an image_url item")
            return
        }
        #expect(info.scale == nil)

        let encoded = try JSONEncoder().encode(item)
        let encodedJSON = try JSONDecoder().decode(AirshipJSON.self, from: encoded)
        #expect(encodedJSON.object?.keys.contains("scale") == false)
        #expect(try JSONDecoder().decode(ThomasViewInfo.StackImageButton.Item.self, from: encoded) == item)
    }

    @Test
    func backgroundMediaIsPrefetched() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "80%", "height": "80%" },
                        "placement": { "horizontal": "center", "vertical": "center" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "container",
                    "items": [],
                    "backgrounds": [
                        {
                            "type": "media",
                            "media_type": "image",
                            "url": "https://example.com/hero.jpg",
                            "media_fit": "fit_crop"
                        },
                        {
                            "type": "color",
                            "color": { "default": { "hex": "#000000", "alpha": 0.5 } }
                        }
                    ]
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        #expect(layout.urlInfos == [.image(url: "https://example.com/hero.jpg")])
    }

    @Test
    func backgroundImageOverrideIsPrefetched() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "80%", "height": "80%" },
                        "placement": { "horizontal": "center", "vertical": "center" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "container",
                    "items": [],
                    "backgrounds": [
                        {
                            "type": "media",
                            "media_type": "image",
                            "url": "https://example.com/a.jpg",
                            "media_fit": "fit_crop",
                            "view_overrides": {
                                "url": [
                                    {
                                        "when_state_matches": { "scope": ["backdrop"], "value": { "equals": "b" } },
                                        "value": "https://example.com/b.jpg"
                                    }
                                ]
                            }
                        }
                    ]
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        #expect(layout.urlInfos == [
            .image(url: "https://example.com/a.jpg"),
            .image(url: "https://example.com/b.jpg")
        ])
    }

    @Test
    func pagerBackgroundVideoIsPrefetched() throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "80%", "height": "80%" },
                        "placement": { "horizontal": "center", "vertical": "center" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "pager_controller",
                    "identifier": "pager",
                    "view": {
                        "type": "pager",
                        "items": [],
                        "backgrounds": [
                            {
                                "type": "media",
                                "media_type": "video",
                                "url": "https://example.com/loop.mp4",
                                "media_fit": "fit_crop",
                                "prefetch": true,
                                "parallax": { "factor": 0.3 }
                            }
                        ]
                    }
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        #expect(layout.urlInfos == [.video(url: "https://example.com/loop.mp4", prefetch: true)])
    }

    @Test(arguments: [
        ("video", "https://example.com/clip.mp4", true),
        ("video", "https://example.com/live.m3u8?token=1", false),
        ("video", "https://example.com/stream.mpd", false),
        ("youtube", "https://www.youtube.com/embed/abc", false),
        ("vimeo", "https://player.vimeo.com/video/123", false),
    ])
    func onlyPlainVideoFilesArePrefetched(mediaType: String, url: String, prefetch: Bool) throws {
        let json = """
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": {
                        "size": { "width": "100%", "height": "100%" }
                    }
                },
                "version": 1,
                "view": {
                    "type": "media",
                    "media_type": "\(mediaType)",
                    "media_fit": "center_inside",
                    "url": "\(url)",
                    "prefetch": true
                }
            }
            """

        let layout = try decode(json.data(using: .utf8)!)
        #expect(layout.urlInfos == [.video(url: url, prefetch: prefetch)])
    }

    @Test(arguments: [
        ("image", nil, URLInfo.image(url: "https://example.com/media", prefetch: true)),
        ("image", false, URLInfo.image(url: "https://example.com/media", prefetch: false)),
        ("video", nil, URLInfo.video(url: "https://example.com/media", prefetch: false)),
        ("video", true, URLInfo.video(url: "https://example.com/media", prefetch: true)),
    ])
    func mediaPrefetchFlag(mediaType: String, prefetch: Bool?, expected: URLInfo) throws {
        let flag = prefetch.map { #", "prefetch": \#($0)"# } ?? ""
        let media = """
            "type": "media", "media_type": "\(mediaType)", "media_fit": "center_inside",
            "url": "https://example.com/media"\(flag)
            """

        let view = try decode(Data("""
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": { "size": { "width": "100%", "height": "100%" } }
                },
                "version": 1,
                "view": { \(media) }
            }
            """.utf8))
        #expect(view.urlInfos == [expected])

        let background = try decode(Data("""
            {
                "presentation": {
                    "type": "modal",
                    "default_placement": { "size": { "width": "100%", "height": "100%" } }
                },
                "version": 1,
                "view": { "type": "container", "items": [], "backgrounds": [{ \(media) }] }
            }
            """.utf8))
        #expect(background.urlInfos == [expected])

        // The flag survives re-encoding
        #expect(try decode(JSONEncoder().encode(view)).urlInfos == [expected])
        #expect(try decode(JSONEncoder().encode(background)).urlInfos == [expected])
    }

    @Test
    func backgroundVideoTakesTouchesOnlyWithControls() throws {
        func layer(_ video: String) throws -> ThomasBackground {
            try JSONDecoder().decode(ThomasBackground.self, from: Data("""
                {
                    "type": "media",
                    "media_type": "video",
                    "url": "https://example.com/loop.mp4",
                    "media_fit": "fit_crop"
                    \(video)
                }
                """.utf8))
        }

        #expect(try layer("").acceptsTouches == false)

        let shown = try layer(#", "video": { "show_controls": true, "autoplay": true }"#)
        guard case .media(.video(let shownMedia)) = shown else {
            Issue.record("Expected a video media background")
            return
        }
        #expect(shownMedia.playerInfo.properties.video?.showControls == true)
        #expect(shownMedia.playerInfo.properties.video?.autoplay == true)
        #expect(shownMedia.playerInfo.properties.url == "https://example.com/loop.mp4")
        #expect(shown.acceptsTouches == true)
    }

    @Test
    func viewShadowAndShadowOverrideDecode() throws {
        let json = """
            {
                "type": "container",
                "items": [],
                "shadow": {
                    "selectors": [
                        {
                            "platform": "android",
                            "shadow": {
                                "box_shadow": { "color": { "default": { "hex": "#FF0000", "alpha": 1 } }, "radius": 4, "blur_radius": 0 }
                            }
                        },
                        {
                            "shadow": {
                                "box_shadow": { "color": { "default": { "hex": "#000000", "alpha": 0.5 } }, "radius": 2, "blur_radius": 8, "offset_y": 4 }
                            }
                        }
                    ]
                },
                "view_overrides": {
                    "shadow": [
                        {
                            "when_state_matches": { "scope": ["pressed"], "value": { "equals": true } },
                            "value": {
                                "selectors": [
                                    { "shadow": { "box_shadow": { "color": { "default": { "hex": "#00FF00", "alpha": 1 } }, "radius": 0, "blur_radius": 16 } } }
                                ]
                            }
                        }
                    ]
                }
            }
            """

        let view = try JSONDecoder().decode(ThomasViewInfo.self, from: json.data(using: .utf8)!)
        guard case .container(let container) = view else {
            Issue.record("Expected a container")
            return
        }

        let selectors = try #require(container.commonProperties.shadow?.selectors)
        #expect(selectors.count == 2)
        #expect(selectors[0].platform == .android)
        #expect(selectors[1].platform == nil)
        #expect(selectors[1].shadow.boxShadow?.blurRadius == 8)
        #expect(selectors[1].shadow.boxShadow?.offsetY == 4)

        let override = try #require(container.commonOverrides?.shadow?.first)
        #expect(override.value?.selectors?.first?.shadow.boxShadow?.blurRadius == 16)

        let reencoded = try JSONDecoder().decode(
            ThomasViewInfo.self,
            from: try JSONEncoder().encode(view)
        )
        #expect(reencoded == view)
    }

    private func decode(_ data: Data) throws -> AirshipLayout {
        try JSONDecoder().decode(AirshipLayout.self, from: data)
    }
}
