//
//  CalendarManager.swift
//  boringNotch
//
//  Created by Harsh Vardhan  Goswami  on 08/09/24.
//

import Defaults
import EventKit
import SwiftUI

// MARK: - CalendarManager

@MainActor
final class CalendarManager: ObservableObject {
    static let shared = CalendarManager()

    @Published var currentWeekStartDate: Date
    @Published var events: [EventModel] = []
    @Published var indicatorEvents: [Date: [Color]] = [:]
    @Published var allCalendars: [CalendarModel] = []
    @Published var eventCalendars: [CalendarModel] = []
    @Published var reminderLists: [CalendarModel] = []
    @Published var selectedCalendarIDs: Set<String> = []
    @Published var calendarAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    @Published var reminderAuthorizationStatus: EKAuthorizationStatus = .notDetermined
    private var selectedCalendars: [CalendarModel] = []
    private let calendarService: any CalendarServiceProviding
    private var google: GoogleCalendarManager { .shared }
    private var eventsRequestID = 0

    private var eventStoreChangedObserver: NSObjectProtocol?
    /// EventKit can fire EKEventStoreChanged in bursts during syncs; reloads
    /// coalesce so the UI refreshes once per burst instead of per notification.
    private var reloadTask: Task<Void, Never>?
    /// Day currently held in `events`; a repeat query for it is dropped. Cleared on
    /// reload so external EventKit changes still refetch.
    private var loadedWeekStartDate: Date?
    /// Start-of-day dates that have events/reminders, keyed by month plus the visibility filters.
    private var daysWithEventsCache: [String: Set<Date>] = [:]
    /// Bumped on invalidation so an in-flight fetch can't write stale data back into the cache.
    private var daysWithEventsGeneration = 0

    init(calendarService: any CalendarServiceProviding = CalendarService()) {
        self.calendarService = calendarService
        self.currentWeekStartDate = CalendarManager.startOfDay(Date())
        setupEventStoreChangedObserver()
        Task {
            await reloadCalendarAndReminderLists()
        }
    }

    deinit {
        if let observer = eventStoreChangedObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func setupEventStoreChangedObserver() {
        eventStoreChangedObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.reloadTask == nil else { return }
            self.reloadTask = Task { @MainActor in
                defer { self.reloadTask = nil }
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                await self.reloadCalendarAndReminderLists()
            }
        }
    }

    @MainActor
    func reloadCalendarAndReminderLists() async {
        let all = await calendarService.calendars() + google.calendars
        self.eventCalendars = all.filter { !$0.isReminder }
        self.reminderLists = all.filter { $0.isReminder }
        self.allCalendars = all // for legacy compatibility, can be removed if not needed
        loadedWeekStartDate = nil
        updateSelectedCalendars()
        invalidateDaysWithEventsCache()
    }

    func checkCalendarAuthorization() async {
        let status = EKEventStore.authorizationStatus(for: .event)
        DispatchQueue.main.async {
            Log.calendar.debug("📅 Current calendar authorization status: \(String(describing: status))")
            self.calendarAuthorizationStatus = status
        }

        switch status {
        case .notDetermined:
            guard let granted = try? await calendarService.requestAccess(to: .event) else {
                self.calendarAuthorizationStatus = .notDetermined
                return
            }
            self.calendarAuthorizationStatus = granted ? .fullAccess : .denied
            if granted {
                await reloadCalendarAndReminderLists()
                await updateEvents()
            }
        case .restricted, .denied:
            NSLog("Calendar access denied or restricted")
        case .fullAccess:
            NSLog("Full access")
            await reloadCalendarAndReminderLists()
            await updateEvents()
        case .writeOnly:
            NSLog("Write only")
        @unknown default:
            Log.calendar.debug("Unknown authorization status")
        }
    }

    func checkReminderAuthorization() async {
        let status = EKEventStore.authorizationStatus(for: .reminder)
        DispatchQueue.main.async {
            Log.calendar.debug("📅 Current reminder authorization status: \(String(describing: status))")
            self.reminderAuthorizationStatus = status
        }

        switch status {
        case .notDetermined:
            guard let granted = try? await calendarService.requestAccess(to: .reminder) else {
                self.reminderAuthorizationStatus = .notDetermined
                return
            }
            self.reminderAuthorizationStatus = granted ? .fullAccess : .denied
            if granted {
                await reloadCalendarAndReminderLists()
            }
        case .restricted, .denied:
            NSLog("Reminder access denied or restricted")
        case .fullAccess:
            NSLog("Full access")
            await reloadCalendarAndReminderLists()
        case .writeOnly:
            NSLog("Write only")
        @unknown default:
            Log.calendar.debug("Unknown authorization status")
        }
    }

    func updateSelectedCalendars() {
        // Populate selectedCalendarIDs based on Defaults calendar selection state
        switch Defaults[.calendarSelectionState] {
        case .all:
            selectedCalendarIDs = Set(allCalendars.map { $0.id })
        case .selected(let identifiers):
            selectedCalendarIDs = identifiers
        }

        // Update the local calendar objects that correspond to the selected ids
        selectedCalendars = allCalendars.filter { selectedCalendarIDs.contains($0.id) }
    }

    func getCalendarSelected(_ calendar: CalendarModel) -> Bool {
        return selectedCalendarIDs.contains(calendar.id)
    }

    func setCalendarSelected(_ calendar: CalendarModel, isSelected: Bool) async {
        await setCalendarsSelected([calendar], isSelected: isSelected)
            }

    func setCalendarsSelected(_ calendars: [CalendarModel], isSelected: Bool) async {
        Defaults[.calendarSelectionState] = Defaults[.calendarSelectionState].settingSelected(
            Set(calendars.map(\.id)), isSelected: isSelected, availableIDs: Set(allCalendars.map(\.id)))
        updateSelectedCalendars()
        invalidateDaysWithEventsCache()
        await updateEvents()
    }

    static func startOfDay(_ date: Date) -> Date {
        return Calendar.current.startOfDay(for: date)
    }

    func updateCurrentDate(_ date: Date) async {
        let startOfDay = Calendar.current.startOfDay(for: date)
        currentWeekStartDate = startOfDay
        guard loadedWeekStartDate != startOfDay else { return }
        await updateEvents()
    }

    /// Days in `month` that have at least one visible event or reminder.
    func daysWithEvents(in month: Date) async -> Set<Date> {
        let calendar = Calendar.current
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return [] }
        let key = Self.monthCacheKey(for: interval.start, calendar: calendar)
            + "|\(Defaults[.hideAllDayEvents])|\(Defaults[.hideCompletedReminders])"
        let generation = daysWithEventsGeneration
        if let cached = daysWithEventsCache[key] {
            return cached
        }

        let eventsResult = await fetchEvents(
            from: interval.start,
            to: interval.end,
            calendars: selectedCalendars.map { $0.id }
        )

        var days = Set<Date>()
        for event in eventsResult where shouldShowOnMonthGrid(event) {
            for day in daysCovered(by: event, calendar: calendar) where day >= interval.start && day < interval.end {
                days.insert(day)
            }
        }

        if generation == daysWithEventsGeneration {
            daysWithEventsCache[key] = days
        }
        return days
    }

    /// The next event in the selected calendars that hasn't ended by `date`, looking
    /// up to `days` ahead. Used by the calendar's "Next event" empty-day option.
    func nextUpcomingEvent(after date: Date, withinDays days: Int = 60) async -> EventModel? {
        guard let end = Calendar.current.date(byAdding: .day, value: days, to: date) else { return nil }
        let upcoming = await fetchEvents(
            from: date,
            to: end,
            calendars: selectedCalendars.map { $0.id }
        )
        return NextEventFinder.firstUpcoming(in: upcoming, after: date, hideAllDay: Defaults[.hideAllDayEvents])
    }

    /// Query the timeline's rolling range without changing the selected calendar day.
    func events(from start: Date, to end: Date) async -> [EventModel] {
        await reloadCalendarAndReminderLists()
        let identifiers = selectedCalendarIDs
        guard !identifiers.isEmpty else { return [] }
        let result = await fetchEvents(from: start, to: end, calendars: Array(identifiers))
        // EventKit treats an empty per-entity calendar list as every calendar.
        return result.filter { identifiers.contains($0.calendar.id) }
    }

    private func updateEvents() async {
        eventsRequestID += 1
        let requestID = eventsRequestID
        let date = currentWeekStartDate
        let calendarIDs = selectedCalendars.map { $0.id }
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: date) else { return }
        let eventsResult = await fetchEvents(
            from: date,
            to: end,
            calendars: calendarIDs
        )
        guard requestID == eventsRequestID, date == currentWeekStartDate,
              Set(calendarIDs) == Set(selectedCalendars.map(\.id)) else { return }
        self.events = eventsResult
        loadedWeekStartDate = currentWeekStartDate
        
        let indicatorStart = Calendar.current.date(byAdding: .day, value: -14, to: currentWeekStartDate)!
        let indicatorEnd = Calendar.current.date(byAdding: .day, value: 30, to: currentWeekStartDate)!
        
        let indicatorEventsResult = await fetchEvents(
            from: indicatorStart,
            to: indicatorEnd,
            calendars: calendarIDs
        )
        
        var newIndicators: [Date: [Color]] = [:]
        for event in indicatorEventsResult {
            if event.type.isReminder {
                if case .reminder(let completed) = event.type {
                    if completed && Defaults[.hideCompletedReminders] { continue }
                }
            }
            if event.isAllDay && Defaults[.hideAllDayEvents] { continue }
            
            let color = Color(event.calendar.color)
            
            var currentDate = Calendar.current.startOfDay(for: event.start)
            // An event ending at midnight (all-day events do) does not occupy the next day.
            let endDate = Calendar.current.startOfDay(for: max(event.start, event.end.addingTimeInterval(-1)))
            
            while currentDate <= endDate {
                if newIndicators[currentDate] == nil {
                    newIndicators[currentDate] = []
                }
                if !newIndicators[currentDate]!.contains(color) && newIndicators[currentDate]!.count < 4 {
                    newIndicators[currentDate]!.append(color)
                }
                currentDate = Calendar.current.date(byAdding: .day, value: 1, to: currentDate)!
            }
        }
        self.indicatorEvents = newIndicators

        // What Google sent last time is shown first; reload it when it is stale.
        await refreshGoogle()
    }

    /// EventKit events plus those loaded from a Google sign-in.
    private func fetchEvents(from start: Date, to end: Date, calendars ids: [String]) async -> [EventModel] {
        let local = await calendarService.events(from: start, to: end, calendars: ids)
        let remote = google.events(from: start, to: end, calendars: ids)
        return remote.isEmpty ? local : (local + remote).sorted { $0.start < $1.start }
    }

    /// Reloads from Google when the last load is stale, then shows what changed.
    private func refreshGoogle(force: Bool = false) async {
        let known = google.calendars
        guard await google.refresh(force: force) else { return }
        if google.calendars != known {
            await reloadCalendarAndReminderLists()
        } else {
            loadedWeekStartDate = nil
            invalidateDaysWithEventsCache()
        }
        await updateEvents()
    }

    // MARK: - Google

    func connectGoogle() async {
        guard await google.signIn() else { return }
        await reloadCalendarAndReminderLists()
        // Calendars picked by hand would leave the new ones unticked, and nothing from Google would show.
        if case .selected = Defaults[.calendarSelectionState] {
            await setCalendarsSelected(google.calendars, isSelected: true)
        } else {
            await updateEvents()
        }
    }

    func retryGoogle() async {
        await refreshGoogle(force: true)
    }

    func disconnectGoogle() async {
        await google.signOut()
        await reloadCalendarAndReminderLists()
        await updateEvents()
    }

    func writableEventCalendars() async -> (calendars: [CalendarModel], defaultID: String?) {
        await calendarService.writableEventCalendars()
    }

    /// Saves the event the add-event form describes; the store-changed notification reloads.
    func addEvent(_ draft: NewCalendarEventDraft) async throws {
        guard let calendarID = draft.calendarID, !draft.trimmedTitle.isEmpty else {
            throw NewCalendarEventError.invalid
        }
        let interval = draft.interval()
        try await calendarService.createEvent(
            title: draft.trimmedTitle, start: interval.start, end: interval.end,
            isAllDay: interval.isAllDay, calendarID: calendarID)
    }

    func setReminderCompleted(reminderID: String, completed: Bool) async {
        await calendarService.setReminderCompleted(reminderID: reminderID, completed: completed)
        invalidateDaysWithEventsCache()
        // Refresh events after updating
        await updateEvents()
    }

    private func invalidateDaysWithEventsCache() {
        daysWithEventsCache.removeAll()
        daysWithEventsGeneration += 1
    }

    private static func monthCacheKey(for monthStart: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.year, .month], from: monthStart)
        return "\(comps.year ?? 0)-\(comps.month ?? 0)"
    }

    private func shouldShowOnMonthGrid(_ event: EventModel) -> Bool {
        if case .reminder(let completed) = event.type {
            if completed && Defaults[.hideCompletedReminders] {
                return false
            }
        }
        if event.isAllDay && Defaults[.hideAllDayEvents] {
            return false
        }
        return true
    }

    /// Inclusive start-of-day dates covered by an event (handles exclusive midnight ends).
    private func daysCovered(by event: EventModel, calendar: Calendar) -> [Date] {
        let start = calendar.startOfDay(for: event.start)
        var endExclusive = calendar.startOfDay(for: event.end)
        if event.end > endExclusive {
            endExclusive = calendar.date(byAdding: .day, value: 1, to: endExclusive) ?? endExclusive
        }
        if endExclusive <= start {
            return [start]
        }
        var result: [Date] = []
        var day = start
        while day < endExclusive {
            result.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result
    }
}
