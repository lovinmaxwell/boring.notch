//
//  SpeechFollower.swift
//  Notchyard
//
//  Matches what the speech recognizer heard against the script to find where the reader is.
//  Pure functions; the reading session feeds them the last few recognized words.
//

import Foundation

/// A word of the script with where it sits (for highlighting and scrolling).
struct ScriptWord: Equatable {
    /// Lowercased, accents and punctuation removed; what matching compares.
    let normalized: String
    /// Index of the paragraph the word is in.
    let paragraph: Int
    /// Range of the word in its paragraph's text.
    let range: Range<String.Index>
}

enum SpeechFollower {
    /// Words a few positions behind the current one that can still match (the reader repeats).
    static let lookBehind = 4
    /// How far ahead a match may jump (the reader skips a sentence).
    static let lookAhead = 30
    /// Recognized words compared at the end of the transcript.
    static let tailLength = 4

    static func normalize(_ word: some StringProtocol) -> String {
        String(word)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// The script's words, normalized, skipping tokens that are only punctuation.
    static func words(in text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(normalize).filter { !$0.isEmpty }
    }

    /// Paragraphs (split on blank or single line breaks) and their words with positions.
    static func layout(of text: String) -> (paragraphs: [String], words: [ScriptWord]) {
        let paragraphs = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var words: [ScriptWord] = []
        for (index, paragraph) in paragraphs.enumerated() {
            var start: String.Index?
            var cursor = paragraph.startIndex
            func close(at end: String.Index) {
                guard let begin = start else { return }
                let normalized = normalize(paragraph[begin..<end])
                if !normalized.isEmpty {
                    words.append(ScriptWord(normalized: normalized, paragraph: index, range: begin..<end))
                }
                start = nil
            }
            while cursor < paragraph.endIndex {
                if paragraph[cursor].isWhitespace {
                    close(at: cursor)
                } else if start == nil {
                    start = cursor
                }
                cursor = paragraph.index(after: cursor)
            }
            close(at: paragraph.endIndex)
        }
        return (paragraphs, words)
    }

    /// Two words match when equal, when one is a long prefix of the other ("read"/"reading"
    /// does not count, "recognition"/"recognitions" does), or when long words differ by one letter.
    static func wordsMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let shorter = min(a.count, b.count)
        guard shorter >= 5 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return abs(a.count - b.count) <= 2 }
        return abs(a.count - b.count) <= 1 && editDistanceIsAtMostOne(a, b)
    }

    private static func editDistanceIsAtMostOne(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        var i = 0, j = 0, edits = 0
        while i < x.count && j < y.count {
            if x[i] == y[j] {
                i += 1; j += 1
                continue
            }
            edits += 1
            if edits > 1 { return false }
            if x.count > y.count { i += 1 } else if y.count > x.count { j += 1 } else { i += 1; j += 1 }
        }
        return edits + (x.count - i) + (y.count - j) <= 1
    }

    /// The index of the next word to read, given the words heard last, or nil when the
    /// heard words do not place the reader anywhere near `position`.
    static func advance(script: [String], position: Int, heard: [String]) -> Int? {
        let tail = Array(heard.map(normalize).filter { !$0.isEmpty }.suffix(tailLength))
        guard !tail.isEmpty, !script.isEmpty else { return nil }
        let lower = max(0, position - lookBehind)
        let upper = min(script.count - 1, position + lookAhead)
        guard lower <= upper else { return nil }

        var best: (end: Int, score: Int, distance: Int)?
        for end in lower...upper {
            var score = 0
            for offset in 0..<tail.count {
                let scriptIndex = end - offset
                guard scriptIndex >= 0 else { break }
                if wordsMatch(script[scriptIndex], tail[tail.count - 1 - offset]) { score += 1 }
            }
            // The last heard word has to be the word at `end`, or the alignment is off by one.
            guard wordsMatch(script[end], tail[tail.count - 1]) else { continue }
            let distance = abs(end + 1 - position)
            if best == nil || score > best!.score || (score == best!.score && distance < best!.distance) {
                best = (end, score, distance)
            }
        }
        guard let best else { return nil }

        if tail.count >= 2 {
            return best.score >= 2 ? best.end + 1 : nil
        }
        // A single heard word only nudges the reader along when it is distinctive and close.
        if tail[0].count >= 4, best.end >= position, best.end <= position + 3 {
            return best.end + 1
        }
        return nil
    }
}
