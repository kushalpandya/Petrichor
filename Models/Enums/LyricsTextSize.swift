import Foundation

/// User-selectable size for lyric lines. Applied as a multiplier on top of each
/// host's base size, so the main window, Mini Player and Immersive mode keep
/// their relative proportions while all growing (or shrinking) together.
enum LyricsTextSize: String, CaseIterable {
    case small
    case standard
    case large
    case extraLarge
    case huge

    var displayName: String {
        switch self {
        case .small: return String(localized: "Small")
        case .standard: return String(localized: "Default")
        case .large: return String(localized: "Large")
        case .extraLarge: return String(localized: "Extra Large")
        case .huge: return String(localized: "Huge")
        }
    }

    var scale: CGFloat {
        switch self {
        case .small: return 0.85
        case .standard: return 1.0
        case .large: return 1.3
        case .extraLarge: return 1.6
        case .huge: return 2.0
        }
    }
}
