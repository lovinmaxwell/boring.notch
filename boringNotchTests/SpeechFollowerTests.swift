//
//  SpeechFollowerTests.swift
//  boringNotchTests
//

import XCTest
@testable import boringNotch

final class SpeechFollowerTests: XCTestCase {
    private let script = SpeechFollower.words(in: """
    Good morning, everyone. Today we're looking at the quarterly results.
    Revenue grew by twelve percent, and the new product line is ahead of plan.
    Let's start with the numbers for Europe.
    """)

    func testNormalizationIgnoresCasePunctuationAndAccents() {
        XCTAssertEqual(SpeechFollower.normalize("Café,"), "cafe")
        XCTAssertEqual(SpeechFollower.normalize("we're"), "were")
        XCTAssertEqual(SpeechFollower.words(in: "Hello — world!"), ["hello", "world"])
    }

    func testReadingInOrderAdvancesToTheNextWord() {
        // "good morning everyone" → next word is "today" (index 3).
        XCTAssertEqual(SpeechFollower.advance(script: script, position: 0, heard: ["good", "morning", "everyone"]), 3)
        XCTAssertEqual(SpeechFollower.advance(script: script, position: 3, heard: ["Today", "we're", "looking"]), 6)
    }

    func testSkippingAheadJumpsToTheMatchedPhrase() {
        let revenue = script.firstIndex(of: "revenue")!
        let next = SpeechFollower.advance(script: script, position: 4, heard: ["revenue", "grew", "by"])
        XCTAssertEqual(next, revenue + 3)
    }

    func testUnrelatedSpeechDoesNotMoveTheReader() {
        XCTAssertNil(SpeechFollower.advance(script: script, position: 5, heard: ["pizza", "tonight", "maybe"]))
        XCTAssertNil(SpeechFollower.advance(script: script, position: 5, heard: []))
    }

    func testFarAwayMatchesAreIgnored() {
        let words = (0..<50).map { "filler\($0)" } + ["numbers", "for", "europe"]
        XCTAssertNil(SpeechFollower.advance(script: words, position: 0, heard: ["numbers", "for", "europe"]))
        XCTAssertEqual(SpeechFollower.advance(script: words, position: 45, heard: ["numbers", "for", "europe"]), 53)
    }

    func testRepeatedWordsPickTheClosestPlace() {
        let words = SpeechFollower.words(in: "the cat sat on the mat and the cat ran")
        // At position 7 (the second "the"), "the cat" should match the second occurrence (indices 7–8).
        XCTAssertEqual(SpeechFollower.advance(script: words, position: 7, heard: ["the", "cat"]), 9)
    }

    func testASingleDistinctiveWordNudgesOnlyWhenClose() {
        XCTAssertEqual(SpeechFollower.advance(script: script, position: 3, heard: ["today"]), 4)
        XCTAssertNil(SpeechFollower.advance(script: script, position: 3, heard: ["revenue"]))
        XCTAssertNil(SpeechFollower.advance(script: script, position: 3, heard: ["we"]))
    }

    func testSmallRecognitionErrorsStillMatchLongWords() {
        XCTAssertTrue(SpeechFollower.wordsMatch("quarterly", "quarterley"))
        XCTAssertTrue(SpeechFollower.wordsMatch("results", "result"))
        XCTAssertFalse(SpeechFollower.wordsMatch("plan", "plant"))
        let results = script.firstIndex(of: "results")!
        XCTAssertEqual(SpeechFollower.advance(script: script, position: results - 2, heard: ["the", "quarterley", "result"]), results + 1)
    }

    func testLayoutKeepsParagraphsAndWordRanges() {
        let text = "First line here.\n\nSecond, line."
        let layout = SpeechFollower.layout(of: text)
        XCTAssertEqual(layout.paragraphs, ["First line here.", "Second, line."])
        XCTAssertEqual(layout.words.map(\.normalized), ["first", "line", "here", "second", "line"])
        XCTAssertEqual(layout.words[3].paragraph, 1)
        XCTAssertEqual(String(layout.paragraphs[1][layout.words[3].range]), "Second,")
        let starts = CueReaderLayout.paragraphStarts(words: layout.words, paragraphCount: 2)
        XCTAssertEqual(starts, [0, 3])
        let frames: [Int: CGRect] = [0: CGRect(x: 0, y: 0, width: 100, height: 30), 1: CGRect(x: 0, y: 40, width: 100, height: 20)]
        XCTAssertEqual(CueReaderLayout.offset(for: 1.5, starts: starts, wordCount: 5, frames: frames), 15, accuracy: 0.001)
        XCTAssertEqual(CueReaderLayout.offset(for: 4, starts: starts, wordCount: 5, frames: frames), 50, accuracy: 0.001)
    }

    func testPanelSitsCentredUnderTheNotch() {
        let frame = CueReaderPlacement.frame(panel: CGSize(width: 400, height: 150), screen: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 38)
        XCTAssertEqual(frame, CGRect(x: 556, y: 790, width: 400, height: 150))
    }
}
