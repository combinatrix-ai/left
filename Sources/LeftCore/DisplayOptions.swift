import Foundation

/// What the menubar title shows.
public enum TitlePreset: String, Codable, Sendable, CaseIterable {
    /// The one account to use next: its logo, what is left and when that resets.
    case next
    case bars
    /// Every title account: the provider's logo in the account colour, then the number.
    case logoNumber
    /// The template from the config.
    case custom

    /// Presets of earlier versions read as the default.
    public init(from decoder: Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .next
    }
}

public enum ResetFormat: String, Codable, Sendable, CaseIterable {
    /// `2d17h`
    case relative
    /// `12/22 09:00`
    case absolute
    /// `2d17h · 12/22 09:00`
    case both
}
