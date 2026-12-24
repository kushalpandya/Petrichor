import Foundation

/// Zoom level for lyric lines, stepped through by the zoom controls overlaid on
/// the lyrics view. Applied as a multiplier on top of each host's base size, so
/// the main window, Mini Player and Immersive mode keep their relative
/// proportions while all growing (or shrinking) together.
enum LyricsTextSize: String, CaseIterable {
    case small
    case standard
    case large
    case extraLarge
    case huge

    var scale: CGFloat {
        switch self {
        case .small: return 0.85
        case .standard: return 1.0
        case .large: return 1.3
        case .extraLarge: return 1.6
        case .huge: return 2.0
        }
    }

    /// The next size up, or `nil` at the largest size.
    var larger: LyricsTextSize? {
        step(by: 1)
    }

    /// The next size down, or `nil` at the smallest size.
    var smaller: LyricsTextSize? {
        step(by: -1)
    }

    private func step(by offset: Int) -> LyricsTextSize? {
        let sizes = Self.allCases
        guard let index = sizes.firstIndex(of: self) else { return nil }
        let target = index + offset
        return sizes.indices.contains(target) ? sizes[target] : nil
    }
}
