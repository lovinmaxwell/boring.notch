//
//  Todo.swift
//  boringNotch
//
//  Created by Sidharth Sangelia on 11/07/26.
//


import Foundation

struct Todo: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var completed: Bool
    /// Favourites stay at the top of the list.
    var isFavorite: Bool
    /// The day the item is due (stored as the start of that local day), if any.
    var dueDate: Date?
    /// When the item was last checked off; the archive delay counts from here.
    var completedAt: Date?
    /// When the item moved to the archive. Archived items leave the notch list.
    var archivedAt: Date?

    init(
        id: UUID = UUID(),
        title: String,
        completed: Bool = false,
        isFavorite: Bool = false,
        dueDate: Date? = nil,
        completedAt: Date? = nil,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.completed = completed
        self.isFavorite = isFavorite
        self.dueDate = dueDate
        self.completedAt = completedAt
        self.archivedAt = archivedAt
    }

    var isArchived: Bool { archivedAt != nil }

    private enum CodingKeys: String, CodingKey {
        case id, title, completed, isFavorite, dueDate, completedAt, archivedAt
    }

    // Files written by older builds only have id, title and completed.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        completed = try container.decode(Bool.self, forKey: .completed)
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        dueDate = try container.decodeIfPresent(Date.self, forKey: .dueDate)
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        archivedAt = try container.decodeIfPresent(Date.self, forKey: .archivedAt)
    }
}

/// How long a checked-off to-do stays in the list before it moves to the archive.
enum TodoArchiveDelay: String, CaseIterable, Identifiable, Codable {
    case oneHour
    case oneDay
    case oneWeek
    case never

    var id: String { rawValue }

    var interval: TimeInterval? {
        switch self {
        case .oneHour: 3600
        case .oneDay: 86_400
        case .oneWeek: 7 * 86_400
        case .never: nil
        }
    }

    var title: String {
        switch self {
        case .oneHour: String(localized: "After an hour", comment: "To-do archive delay")
        case .oneDay: String(localized: "After a day", comment: "To-do archive delay")
        case .oneWeek: String(localized: "After a week", comment: "To-do archive delay")
        case .never: String(localized: "Never", comment: "To-do archive delay")
        }
    }
}

/// The rules behind the to-do list: ordering, automatic archiving and due dates.
/// Pure functions, so the store and the tests share them.
enum TodoRules {
    /// The date `todo` moves to the archive, or nil when it never will.
    static func archiveDate(for todo: Todo, delay: TodoArchiveDelay) -> Date? {
        guard todo.completed, !todo.isArchived, let completedAt = todo.completedAt,
              let interval = delay.interval else { return nil }
        return completedAt.addingTimeInterval(interval)
    }

    /// Archives every completed item whose delay has passed by `now`.
    /// Items completed by an older build (no completion date) start their delay at `now`.
    static func archiving(_ todos: [Todo], now: Date, delay: TodoArchiveDelay) -> [Todo] {
        todos.map { todo in
            var todo = todo
            if todo.completed, todo.completedAt == nil { todo.completedAt = now }
            if let date = archiveDate(for: todo, delay: delay), date <= now {
                todo.archivedAt = now
            }
            return todo
        }
    }

    /// The earliest pending archive date, used to schedule the next check.
    static func nextArchiveDate(in todos: [Todo], delay: TodoArchiveDelay) -> Date? {
        todos.compactMap { archiveDate(for: $0, delay: delay) }.min()
    }

    /// The items shown in the list: not archived, favourites first, otherwise in stored order.
    static func visible(_ todos: [Todo]) -> [Todo] {
        let active = todos.filter { !$0.isArchived }
        return active.filter(\.isFavorite) + active.filter { !$0.isFavorite }
    }

    /// Archived items, most recently archived first.
    static func archived(_ todos: [Todo]) -> [Todo] {
        todos.filter(\.isArchived).sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
    }

    /// Items due on the local day containing `day`.
    static func due(on day: Date, in todos: [Todo], calendar: Calendar = .current) -> [Todo] {
        visible(todos).filter { todo in
            guard let due = todo.dueDate else { return false }
            return calendar.isDate(due, inSameDayAs: day)
        }
    }

    /// True when an open item's due day is before the day containing `now`.
    static func isOverdue(_ todo: Todo, now: Date, calendar: Calendar = .current) -> Bool {
        guard !todo.completed, let due = todo.dueDate else { return false }
        return due < calendar.startOfDay(for: now)
    }
}
