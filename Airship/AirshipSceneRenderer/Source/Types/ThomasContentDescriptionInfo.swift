/* Copyright Airship and Contributors */

import Foundation
@_spi(AirshipInternal) import AirshipBasement

/// Layout-authored description of what the content is about (`content_description`).
///
/// Unlike a view's accessibility label, this describes the *message* for machine consumers
/// rather than for a screen reader — today, the on-device model that ranks pending embedded
/// instances for `.ai` selection. It lives on the layout root so a scene carries one
/// description no matter how many views it renders.
struct ThomasContentDescriptionInfo: ThomasSerializable {
    /// A short, self-describing summary of the content
    /// (e.g. "Spring sale on cat trees, toys, and grooming supplies").
    var description: String?

    /// Layout-authored user context — facts about the person this content was composed for
    /// (interests, how they were targeted) that the app's own context provider can't know.
    ///
    /// Merged with the app provider's context rather than attached to this layout, exactly
    /// as `ai_inference.additional_context` is for text inputs: one pooled context, rendered
    /// in one section, trimmed by `priority` when the model's input budget is tight. Write
    /// facts about the *user* here; what the content itself is goes in `description`.
    var additionalContext: [ThomasAIContextItemInfo]?

    enum CodingKeys: String, CodingKey {
        case description
        case additionalContext = "additional_context"
    }
}

extension ThomasContentDescriptionInfo {
    /// Decodes the description, dropping any `additional_context` item that doesn't decode.
    ///
    /// `content_description` is advisory, so a malformed entry costs the layout that piece of
    /// context rather than its ability to render. A text input's `ai_inference` stays strict.
    ///
    /// - Parameter decoder: The decoder to read from.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.description = try container.decodeIfPresent(String.self, forKey: .description)
        self.additionalContext = try container
            .decodeIfPresent([DroppingMalformedContextItem].self, forKey: .additionalContext)?
            .compactMap(\.item)
    }
}

/// One `additional_context` entry, or nil if it didn't decode.
private struct DroppingMalformedContextItem: Decodable {
    let item: ThomasAIContextItemInfo?

    init(from decoder: any Decoder) throws {
        do {
            self.item = try ThomasAIContextItemInfo(from: decoder)
        } catch {
            AirshipLogger.warn("Dropping malformed content_description additional_context item: \(error)")
            self.item = nil
        }
    }
}
