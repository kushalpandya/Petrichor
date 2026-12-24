import Foundation

struct LyricLine: Identifiable, Codable, Equatable {
    var id = UUID()
    let text: String
    /// Translation / transliteration shown on the second row. Nil for mono lyrics.
    var translation: String?
    let startTime: TimeInterval // seconds
    var endTime: TimeInterval?  // seconds; nil for the last line

    init(
        text: String,
        translation: String? = nil,
        startTime: TimeInterval,
        endTime: TimeInterval? = nil
    ) {
        self.text = text
        self.translation = translation
        self.startTime = startTime
        self.endTime = endTime
    }
}

typealias Lyrics = [LyricLine]

extension Collection where Element == LyricLine {
    var hasTimedLyrics: Bool {
        contains { $0.startTime > 0 || $0.endTime != nil }
    }
}

extension LyricLine {
    // MARK: - Parsing primitives

    private struct RawEntry {
        let text: String
        let timestamps: [TimeInterval]
        /// True for an untimed line that immediately follows a timed line; SPL,
        /// NetEase and most bilingual LRC files place translations there.
        let isReference: Bool
    }

    private static let timeTagRegex = try? NSRegularExpression(
        pattern: "\\[(\\d+):(\\d+)(?:[.:](\\d+))?\\]"
    )
    private static let wordTagRegex = try? NSRegularExpression(
        pattern: "<\\d+:\\d+(?:\\.\\d+)?>"
    )
    private static let offsetRegex = try? NSRegularExpression(
        pattern: "^\\[offset:\\s*([+-]?\\d+)\\s*\\]$",
        options: [.caseInsensitive]
    )

    /// Normalize CRLF / lone CR line endings to LF so block- and line-splitting
    /// behave consistently regardless of how the lyric file was authored.
    private static func normalizingNewlines(_ string: String) -> String {
        string
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// Parse the lyrics from the LRC files.
    ///
    /// Bilingual files are represented in two common ways:
    /// - a translation line with the same timestamp as the original, or
    /// - an untimed translation line immediately after the original.
    ///
    /// Both forms are folded into a single `LyricLine` whose `translation` is
    /// rendered on a second row, so the pair highlights and scrolls as one unit.
    static func parseLRC(from lrcString: String) -> Lyrics {
        let lines = normalizingNewlines(lrcString).components(separatedBy: "\n")
        var rawEntries: [RawEntry] = []
        var lastEntryWasTimed = false
        var lastTimedText = ""
        var offset: TimeInterval = 0

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                lastEntryWasTimed = false
                lastTimedText = ""
                continue
            }

            if let parsedOffset = parseOffset(from: trimmed) {
                offset = parsedOffset
                lastEntryWasTimed = false
                lastTimedText = ""
                continue
            }

            let matches = timeTags(in: line)
            let text = displayText(from: line)

            if matches.isEmpty {
                // Metadata/section tags are not lyric references. Only check this
                // after ruling out time tags, otherwise a timed line whose text ends
                // in "]" could be mistaken for a tag.
                if isMetadataLine(trimmed) {
                    lastEntryWasTimed = false
                    lastTimedText = ""
                    continue
                }

                // Untimed line directly after a timed line: translation/transliteration.
                // A non-pair line consumes the adjacency, so a credit or section marker
                // cannot shift a later line into the translation slot.
                if lastEntryWasTimed, !text.isEmpty {
                    if isLikelyTranslationPair(lastTimedText, text) {
                        rawEntries.append(RawEntry(text: text, timestamps: [], isReference: true))
                    }
                    lastEntryWasTimed = false
                    lastTimedText = ""
                }
                continue
            }

            let timestamps = matches.map { timestamp(from: $0, in: line) + offset }
            rawEntries.append(RawEntry(text: text, timestamps: timestamps, isReference: false))
            lastEntryWasTimed = true
            lastTimedText = text
        }

        return group(rawEntries)
    }

    /// Parse the lyrics from the SRT files.
    static func parseSRT(from srtString: String) -> Lyrics {
        // Divide the content into blocks based on blank lines.
        let blocks = normalizingNewlines(srtString)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n\n")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

        var lyrics: Lyrics = []

        let timePattern = "^(\\d{2}):(\\d{2}):(\\d{2}),(\\d{3}) --> (\\d{2}):(\\d{2}):(\\d{2}),(\\d{3})$"
        guard let timeRegex = try? NSRegularExpression(pattern: timePattern, options: .anchorsMatchLines) else {
            return lyrics
        }

        for block in blocks {
            let lines = block.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }

            // Every block has at least 3 lines
            guard lines.count >= 3 else { continue }

            // The second line is the time
            let timeLine = lines[1]
            guard let match = timeRegex.firstMatch(in: timeLine, range: NSRange(timeLine.startIndex..., in: timeLine)) else {
                continue
            }

            let nsLine = timeLine as NSString
            // Start time
            let startH = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
            let startM = Double(nsLine.substring(with: match.range(at: 2))) ?? 0
            let startS = Double(nsLine.substring(with: match.range(at: 3))) ?? 0
            let startMs = Double(nsLine.substring(with: match.range(at: 4))) ?? 0
            let startTime = startH * 3600 + startM * 60 + startS + startMs / 1000.0

            // End time
            let endH = Double(nsLine.substring(with: match.range(at: 5))) ?? 0
            let endM = Double(nsLine.substring(with: match.range(at: 6))) ?? 0
            let endS = Double(nsLine.substring(with: match.range(at: 7))) ?? 0
            let endMs = Double(nsLine.substring(with: match.range(at: 8))) ?? 0
            let endTime = endH * 3600 + endM * 60 + endS + endMs / 1000.0

            // Remaining lines (third onward) are the subtitle text. A bilingual cue
            // usually puts the original first and the translation underneath.
            let textLines = Array(lines.dropFirst(2)).filter { !$0.isEmpty }
            var text = textLines.joined(separator: "\n")
            var translation: String?

            if textLines.count >= 2 {
                let first = textLines[0]
                let remainder = textLines.dropFirst().joined(separator: " ")
                if isLikelyTranslationPair(first, remainder) {
                    text = first
                    translation = remainder
                }
            }

            let lyric = LyricLine(
                text: text,
                translation: translation,
                startTime: startTime,
                endTime: endTime
            )
            lyrics.append(splittingInlineTranslation(in: lyric))
        }

        return lyrics.sorted { $0.startTime < $1.startTime }
    }

    /// Parse untimed plain-text lyrics, pairing alternating scripts when the file
    /// clearly follows an original/translation pattern. Pairing is intentionally
    /// conservative: a single accidental script change is left as separate lines.
    static func parsePlainText(from plainString: String) -> Lyrics {
        let lines = normalizingNewlines(plainString)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !isMetadataLine($0) }

        guard !lines.isEmpty else { return [] }

        // A line carrying its own thin-space translation is already a complete
        // original/translation pair; don't run the adjacent-line heuristic across it.
        let inlineLines = lines.map { splitInlineTranslation($0) }
        if inlineLines.contains(where: { $0.translation != nil }) {
            return inlineLines.map { line in
                LyricLine(text: line.text, translation: line.translation, startTime: 0)
            }
        }

        var paired: Lyrics = []
        var index = 0
        while index < lines.count {
            let current = lines[index]
            if index + 1 < lines.count, isLikelyTranslationPair(current, lines[index + 1]) {
                paired.append(LyricLine(text: current, translation: lines[index + 1], startTime: 0))
                index += 2
            } else {
                paired.append(LyricLine(text: current, startTime: 0))
                index += 1
            }
        }

        // Only trust the pairing when most adjacent lines change script. A clean
        // bilingual file alternates A/B/A/B, so nearly every adjacent pair differs;
        // a mixed-language original (a Chinese verse followed by an English chorus)
        // only changes script at the boundaries and must stay as plain lines.
        // One decorative line (e.g. "♪") must not throw away otherwise clear pairs.
        let pairCount = paired.reduce(into: 0) { count, line in
            if line.translation != nil { count += 1 }
        }
        var adjacentScriptChanges = 0
        var comparableAdjacentPairs = 0
        for index in 0..<(lines.count - 1) {
            let lhs = lines[index]
            let rhs = lines[index + 1]
            guard !isNonLyricMetadata(lhs),
                  !isNonLyricMetadata(rhs),
                  hasRecognizableScript(lhs),
                  hasRecognizableScript(rhs) else {
                continue
            }
            comparableAdjacentPairs += 1
            if isLikelyTranslationPair(lhs, rhs) {
                adjacentScriptChanges += 1
            }
        }
        let scriptChangeRatio = comparableAdjacentPairs > 0
            ? Double(adjacentScriptChanges) / Double(comparableAdjacentPairs)
            : 0
        if pairCount >= 2, scriptChangeRatio >= 0.7 {
            return paired
        }
        return lines.map { LyricLine(text: $0, startTime: 0) }
    }

    // MARK: - Grouping

    private static func group(_ entries: [RawEntry]) -> Lyrics {
        var grouped: Lyrics = []
        var lastTimedGroupIndices: [Int] = []

        for entry in entries {
            // Drop only delimited credits/sections outright. Prefix-only lines such
            // as "录音室里只剩我一个人" remain lyrics, but never become translations.
            if isHardMetadataLine(entry.text) {
                lastTimedGroupIndices = []
                continue
            }
            if isNonLyricMetadata(entry.text) {
                guard !entry.isReference, !entry.text.isEmpty, !entry.timestamps.isEmpty else { continue }
                for timestamp in entry.timestamps {
                    grouped.append(LyricLine(text: entry.text, startTime: timestamp))
                }
                lastTimedGroupIndices = []
                continue
            }

            if entry.isReference {
                guard !entry.text.isEmpty, !lastTimedGroupIndices.isEmpty else { continue }
                for index in lastTimedGroupIndices where grouped.indices.contains(index) {
                    appendTranslation(entry.text, to: &grouped[index])
                }
                continue
            }

            guard !entry.timestamps.isEmpty else { continue }

            // Same timestamp as the immediately preceding timed line and different
            // text: this is the conventional translation form (SPL / NetEase LRC).
            if let firstTimestamp = entry.timestamps.first,
               let previousIndex = lastTimedGroupIndices.first,
               grouped.indices.contains(previousIndex),
               abs(grouped[previousIndex].startTime - firstTimestamp) < 0.001,
               !entry.text.isEmpty {
                if grouped[previousIndex].text == entry.text {
                    // A duplicated timed line (same text, same time) adds no value.
                    continue
                }
                for index in lastTimedGroupIndices where grouped.indices.contains(index) {
                    appendTranslation(entry.text, to: &grouped[index])
                }
                continue
            }

            // A line can carry several timestamps to abbreviate a repeated line.
            // Every occurrence gets its own group so it can highlight independently.
            var newIndices: [Int] = []
            for timestamp in entry.timestamps {
                grouped.append(LyricLine(text: entry.text, startTime: timestamp))
                newIndices.append(grouped.count - 1)
            }
            lastTimedGroupIndices = newIndices
        }

        // Stable sort: break ties using the authored order.
        var indexed = grouped.enumerated().map { (offset: $0.offset, line: $0.element) }
        indexed.sort { lhs, rhs in
            if lhs.line.startTime != rhs.line.startTime {
                return lhs.line.startTime < rhs.line.startTime
            }
            return lhs.offset < rhs.offset
        }
        var sorted = indexed.map { $0.line }

        // Each line ends where the next distinct timestamp begins. Same-timestamp
        // groups inherit the following group's window instead of ending immediately.
        if sorted.count > 1 {
            sorted[sorted.count - 1].endTime = nil
            for index in stride(from: sorted.count - 2, through: 0, by: -1) {
                sorted[index].endTime = sorted[index].startTime == sorted[index + 1].startTime
                    ? sorted[index + 1].endTime
                    : sorted[index + 1].startTime
            }
        }

        return sorted.map { splittingInlineTranslation(in: $0) }
    }

    private static func appendTranslation(_ translation: String, to line: inout LyricLine) {
        let trimmed = translation.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed != line.text else { return }

        if let existing = line.translation, !existing.isEmpty {
            guard existing != trimmed else { return }
            line.translation = existing + "\n" + trimmed
        } else {
            line.translation = trimmed
        }
    }

    // MARK: - Line helpers

    private static func timeTags(in line: String) -> [NSTextCheckingResult] {
        guard let regex = timeTagRegex else { return [] }
        return regex.matches(in: line, range: NSRange(line.startIndex..., in: line))
    }

    private static func timestamp(from match: NSTextCheckingResult, in line: String) -> TimeInterval {
        let nsLine = line as NSString
        let minutes = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
        let seconds = Double(nsLine.substring(with: match.range(at: 2))) ?? 0
        var result = minutes * 60 + seconds

        let fractionRange = match.range(at: 3)
        if fractionRange.location != NSNotFound, fractionRange.length > 0 {
            let fractionText = nsLine.substring(with: fractionRange)
            let fractionValue = Double(fractionText) ?? 0
            let divisor = pow(10.0, Double(fractionText.count))
            result += fractionValue / divisor
        }
        return result
    }

    private static func displayText(from line: String) -> String {
        var text = line
        if let regex = timeTagRegex {
            text = regex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: ""
            )
        }
        if let regex = wordTagRegex {
            text = regex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: ""
            )
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func parseOffset(from line: String) -> TimeInterval? {
        guard let regex = offsetRegex else { return nil }
        guard let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else {
            return nil
        }
        let nsLine = line as NSString
        let milliseconds = Double(nsLine.substring(with: match.range(at: 1))) ?? 0
        return milliseconds / 1000
    }

    private static func isMetadataLine(_ line: String) -> Bool {
        if line.hasPrefix("//") { return true }
        // Time tags were already ruled out by the caller, so a line wrapped entirely
        // in brackets is metadata or a section marker (e.g. [Chorus], [Verse 1]).
        return line.hasPrefix("[") && line.hasSuffix("]")
    }
}
