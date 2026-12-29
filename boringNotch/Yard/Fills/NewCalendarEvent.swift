//
//  NewCalendarEvent.swift
//  Notchyard
//
//  Adding an event to the user's calendars from the notch.
//

import Defaults
@preconcurrency import EventKit
import Foundation

extension Defaults.Keys {
    /// Show an "add event" button in the notch's calendar. Off by default.
    static let calendarQuickAdd = Key<Bool>("calendarQuickAdd", default: false)
}

/// How long a new event lasts.
enum NewEventLength: Int, CaseIterable, Identifiable {
    case fifteenMinutes = 15
    case halfHour = 30
    case hour = 60
    case twoHours = 120
    case allDay = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .fifteenMinutes: String(localized: "15 min")
        case .halfHour: String(localized: "30 min")
        case .hour: String(localized: "1 hour")
        case .twoHours: String(localized: "2 hours")
        case .allDay: String(localized: "All day")
        }
    }
}

/// What the add-event form holds, and the event it makes.
struct NewCalendarEventDraft: Equatable {
    var title: String = ""
    var start: Date
    var length: NewEventLength = .hour
    var calendarID: String?

    struct Interval: Equatable {
        let start: Date
        let end: Date
        let isAllDay: Bool
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canSave: Bool { !trimmedTitle.isEmpty && calendarID != nil }

    /// Start and end of the event. An all-day event covers the start's whole day.
    func interval(in calendar: Calendar = .current) -> Interval {
        if length == .allDay {
            let day = calendar.startOfDay(for: start)
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            return Interval(start: day, end: next, isAllDay: true)
        }
        return Interval(start: start, end: start.addingTimeInterval(TimeInterval(length.rawValue * 60)), isAllDay: false)
    }

    /// The next quarter hour after `now` on `day`'s date (today), or 9:00 on another day.
    static func suggestedStart(on day: Date, now: Date = Date(), calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now) {
            let minute = calendar.component(.minute, from: now)
            let roundedUp = (minute / 15 + 1) * 15
            let hourStart = calendar.date(bySettingHour: calendar.component(.hour, from: now), minute: 0, second: 0, of: now) ?? now
            return hourStart.addingTimeInterval(TimeInterval(roundedUp * 60))
        }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? calendar.startOfDay(for: day)
    }

    /// The calendar to preselect: the last one used if it can still take events, else the
    /// system's default calendar for new events, else the first writable one.
    static func preferredCalendarID(writable: [String], lastUsed: String?, systemDefault: String?) -> String? {
        if let lastUsed, writable.contains(lastUsed) { return lastUsed }
        if let systemDefault, writable.contains(systemDefault) { return systemDefault }
        return writable.first
    }
}

extension Defaults.Keys {
    /// The calendar the last event added from the notch went into.
    static let calendarQuickAddLastCalendarID = Key<String?>("calendarQuickAddLastCalendarID", default: nil)
}

enum NewCalendarEventError: LocalizedError {
    case noAccess
    case calendarUnavailable
    case invalid

    var errorDescription: String? {
        switch self {
        case .noAccess: String(localized: "Allow full access to Calendars in System Settings to add events.")
        case .calendarUnavailable: String(localized: "That calendar can't take new events.")
        case .invalid: String(localized: "Give the event a title.")
        }
    }
}
