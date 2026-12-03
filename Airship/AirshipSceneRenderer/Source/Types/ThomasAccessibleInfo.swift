/* Copyright Airship and Contributors */

struct ThomasAccessibleInfo: ThomasSerializable {
    var contentDescription: String?
    var localizedContentDescription: Localized?
    var accessibilityHidden: Bool?

    struct Localized: ThomasSerializable {
        var ref: String?
        var refs: [String]?
        var fallback: String
    }

    enum CodingKeys: String, CodingKey {
        case contentDescription = "content_description"
        case localizedContentDescription = "localized_content_description"
        case accessibilityHidden = "accessibility_hidden"
    }
}

extension ThomasAccessibleInfo {

    /// Returns this info with any matching description override applied.
    ///
    /// A matching override of either description replaces both declared ones, so a declared
    /// `content_description` can't hide a matching `localized_content_description` override.
    ///
    /// - Parameters:
    ///   - state: The state the overrides match against.
    ///   - contentDescription: The `content_description` overrides, if any.
    ///   - localizedContentDescription: The `localized_content_description` overrides, if any.
    /// - Returns: The info with the descriptions to use.
    @MainActor
    func resolvingDescriptions(
        state: ThomasState,
        contentDescription: [ThomasPropertyOverride<String>]?,
        localizedContentDescription: [ThomasPropertyOverride<Localized>]?
    ) -> ThomasAccessibleInfo {
        let overriddenDescription = ThomasPropertyOverride.resolveOptional(
            state: state,
            overrides: contentDescription
        )
        let overriddenLocalized = ThomasPropertyOverride.resolveOptional(
            state: state,
            overrides: localizedContentDescription
        )
        guard overriddenDescription != nil || overriddenLocalized != nil else { return self }

        var resolved = self
        resolved.contentDescription = overriddenDescription
        resolved.localizedContentDescription = overriddenLocalized
        return resolved
    }
}
