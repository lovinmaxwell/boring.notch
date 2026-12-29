//
//  CalendarSettingsView.swift
//  boringNotch
//
//  Created by Richard Kunkli on 07/08/2024.
//

import Defaults
import EventKit
import SwiftUI

struct CalendarSettings: View {
    @ObservedObject private var calendarManager = CalendarManager.shared
    @Default(.showCalendar) var showCalendar: Bool
    @Default(.showCalendarEvents) var showCalendarEvents: Bool
    @Default(.hideCompletedReminders) var hideCompletedReminders
    @Default(.hideAllDayEvents) var hideAllDayEvents
    @Default(.autoScrollToNextEvent) var autoScrollToNextEvent
    @Default(.calendarWeekView) var calendarWeekView
    @Default(.weekStartDay) var weekStartDay
    @Default(.calendarEmptyDayContent) var emptyDayContent

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showCalendar) {
                    Text("Show calendar")
                }
                .settingsSearchAnchor(SearchKey.showCalendar)
                Defaults.Toggle(key: .showCalendarEvents) {
                    Text("Show events")
                }
                .disabled(!showCalendar)
                Defaults.Toggle(key: .calendarQuickAdd) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add events from the notch")
                        Text("Shows a + button in the calendar. Events are saved to the calendar you pick, which needs full access to Calendars.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!showCalendar)
                .settingsSearchAnchor(SearchKey.quickAdd)
                Defaults.Toggle(key: .calendarWeekView) {
                    Text("Weekly view")
                }
                .settingsSearchAnchor(SearchKey.weeklyView)
                if calendarWeekView {
                    Picker("Week starts on", selection: $weekStartDay) {
                        ForEach(WeekStartDay.allCases) { day in
                            Text(day.localizedString).tag(day)
                        }
                    }
                    .settingsSearchAnchor(SearchKey.weekStartsOn)
                }
            } header: {
                Text("General")
            } footer: {
                Text("Choose how the calendar is displayed in the notch.")
            }

            Section {
                Defaults.Toggle(key: .hideCompletedReminders) {
                    Text("Hide completed reminders")
                }
                .settingsSearchAnchor(SearchKey.hideCompletedReminders)
                Defaults.Toggle(key: .hideAllDayEvents) {
                    Text("Hide all-day events")
                }
                .settingsSearchAnchor(SearchKey.hideAllDayEvents)
                Defaults.Toggle(key: .autoScrollToNextEvent) {
                    Text("Auto-scroll to next event")
                }
                .settingsSearchAnchor(SearchKey.autoScrollToNextEvent)
                Defaults.Toggle(key: .showFullEventTitles) {
                    Text("Always show full event titles")
                }
                .settingsSearchAnchor(SearchKey.fullEventTitles)
                Defaults.Toggle(key: .joinMeetingOnEventTap) {
                    Text("Join meeting when tapping an event")
                }
                .settingsSearchAnchor(SearchKey.joinMeetingOnTap)
            } header: {
                Text("Events")
            }

            Section {
                Picker("When there are no events, show", selection: $emptyDayContent) {
                    ForEach(CalendarEmptyDayContent.allCases) { option in
                        Text(option.localizedName).tag(option)
                    }
                }
                if emptyDayContent.needsForecast {
                    CityPicker(title: "City", key: .calendarWeatherPlace)
                } else if emptyDayContent == .worldClock {
                    CityPicker(title: "City", key: .calendarWorldClockPlace)
                }
            } header: {
                Text("Days without events")
            } footer: {
                if emptyDayContent.needsForecast {
                    Text("Weather and sunrise times come from Open-Meteo for the city you choose. If they can't be loaded, the calendar shows the \"No events\" message.")
                } else {
                    Text("If the chosen option has nothing to show, the calendar shows the \"No events\" message.")
                }
            }

            Section {
                Defaults.Toggle(key: .showBibleVerse) {
                    Text("Show Bible verse of the day")
                }
                .settingsSearchAnchor(SearchKey.bibleVerse)
            } header: {
                Text("Verse of the day")
            } footer: {
                Text("Adds a Verse tab to the notch. While it is open, a verse is fetched once a day from bible-api.com.")
            }

            GoogleAccountSection()

            Section(header: Text("Calendars")) {
                if calendarManager.calendarAuthorizationStatus != .fullAccess && calendarManager.eventCalendars.isEmpty {
                    PermissionDeniedNotice(
                        message: "Calendar access is denied. Please enable it in System Settings.",
                        buttonTitle: "Open Calendar Settings",
                        privacyPane: .calendars
                    )
                } else {
                    calendarPicker(calendarManager.eventCalendars)
                    Button("Refresh Calendars", systemImage: "arrow.clockwise") {
                        Task { await calendarManager.reloadCalendarAndReminderLists() }
                    }
                    Text("Includes calendars from every account available to Apple Calendar. Selection applies to both calendar views.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section(header: Text("Reminders")) {
                if calendarManager.reminderAuthorizationStatus != .fullAccess {
                    PermissionDeniedNotice(
                        message: "Reminder access is denied. Please enable it in System Settings.",
                        buttonTitle: "Open Reminder Settings",
                        privacyPane: .reminders
                    )
                } else {
                    calendarPicker(calendarManager.reminderLists)
                }
            }
        }
        .formStyle(.grouped)
        .accentColor(.effectiveAccent)
        .navigationTitle("Calendar")
        .onAppear {
            Task {
                await calendarManager.checkCalendarAuthorization()
                await calendarManager.checkReminderAuthorization()
                if GoogleCalendarManager.shared.email != nil { await calendarManager.retryGoogle() }
            }
        }
    }

    @ViewBuilder
    private func calendarPicker(_ calendars: [CalendarModel]) -> some View {
        if calendars.isEmpty {
            Text("No calendars available.")
                .foregroundStyle(.secondary)
        } else {
            HStack {
                Text("\(calendars.filter { calendarManager.getCalendarSelected($0) }.count) of \(calendars.count) selected")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Select All") {
                    Task { await calendarManager.setCalendarsSelected(calendars, isSelected: true) }
                }
                Button("Deselect All") {
                    Task { await calendarManager.setCalendarsSelected(calendars, isSelected: false) }
                }
            }
            .controlSize(.small)

            let groups = Dictionary(grouping: calendars, by: \.account)
            ForEach(groups.keys.sorted(), id: \.self) { account in
                VStack(alignment: .leading, spacing: 12) {
                    Text(account)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach((groups[account] ?? []).sorted {
                        $0.title.localizedStandardCompare($1.title) == .orderedAscending
                    }, id: \.id) { calendar in
                        Toggle(isOn: Binding(
                            get: { calendarManager.getCalendarSelected(calendar) },
                            set: { isSelected in
                                Task { await calendarManager.setCalendarSelected(calendar, isSelected: isSelected) }
                            }
                        )) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(nsColor: calendar.color))
                                    .frame(width: 8, height: 8)
                                    .accessibilityHidden(true)
                                Text(calendar.title)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(calendar.title)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

extension CalendarSettings {
    enum SearchKey: String, SettingsSearchKey {
        case showCalendar
        case quickAdd
        case weeklyView
        case weekStartsOn
        case hideCompletedReminders
        case hideAllDayEvents
        case autoScrollToNextEvent
        case fullEventTitles
        case joinMeetingOnTap
        case bibleVerse
        case googleCalendar

        static let tab = SettingsTab.calendar

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showCalendar: .init("Show calendar", section: "General")
            case .quickAdd: .init("Add events from the notch", section: "General", keywords: ["new event", "create"])
            case .weeklyView: .init("Weekly view", section: "General")
            case .weekStartsOn: .init("Week starts on", section: "General", revealedBy: .weeklyView)
            case .hideCompletedReminders: .init("Hide completed reminders", section: "Events")
            case .hideAllDayEvents: .init("Hide all-day events", section: "Events")
            case .autoScrollToNextEvent: .init("Auto-scroll to next event", section: "Events")
            case .fullEventTitles: .init("Always show full event titles", section: "Events")
            case .joinMeetingOnTap: .init("Join meeting when tapping an event", section: "Events")
            case .bibleVerse: .init("Show Bible verse of the day", section: "Verse of the day")
            case .googleCalendar: .init(
                "Sign in with Google", section: "Google Calendar",
                keywords: ["Google Calendar", "Client ID", "OAuth"])
            }
        }
    }
}

/// Picks a city from the built-in list, grouped by region.
private struct CityPicker: View {
    let title: LocalizedStringKey
    @Default private var place: CalendarPlace?

    init(title: LocalizedStringKey, key: Defaults.Key<CalendarPlace?>) {
        self.title = title
        self._place = Default(key)
    }

    private var selection: Binding<String?> {
        Binding(
            get: { City.allCities.first { $0.matches(place) }?.id },
            set: { id in place = City.allCities.first { $0.id == id }?.place }
        )
    }

    var body: some View {
        Picker(title, selection: selection) {
            Text("Choose a city").tag(String?.none)
            ForEach(CityRegion.allCases) { region in
                Section(region.localizedName) {
                    ForEach(City.cities(in: region)) { city in
                        Text(verbatim: "\(city.name), \(city.place.detail)").tag(Optional(city.id))
                    }
                }
            }
        }
    }
}

/// The Privacy & Security panes relevant to calendar data.
private enum PrivacyPane {
    case calendars
    case reminders

    /// System Settings deep link for the pane.
    var settingsURL: URL? {
        switch self {
        case .calendars:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
        case .reminders:
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")
        }
    }
}

/// An access-denied explanation with a shortcut to the relevant pane of
/// System Settings → Privacy & Security.
private struct PermissionDeniedNotice: View {
    let message: LocalizedStringKey
    let buttonTitle: LocalizedStringKey
    let privacyPane: PrivacyPane

    var body: some View {
        VStack(spacing: 8) {
            Text(message)
                .foregroundColor(.red)
                .multilineTextAlignment(.center)
                .padding()
            Button(buttonTitle) {
                if let settingsURL = privacyPane.settingsURL {
                    NSWorkspace.shared.open(settingsURL)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

func lighterColor(from nsColor: NSColor, amount: CGFloat = 0.14) -> Color {
    let srgb = nsColor.usingColorSpace(.sRGB) ?? nsColor
    var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
    srgb.getRed(&r, green: &g, blue: &b, alpha: &a)

    func lighten(_ c: CGFloat) -> CGFloat {
        let increased = c + (1.0 - c) * amount
        return min(max(increased, 0), 1)
    }

    let nr = lighten(r)
    let ng = lighten(g)
    let nb = lighten(b)

    return Color(red: Double(nr), green: Double(ng), blue: Double(nb), opacity: Double(a))
}

struct CalendarLayoutSettings: View {
    @Default(.calendarTimelineScale) private var homeScale
    @Default(.calendarTabLayout) private var layout
    @Default(.calendarPaneTimelineScale) private var calendarScale

    var body: some View {
        Form {
            Section {
                Picker("Calendar tab layout", selection: $layout) {
                    ForEach(CalendarTabLayout.allCases) { option in
                        Text(option.localizedName).tag(option)
                    }
                }
                .settingsSearchAnchor(SearchKey.layout)
            } footer: {
                Text("Vertical day dial lists the days top to bottom beside the events (the weekly view applies only to the horizontal dial). Timeline shows a scrollable, time-scaled day with a month switcher. Stacked days shows several day timelines in a taller notch.")
            }
            .onChange(of: layout) {
                NotificationCenter.default.post(name: Notification.Name.notchHeightChanged, object: nil)
            }
            switch layout {
            case .dial, .verticalDial:
                EmptyView()
            case .timeline:
                scaleSection("Home timeline", scale: $homeScale)
            case .dayStack:
                scaleSection("Calendar pane", scale: $calendarScale)
            }
        }
        .navigationTitle("Calendar Layout")
    }

    private func scaleSection(_ title: LocalizedStringKey, scale: Binding<Double>) -> some View {
        let value = CalendarTimelineScale.clamped(scale.wrappedValue)
        let description = value == 0 ? "Fit day" : "\(Int((value * 100).rounded()))%"
        let boundedScale = Binding(
            get: { CalendarTimelineScale.clamped(scale.wrappedValue) },
            set: { scale.wrappedValue = CalendarTimelineScale.clamped($0) }
        )
        return Section {
            LabeledContent("Horizontal scale") {
                Text(description).monospacedDigit()
            }
            Slider(value: boundedScale, in: CalendarTimelineScale.range, step: 0.05) {
                Text(title)
            } minimumValueLabel: {
                Text("Fit day")
            } maximumValueLabel: {
                Text("250%")
            }
            .labelsHidden()
            .accessibilityValue(value == 0 ? "Fit day" : "\(Int((value * 100).rounded())) percent")

            Button("Reset to 100%") { scale.wrappedValue = 1.0 }
                .disabled(value == 1.0)
        } header: {
            Text(title)
        } footer: {
            Text("This scale applies only to this timeline. Fit day shows the whole day; narrow event blocks hide titles. Drag its wheel to adjust the scale.")
        }
    }
}

extension CalendarLayoutSettings {
    enum SearchKey: String, SettingsSearchKey {
        case layout

        static let tab = SettingsTab.calendarLayout

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .layout: .init("Calendar tab layout")
            }
        }
    }
}
