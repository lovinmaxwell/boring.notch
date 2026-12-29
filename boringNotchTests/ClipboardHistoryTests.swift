//
//  ClipboardHistoryTests.swift
//  boringNotchTests
//

import AppKit
import Defaults
import XCTest

@testable import boringNotch

final class ClipboardColorTests: XCTestCase {
    private func assertColor(_ string: String, _ r: Double, _ g: Double, _ b: Double, _ a: Double = 1,
                             file: StaticString = #filePath, line: UInt = #line) {
        guard let color = ClipboardColor.parse(string) else {
            return XCTFail("\(string) did not parse", file: file, line: line)
        }
        XCTAssertEqual(color.red, r, accuracy: 0.002, string, file: file, line: line)
        XCTAssertEqual(color.green, g, accuracy: 0.002, string, file: file, line: line)
        XCTAssertEqual(color.blue, b, accuracy: 0.002, string, file: file, line: line)
        XCTAssertEqual(color.alpha, a, accuracy: 0.002, string, file: file, line: line)
    }

    func testHexForms() {
        assertColor("#ff8800", 1, 136.0 / 255, 0)
        assertColor("  #FF8800\n", 1, 136.0 / 255, 0)
        assertColor("#f80", 1, 136.0 / 255, 0)
        assertColor("#f808", 1, 136.0 / 255, 0, 136.0 / 255)
        assertColor("#ff880080", 1, 136.0 / 255, 0, 128.0 / 255)
    }

    func testFunctionalForms() {
        assertColor("rgb(255, 0, 0)", 1, 0, 0)
        assertColor("rgba(0,255,0,0.5)", 0, 1, 0, 0.5)
        assertColor("rgb(0 0 255 / 50%)", 0, 0, 1, 0.5)
        assertColor("rgb(100%, 50%, 0%)", 1, 0.5, 0)
        assertColor("hsl(0, 100%, 50%)", 1, 0, 0)
        assertColor("hsl(120deg 100% 50%)", 0, 1, 0)
        assertColor("hsla(240, 100%, 50%, 0.25)", 0, 0, 1, 0.25)
        assertColor("hsl(-120, 100%, 50%)", 0, 0, 1)
    }

    func testRejectsNonColours() {
        for string in [
            "", "#", "#12345", "#ggg", "ff8800", "#ff8800 is orange", "red",
            "rgb(256, 0, 0)", "rgb(1, 2)", "rgba(1, 2, 3, 2)", "rgb(1, 2, 3) x",
            "hsl(0, 120%, 50%)", "rgb(a, b, c)", "rgb(1, 2, 3 / 0.5)",
        ] {
            XCTAssertNil(ClipboardColor.parse(string), string)
        }
    }

    func testHexString() {
        XCTAssertEqual(ClipboardColor.parse("#f80")?.hexString, "#FF8800")
        XCTAssertEqual(ClipboardColor.parse("rgba(255, 0, 0, 0.5)")?.hexString, "#FF000080")
    }

    func testColourTextIsItsOwnType() {
        XCTAssertEqual(clipboardTestItem(.text("#00ff00")).contentType, .color)
        XCTAssertEqual(clipboardTestItem(.text("not #00ff00")).contentType, .text)
        XCTAssertEqual(clipboardTestItem(.link(URL(string: "https://example.com")!)).contentType, .link)
    }
}

final class ClipboardFilterTests: XCTestCase {
    private let work = ClipboardCategory(name: "Work")
    private let home = ClipboardCategory(name: "Home")

    private var items: [ClipboardItem] {
        [
            clipboardTestItem(.text("Quarterly report draft"), categories: [work.id]),
            clipboardTestItem(.link(URL(string: "https://example.com/menu")!)),
            clipboardTestItem(.text("Café opening hours")),
            clipboardTestItem(.text("#336699")),
            clipboardTestItem(.files([ClipboardFileRef(bookmark: nil, path: "/Users/me/Documents/budget.numbers", name: "budget.numbers")]),
                     categories: [home.id]),
            clipboardTestItem(.text("Pinned snippet"), pinned: true),
            clipboardTestItem(.text(String(repeating: "x", count: 600) + " needle at the end")),
        ]
    }

    private func names(_ filter: ClipboardFilter) -> [String] {
        filter.apply(to: items, categories: [work, home]).map(\.previewText)
    }

    func testEmptyFilterListsPinnedFirstThenHistoryOrder() {
        let result = ClipboardFilter().apply(to: items, categories: [work, home])
        XCTAssertEqual(result.count, items.count)
        XCTAssertEqual(result.first?.previewText, "Pinned snippet")
        XCTAssertEqual(result.dropFirst().first?.previewText, "Quarterly report draft")
        XCTAssertFalse(ClipboardFilter().isActive)
    }

    func testSearchIsCaseAndDiacriticInsensitiveAndNeedsEveryTerm() {
        XCTAssertEqual(names(ClipboardFilter(query: "QUARTERLY draft")), ["Quarterly report draft"])
        XCTAssertEqual(names(ClipboardFilter(query: "quarterly nope")), [])
        XCTAssertEqual(names(ClipboardFilter(query: "CAFE hours")), ["Café opening hours"])
        XCTAssertTrue(ClipboardFilter(query: "a").isActive)
        XCTAssertFalse(ClipboardFilter(query: "   ").isActive)
    }

    func testSearchReadsFullTextPathsCategoriesAndHex() {
        XCTAssertEqual(names(ClipboardFilter(query: "needle")).count, 1, "beyond the truncated preview")
        XCTAssertEqual(names(ClipboardFilter(query: "Documents")), ["budget.numbers"])
        XCTAssertEqual(names(ClipboardFilter(query: "work")), ["Quarterly report draft"])
        XCTAssertEqual(names(ClipboardFilter(query: "#336699")), ["#336699"])
    }

    func testTypeFilter() {
        XCTAssertEqual(names(ClipboardFilter(type: .color)), ["#336699"])
        XCTAssertEqual(names(ClipboardFilter(type: .file)), ["budget.numbers"])
        XCTAssertEqual(names(ClipboardFilter(type: .link)), ["example.com/menu"])
        XCTAssertEqual(names(ClipboardFilter(type: .image)), [])
        XCTAssertFalse(names(ClipboardFilter(type: .text)).contains("#336699"))
    }

    func testScopes() {
        XCTAssertEqual(names(ClipboardFilter(scope: .pinned)), ["Pinned snippet"])
        XCTAssertEqual(names(ClipboardFilter(scope: .category(home.id))), ["budget.numbers"])
        XCTAssertEqual(names(ClipboardFilter(scope: .category(UUID()))), [])
        XCTAssertEqual(names(ClipboardFilter(query: "draft", type: .text, scope: .category(work.id))),
                       ["Quarterly report draft"])
        XCTAssertEqual(names(ClipboardFilter(type: .link, scope: .category(work.id))), [])
    }

    func testCategoryNamesAreCleaned() {
        XCTAssertEqual(ClipboardCategory.cleanedName("  Work\nstuff  "), "Work stuff")
        XCTAssertNil(ClipboardCategory.cleanedName(" \n "))
        XCTAssertEqual(ClipboardCategory.cleanedName(String(repeating: "a", count: 100))?.count, 40)
    }
}

final class ClipboardPersistenceTests: XCTestCase {
    /// `history.json` as written before pins and categories existed.
    private let legacyHistory = """
    [
      {"id":"11111111-1111-1111-1111-111111111111","kind":{"type":"text","value":"hello"},
       "createdAt":"2026-01-02T03:04:05Z","contentHash":"abc","sourceBundleID":"com.apple.TextEdit"},
      {"id":"22222222-2222-2222-2222-222222222222","kind":{"type":"link","value":"https://example.com"},
       "createdAt":"2026-01-02T03:04:06Z","contentHash":"def"},
      {"id":"33333333-3333-3333-3333-333333333333","kind":{"type":"files","value":[{"path":"/tmp/a.txt","name":"a.txt"}]},
       "createdAt":"2026-01-02T03:04:07Z","contentHash":"ghi"}
    ]
    """

    func testLegacyHistoryLoadsUnpinnedAndUncategorised() {
        let items = ClipboardPersistenceService.decodeHistory(Data(legacyHistory.utf8))
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].kind, .text("hello"))
        XCTAssertEqual(items[0].sourceBundleID, "com.apple.TextEdit")
        XCTAssertEqual(items[1].kind, .link(URL(string: "https://example.com")!))
        XCTAssertEqual(items[2].contentType, .file)
        XCTAssertTrue(items.allSatisfy { !$0.isPinned && $0.categoryIDs.isEmpty })
    }

    func testCorruptEntryIsSkippedNotTheWholeFile() {
        let json = """
        [{"id":"11111111-1111-1111-1111-111111111111","kind":{"type":"text","value":"kept"},
          "createdAt":"2026-01-02T03:04:05Z","contentHash":"abc","isPinned":true},
         {"id":"not a uuid","kind":{"type":"text","value":"lost"},"createdAt":"2026-01-02T03:04:05Z","contentHash":"x"}]
        """
        let items = ClipboardPersistenceService.decodeHistory(Data(json.utf8))
        XCTAssertEqual(items.map(\.kind), [.text("kept")])
        XCTAssertTrue(items[0].isPinned)
    }

    func testPinsAndCategoriesRoundTrip() throws {
        let category = UUID()
        let item = clipboardTestItem(.text("x"), pinned: true, categories: [category])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoded = ClipboardPersistenceService.decodeHistory(try encoder.encode([item]))
        XCTAssertEqual(decoded.first?.isPinned, true)
        XCTAssertEqual(decoded.first?.categoryIDs, [category])
    }

    func testGarbageLoadsEmpty() {
        XCTAssertEqual(ClipboardPersistenceService.decodeHistory(Data("{}".utf8)).count, 0)
        XCTAssertEqual(ClipboardPersistenceService.decodeHistory(Data("nope".utf8)).count, 0)
    }
}

@MainActor
final class ClipboardStoreTests: XCTestCase {
    private var savedLimit = 50

    override func setUp() async throws {
        savedLimit = Defaults[.clipboardHistoryLimit]
    }

    override func tearDown() async throws {
        Defaults[.clipboardHistoryLimit] = savedLimit
    }

    func testLimitSkipsPinnedItems() {
        Defaults[.clipboardHistoryLimit] = 2
        let pinned = clipboardTestItem(.text("old pinned"), pinned: true)
        let store = ClipboardStore(items: [pinned])
        for text in ["a", "b", "c"] { store.insert(clipboardTestItem(.text(text))) }
        XCTAssertEqual(store.items.map(\.previewText), ["c", "b", "old pinned"])

        // Unpinning puts it under the limit like any other item.
        store.setPinned(false, for: store.items[2])
        XCTAssertEqual(store.items.map(\.previewText), ["c", "b"])
    }

    func testRecopyKeepsPinAndCategories() {
        let category = ClipboardCategory(name: "Work")
        let original = clipboardTestItem(.text("same"), pinned: true, categories: [category.id])
        let store = ClipboardStore(items: [original, clipboardTestItem(.text("other"))], categories: [category])
        store.insert(clipboardTestItem(.text("same")))
        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.items[0].id, original.id)
        XCTAssertTrue(store.items[0].isPinned)
        XCTAssertEqual(store.items[0].categoryIDs, [category.id])
    }

    func testClearKeepingPinned() {
        let store = ClipboardStore(items: [clipboardTestItem(.text("a")), clipboardTestItem(.text("p"), pinned: true)])
        store.clearAll(keepingPinned: true)
        XCTAssertEqual(store.items.map(\.previewText), ["p"])
        store.clearAll()
        XCTAssertTrue(store.isEmpty)
    }

    func testCategoryLifecycle() throws {
        let item = clipboardTestItem(.text("a"))
        let store = ClipboardStore(items: [item])

        XCTAssertNil(store.createCategory(named: "   "))
        let work = try XCTUnwrap(store.createCategory(named: " Work "))
        XCTAssertEqual(work.name, "Work")
        XCTAssertEqual(store.createCategory(named: "work")?.id, work.id, "no duplicate names")
        XCTAssertEqual(store.categories.count, 1)

        store.setCategory(work.id, assigned: true, for: item)
        store.setCategory(work.id, assigned: true, for: item)
        XCTAssertEqual(store.items[0].categoryIDs, [work.id])
        store.setCategory(UUID(), assigned: true, for: item)
        XCTAssertEqual(store.items[0].categoryIDs, [work.id], "unknown categories are refused")

        store.renameCategory(work.id, to: "Office")
        XCTAssertEqual(store.category(withID: work.id)?.name, "Office")
        store.renameCategory(work.id, to: "  ")
        XCTAssertEqual(store.category(withID: work.id)?.name, "Office")

        store.deleteCategory(work.id)
        XCTAssertTrue(store.categories.isEmpty)
        XCTAssertEqual(store.items.count, 1, "items outlive their category")
        XCTAssertTrue(store.items[0].categoryIDs.isEmpty)
    }

    func testBrowserCategoryEditor() throws {
        let item = clipboardTestItem(.text("a"))
        let store = ClipboardStore(items: [item])
        let model = ClipboardBrowserModel(store: store)

        model.beginNewCategory(assigningTo: item)
        model.editor?.name = "Snippets"
        model.commitEditor()
        let snippets = try XCTUnwrap(store.categories.first)
        XCTAssertEqual(store.items[0].categoryIDs, [snippets.id])
        XCTAssertEqual(model.filter.scope, .all, "naming for an item does not change the filter")

        model.beginNewCategory()
        model.editor?.name = "Links"
        model.commitEditor()
        let links = try XCTUnwrap(store.categories.last)
        XCTAssertEqual(model.filter.scope, .category(links.id))

        model.beginRename(links)
        model.editor?.name = "Web"
        model.commitEditor()
        XCTAssertEqual(store.category(withID: links.id)?.name, "Web")
        XCTAssertNil(model.editor)

        model.deleteCategory(links.id)
        XCTAssertEqual(model.filter.scope, .all)
    }

    func testBrowserSelection() {
        let items = ["a", "b", "c"].map { clipboardTestItem(.text($0)) }
        let store = ClipboardStore(items: items)
        let model = ClipboardBrowserModel(store: store)
        model.reset()
        XCTAssertEqual(model.selectedItem?.previewText, "a")
        model.moveSelection(by: -1)
        XCTAssertEqual(model.selectedItem?.previewText, "a", "stops at the start")
        model.moveSelection(by: 1)
        model.moveSelection(by: 1)
        model.moveSelection(by: 1)
        XCTAssertEqual(model.selectedItem?.previewText, "c", "stops at the end")
        model.selectEdge(last: false)
        XCTAssertEqual(model.selectedItem?.previewText, "a")
        XCTAssertEqual(model.item(atNumber: 2)?.previewText, "b")
        XCTAssertNil(model.item(atNumber: 4))
        XCTAssertNil(model.item(atNumber: 0))

        // A filter that hides the selection falls back to the first visible item.
        model.selectEdge(last: true)
        model.filter.query = "b"
        XCTAssertEqual(model.selectedItem?.previewText, "b")
    }
}

final class ClipboardShelfKeyTests: XCTestCase {
    private func action(_ keyCode: UInt16, _ modifiers: NSEvent.ModifierFlags = [], _ chars: String? = nil) -> ClipboardShelfKey? {
        ClipboardShelfKey.action(keyCode: keyCode, modifiers: modifiers, charactersIgnoringModifiers: chars)
    }

    func testKeys() {
        XCTAssertEqual(action(53), .close)
        XCTAssertEqual(action(36), .activateSelection)
        XCTAssertEqual(action(76), .activateSelection)
        XCTAssertNil(action(36, .shift))
        XCTAssertEqual(action(123), .moveLeft)
        XCTAssertEqual(action(124), .moveRight)
        XCTAssertEqual(action(123, .command), .first)
        XCTAssertEqual(action(124, .command), .last)
        XCTAssertNil(action(124, .option), "⌥→ stays with the search field")
        XCTAssertEqual(action(115), .first)
        XCTAssertEqual(action(119), .last)
        // Arrow keys carry .numericPad and .function; those are not modifiers.
        XCTAssertEqual(action(123, [.numericPad, .function]), .moveLeft)
    }

    func testCommandNumbers() {
        XCTAssertEqual(action(18, .command, "1"), .activateNumber(1))
        XCTAssertEqual(action(25, .command, "9"), .activateNumber(9))
        XCTAssertNil(action(29, .command, "0"))
        XCTAssertNil(action(18, [], "1"), "plain digits type into search")
        XCTAssertNil(action(18, [.command, .shift], "1"))
        XCTAssertNil(action(0, .command, "a"), "⌘A selects the search text")
    }

    func testIndexMovement() {
        XCTAssertNil(ClipboardShelfKey.index(from: nil, movedBy: 1, count: 0))
        XCTAssertEqual(ClipboardShelfKey.index(from: nil, movedBy: 1, count: 3), 0)
        XCTAssertEqual(ClipboardShelfKey.index(from: 0, movedBy: -1, count: 3), 0)
        XCTAssertEqual(ClipboardShelfKey.index(from: 1, movedBy: 1, count: 3), 2)
        XCTAssertEqual(ClipboardShelfKey.index(from: 2, movedBy: 1, count: 3), 2)
    }

    func testPlacementSitsAlongTheBottomOfTheVisibleFrame() {
        let visible = CGRect(x: 0, y: 80, width: 1512, height: 870)
        let frame = ClipboardShelfPlacement.frame(in: visible)
        XCTAssertEqual(frame.minY, 92)
        XCTAssertEqual(frame.width, 1488)
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
        let wide = ClipboardShelfPlacement.frame(in: CGRect(x: 1512, y: 0, width: 3000, height: 1600))
        XCTAssertEqual(wide.width, ClipboardShelfPlacement.maxWidth)
        XCTAssertEqual(wide.midX, 1512 + 1500, accuracy: 0.5)
    }
}

func clipboardTestItem(_ kind: ClipboardItemKind, pinned: Bool = false, categories: [UUID] = []) -> ClipboardItem {
    ClipboardItem(kind: kind, contentHash: UUID().uuidString, isPinned: pinned, categoryIDs: categories)
}
