//
// Lyrics+Translation
//
// Translation pairing, script detection, and inline-translation helpers.
//

import Foundation

extension LyricLine {
    /// Character scripts used only to decide whether two adjacent lines look like
    /// an original/translation pair when the file has no explicit pairing markers.
    enum Script: Hashable {
        case kana
        case hangul
        case han
        case latin
        case cyrillic
        case other
    }

    /// Many NetEase / tagger-produced LRC files keep the translation on the same
    /// line, separated by a thin space (U+2009) rather than by a second timestamp.
    /// Split that form into the same `text` + `translation` pair the UI renders.
    static func splitInlineTranslation(_ text: String) -> (text: String, translation: String?) {
        let separators: [Character] = ["\u{2009}", "\u{202F}"]
        guard let separator = separators.compactMap({ text.firstIndex(of: $0) }).min() else {
            return (text, nil)
        }

        let original = String(text[..<separator]).trimmingCharacters(in: .whitespaces)
        let translation = String(text[text.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
        guard !original.isEmpty,
              !translation.isEmpty,
              original != translation,
              translation.rangeOfCharacter(from: .letters) != nil else {
            return (text, nil)
        }
        return (original, translation)
    }

    static func splittingInlineTranslation(in line: LyricLine) -> LyricLine {
        let split = splitInlineTranslation(line.text)
        guard let inlineTranslation = split.translation else { return line }

        let translation: String
        if let existing = line.translation, !existing.isEmpty {
            translation = existing + "\n" + inlineTranslation
        } else {
            translation = inlineTranslation
        }

        return LyricLine(
            text: split.text,
            translation: translation,
            startTime: line.startTime,
            endTime: line.endTime
        )
    }

    // MARK: - Script heuristics

    private static func scriptCounts(of text: String) -> [Script: Int] {
        var counts: [Script: Int] = [:]
        for scalar in text.unicodeScalars {
            guard let script = script(of: scalar) else { continue }
            counts[script, default: 0] += 1
        }
        return counts
    }

    private static func script(of scalar: Unicode.Scalar) -> Script? {
        switch scalar.value {
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D:
            return .kana
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xD7B0...0xD7FF:
            return .hangul
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FA1F:
            return .han
        case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F, 0x1E00...0x1EFF, 0xFF21...0xFF5A:
            return .latin
        case 0x0400...0x04FF:
            return .cyrillic
        default:
            return nil
        }
    }

    /// True when a line has enough script signal to participate in pairing.
    static func hasRecognizableScript(_ text: String) -> Bool {
        primaryScript(from: scriptCounts(of: text)) != nil
    }

    private static func primaryScript(from counts: [Script: Int]) -> Script? {
        // Kana wins over the Han characters in a Japanese line; ties are resolved
        // by the raw counts for the remaining scripts.
        if counts[.kana, default: 0] > 0 { return .kana }
        guard let dominant = counts.max(by: { $0.value < $1.value }) else { return nil }
        return dominant.value > 0 ? dominant.key : nil
    }

    /// Credits/sections that can be dropped outright: they must be delimited by a
    /// colon, or be a complete bracket section. Prefix-only lines stay in the lyric
    /// stream so real lines such as "录音室里只剩我一个人" are not deleted.
    static func isHardMetadataLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]") { return true }

        let lowercased = trimmed.lowercased()
        for prefix in hardMetadataPrefixes where lowercased.hasPrefix(prefix) {
            let rest = lowercased.dropFirst(prefix.count)
            let restTrimmed = rest.drop { $0 == " " || $0 == "\t" }
            if restTrimmed.first == ":" || restTrimmed.first == "：" {
                return true
            }
        }
        return false
    }

    private static let hardMetadataPrefixes = [
        "作词", "作曲", "编曲", "制作", "录音", "混音", "母带", "词", "曲",
        "lyrics", "lyric", "composer", "composed by", "arranged by",
        "arranger", "written by", "produced by", "producer", "mixed by",
        "mastered by"
    ]

    /// Credits and section markers sometimes use a different script from the line
    /// before them and must not be folded in as translations.
    static func isNonLyricMetadata(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }

        // [Chorus] 啦啦啦, [Verse 1], etc.
        if trimmed.hasPrefix("["), trimmed.contains("]") { return true }

        let lowercased = trimmed.lowercased()
        let prefixes = [
            "作词", "作曲", "编曲", "词：", "曲：", "制作", "混音", "录音", "母带",
            "lyrics", "lyric", "composer", "composed by", "arranged by",
            "arranger", "written by", "produced by", "producer", "mixed by",
            "mastered by"
        ]
        return prefixes.contains { lowercased.hasPrefix($0) }
    }

    static func isLikelyTranslationPair(_ lhs: String, _ rhs: String) -> Bool {
        guard !isNonLyricMetadata(lhs), !isNonLyricMetadata(rhs) else { return false }

        let leftCounts = scriptCounts(of: lhs)
        let rightCounts = scriptCounts(of: rhs)
        guard let leftPrimary = primaryScript(from: leftCounts),
              let rightPrimary = primaryScript(from: rightCounts) else {
            return false
        }
        guard leftPrimary != rightPrimary else { return false }

        // Japanese (kana + Han) vs Chinese (Han only) share the Han script but are
        // still an obvious translation pair; the primary-script check above already
        // catches this because kana outranks Han, so no extra branch is needed.
        return true
    }
}
