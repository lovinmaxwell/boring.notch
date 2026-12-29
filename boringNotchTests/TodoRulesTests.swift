//
//  TodoRulesTests.swift
//  boringNotchTests
//

import Foundation
import XCTest
@testable import boringNotch

@MainActor
final class TodoRulesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    func test_completedItemArchivesOnlyAfterTheDelay() {
        let done = Todo(title: "Ship", completed: true, completedAt: now.addingTimeInterval(-86_000))
        let notYet = TodoRules.archiving([done], now: now, delay: .oneDay)
        XCTAssertTrue(notYet[0].isArchived == false)
        XCTAssertTrue(TodoRules.nextArchiveDate(in: notYet, delay: .oneDay) == now.addingTimeInterval(400))

        let later = now.addingTimeInterval(400)
        let archived = TodoRules.archiving(notYet, now: later, delay: .oneDay)
        XCTAssertTrue(archived[0].archivedAt == later)
        XCTAssertTrue(TodoRules.nextArchiveDate(in: archived, delay: .oneDay) == nil)
    }

    func test_openItemsAndNeverDelayAreNotArchived() {
        let open = Todo(title: "Open")
        let done = Todo(title: "Done", completed: true, completedAt: now.addingTimeInterval(-1_000_000))
        XCTAssertTrue(TodoRules.archiving([open], now: now, delay: .oneHour)[0].isArchived == false)
        XCTAssertTrue(TodoRules.archiving([done], now: now, delay: .never)[0].isArchived == false)
        XCTAssertTrue(TodoRules.nextArchiveDate(in: [open, done], delay: .never) == nil)
    }

    func test_itemsFromOlderBuildsStartTheirDelayNow() {
        let legacy = Todo(title: "Old", completed: true)
        let updated = TodoRules.archiving([legacy], now: now, delay: .oneHour)
        XCTAssertTrue(updated[0].completedAt == now)
        XCTAssertTrue(updated[0].isArchived == false)
    }

    func test_favouritesComeFirstAndArchivedItemsLeaveTheList() {
        let a = Todo(title: "a")
        let b = Todo(title: "b", isFavorite: true)
        let c = Todo(title: "c", archivedAt: now)
        let d = Todo(title: "d", isFavorite: true)
        XCTAssertTrue(TodoRules.visible([a, b, c, d]).map(\.title) == ["b", "d", "a"])
        XCTAssertTrue(TodoRules.archived([a, b, c, d]).map(\.title) == ["c"])
    }

    func test_dueOnMatchesTheLocalDayAndOverdueSkipsCompleted() {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let dueToday = Todo(title: "today", dueDate: today)
        let late = Todo(title: "late", dueDate: yesterday)
        let lateDone = Todo(title: "late done", completed: true, dueDate: yesterday)
        let items = [dueToday, late, lateDone]
        XCTAssertTrue(TodoRules.due(on: now, in: items, calendar: calendar).map(\.title) == ["today"])
        XCTAssertTrue(TodoRules.isOverdue(late, now: now, calendar: calendar))
        XCTAssertTrue(!TodoRules.isOverdue(lateDone, now: now, calendar: calendar))
        XCTAssertTrue(!TodoRules.isOverdue(dueToday, now: now, calendar: calendar))
    }

    func test_decodesFilesWrittenByOlderBuilds() throws {
        let json = #"[{"id":"9E7B4D3E-8C55-4C1B-9E0A-2F7D1A6B5C40","title":"Milk","completed":false}]"#
        let todos = try JSONDecoder().decode([Todo].self, from: Data(json.utf8))
        XCTAssertTrue(todos.first?.title == "Milk")
        XCTAssertTrue(todos.first?.isFavorite == false)
        XCTAssertTrue(todos.first?.dueDate == nil)
    }
}
