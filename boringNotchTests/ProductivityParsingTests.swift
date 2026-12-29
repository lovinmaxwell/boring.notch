//
//  ProductivityParsingTests.swift
//  boringNotchTests
//
//  Script listing, quick-note text helpers and the weather city search parser.
//

import AppKit
import XCTest
@testable import boringNotch

final class ScriptListingTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/Users/test/Library/Application Scripts/dev.example")

    func testClassifiesRunnableScriptsAndSkipsTheRest() {
        XCTAssertEqual(ScriptKind.classify(fileName: "Backup.scpt", isDirectory: false, isExecutable: false), .appleScript)
        XCTAssertEqual(ScriptKind.classify(fileName: "Bundle.scptd", isDirectory: true, isExecutable: false), .appleScript)
        XCTAssertEqual(ScriptKind.classify(fileName: "Resize.workflow", isDirectory: true, isExecutable: false), .automator)
        XCTAssertEqual(ScriptKind.classify(fileName: "deploy.sh", isDirectory: false, isExecutable: true), .shell)
        XCTAssertEqual(ScriptKind.classify(fileName: "tool", isDirectory: false, isExecutable: true), .shell)
        XCTAssertNil(ScriptKind.classify(fileName: "notes.txt", isDirectory: false, isExecutable: false))
        XCTAssertNil(ScriptKind.classify(fileName: "deploy.sh", isDirectory: false, isExecutable: false))
        XCTAssertNil(ScriptKind.classify(fileName: "folder", isDirectory: true, isExecutable: true))
    }

    func testEntriesAreSortedNaturallyAndHiddenFilesSkipped() {
        let files = [
            ScriptFileInfo(name: "script10.sh", isDirectory: false, isExecutable: true),
            ScriptFileInfo(name: ".hidden.sh", isDirectory: false, isExecutable: true),
            ScriptFileInfo(name: "script2.sh", isDirectory: false, isExecutable: true),
            ScriptFileInfo(name: "README.md", isDirectory: false, isExecutable: false),
            ScriptFileInfo(name: "Archive.applescript", isDirectory: false, isExecutable: false),
        ]
        let entries = ScriptListing.entries(from: files, in: folder)
        XCTAssertEqual(entries.map(\.fileName), ["Archive.applescript", "script2.sh", "script10.sh"])
        XCTAssertEqual(entries[1].name, "script2")
        XCTAssertEqual(entries[1].url, folder.appendingPathComponent("script2.sh"))
    }

    func testFavouritesKeepTheirOrderAndDropMissingScripts() {
        let entries = ScriptListing.entries(from: [
            ScriptFileInfo(name: "a.sh", isDirectory: false, isExecutable: true),
            ScriptFileInfo(name: "b.sh", isDirectory: false, isExecutable: true),
        ], in: folder)
        XCTAssertEqual(ScriptListing.favorites(["b.sh", "gone.sh", "a.sh"], in: entries).map(\.fileName), ["b.sh", "a.sh"])
    }

    func testOutputBufferStopsAtItsLimit() {
        var buffer = ScriptOutputBuffer()
        buffer.append(Data(repeating: 65, count: ScriptOutputBuffer.limit - 2))
        buffer.append(Data("BCDE".utf8))
        XCTAssertEqual(buffer.data.count, ScriptOutputBuffer.limit)
        XCTAssertTrue(buffer.truncated)
        XCTAssertTrue(buffer.text.hasSuffix("BC\n…"))
    }
}

final class QuickNoteTextTests: XCTestCase {
    func testTitleSkipsBlankLinesAndMarkers() {
        XCTAssertEqual(QuickNoteText.title(of: "\n\n\t•\tBuy milk\nmore"), "Buy milk")
        XCTAssertEqual(QuickNoteText.title(of: "☐ Call mum\n☑ done"), "Call mum")
        XCTAssertNil(QuickNoteText.title(of: "  \n"))
        XCTAssertEqual(QuickNoteText.snippet(of: "Title\nline one\n\nline two"), "line one line two")
    }

    func testClickingACheckboxTicksAndUnticksIt() {
        let text = NSMutableAttributedString(string: "☐ milk")
        XCTAssertTrue(QuickNoteText.toggleCheckbox(at: 0, in: text))
        XCTAssertEqual(text.string, "☑ milk")
        XCTAssertTrue(QuickNoteText.toggleCheckbox(at: 0, in: text))
        XCTAssertEqual(text.string, "☐ milk")
        XCTAssertFalse(QuickNoteText.toggleCheckbox(at: 2, in: text))
    }

    func testChecklistToggleAddsToEveryParagraphThenRemoves() {
        let text = NSMutableAttributedString(string: "eggs\nbread\nbutter")
        let selection = QuickNoteText.toggleChecklist(in: text, range: NSRange(location: 0, length: text.length))
        XCTAssertEqual(text.string, "☐ eggs\n☐ bread\n☐ butter")
        XCTAssertEqual(selection, NSRange(location: 2, length: 21))
        _ = QuickNoteText.toggleChecklist(in: text, range: NSRange(location: 0, length: text.length))
        XCTAssertEqual(text.string, "eggs\nbread\nbutter")
    }

    func testListToggleAddsMarkersAndListStyleThenRemovesThem() {
        let text = NSMutableAttributedString(string: "one\ntwo", attributes: [.font: QuickNoteText.bodyFont])
        _ = QuickNoteText.toggleList(.numbered, in: text, range: NSRange(location: 0, length: text.length))
        XCTAssertEqual(text.string, "\t1.\tone\n\t2.\ttwo")
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(style?.textLists.first?.markerFormat, QuickNoteText.ListStyle.numbered.markerFormat)
        _ = QuickNoteText.toggleList(.numbered, in: text, range: NSRange(location: 0, length: text.length))
        XCTAssertEqual(text.string, "one\ntwo")
    }

    func testBoldToggleAppliesToTheWholeSelection() {
        let text = NSMutableAttributedString(string: "plain bold", attributes: [.font: QuickNoteText.bodyFont])
        let range = NSRange(location: 0, length: text.length)
        QuickNoteText.toggleTrait(.boldFontMask, in: text, range: range)
        let bold = text.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: bold!).contains(.boldFontMask))
        QuickNoteText.toggleTrait(.boldFontMask, in: text, range: range)
        let plain = text.attribute(.font, at: 3, effectiveRange: nil) as? NSFont
        XCTAssertFalse(NSFontManager.shared.traits(of: plain!).contains(.boldFontMask))
    }

    func testRTFRoundTripKeepsTextAndBold() {
        let text = NSMutableAttributedString(string: "Hello", attributes: [.font: NSFont.boldSystemFont(ofSize: 14), .foregroundColor: NSColor.white])
        let restored = QuickNoteText.attributed(fromRTF: QuickNoteText.rtfData(from: text))
        XCTAssertEqual(restored.string, "Hello")
        let font = restored.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertTrue(NSFontManager.shared.traits(of: font!).contains(.boldFontMask))
        XCTAssertNil(restored.attribute(.foregroundColor, at: 0, effectiveRange: nil))
    }

    func testPreviewLinesFindCheckboxOffsets() {
        let lines = QuickNoteText.previewLines(of: "Shopping\n☐ milk\n\t•\t☑ eggs\n")
        XCTAssertEqual(lines.count, 3)
        XCTAssertNil(lines[0].isChecked)
        XCTAssertEqual(lines[1].isChecked, false)
        XCTAssertEqual(lines[1].checkboxOffset, 9)
        XCTAssertEqual(lines[1].text, "milk")
        XCTAssertEqual(lines[2].marker, "•")
        XCTAssertEqual(lines[2].isChecked, true)
        XCTAssertEqual(lines[2].checkboxOffset, 19)
    }

    @MainActor
    func testStoreSavesAndReloadsNotesFromItsFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("quick-notes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = QuickNoteStore(fileURL: url)
        let note = store.create(text: "☐ first")
        store.toggleCheckbox(note.id, at: 0)
        store.saveNow()
        let reloaded = QuickNoteStore(fileURL: url)
        XCTAssertEqual(reloaded.notes.first?.plainText, "☑ first")
        XCTAssertEqual(reloaded.search("FIRST").count, 1)
        XCTAssertTrue(reloaded.search("nothing").isEmpty)
    }
}

final class WeatherCitySearchTests: XCTestCase {
    func testParsesGeocodingResults() throws {
        let json = """
        {"results":[{"id":2950159,"name":"Berlin","latitude":52.52437,"longitude":13.41053,"country":"Germany","admin1":"Land Berlin","timezone":"Europe/Berlin"},
        {"id":1,"name":"Berlin","latitude":44.46867,"longitude":-71.18508,"country":"United States","admin1":"New Hampshire","timezone":"America/New_York"}]}
        """
        let places = try OpenMeteoGeocoding.places(from: Data(json.utf8))
        XCTAssertEqual(places.count, 2)
        XCTAssertEqual(places[0].displayName, "Berlin, Land Berlin, Germany")
        XCTAssertEqual(places[1].timeZoneIdentifier, "America/New_York")
        XCTAssertEqual(places[1].latitude, 44.46867, accuracy: 0.00001)
    }

    func testNoResultsAndShortQueries() throws {
        XCTAssertTrue(try OpenMeteoGeocoding.places(from: Data(#"{"generationtime_ms":0.5}"#.utf8)).isEmpty)
        XCTAssertNil(OpenMeteoGeocoding.searchURL(for: " a ", language: "en"))
        let url = OpenMeteoGeocoding.searchURL(for: "São Paulo", language: "pt")
        XCTAssertEqual(url?.host, "geocoding-api.open-meteo.com")
        XCTAssertTrue(url?.query?.contains("language=pt") == true)
    }
}
