//
//  TodosWindow.swift
//  Notchyard
//
//  The to-dos window: a month calendar with the items due each day, the full list,
//  the items without a date and the archive, with a focus-timer button on each item.
//

import Defaults
import SwiftUI

enum TodosWindowSection: Hashable {
    case day(Date)
    case all
    case undated
    case archive
}

@MainActor
final class TodosWindowController: ObservableObject {
    static let shared = TodosWindowController()

    @Published var section: TodosWindowSection = .day(Calendar.current.startOfDay(for: Date()))
    @Published var displayedMonth = Date()

    func show(selecting day: Date? = nil) {
        if let day {
            section = .day(Calendar.current.startOfDay(for: day))
            displayedMonth = day
        }
        ProductivityWindow.show(
            identifier: "todos",
            title: String(localized: "To-dos", comment: "To-dos window title"),
            size: CGSize(width: 760, height: 500),
            minSize: CGSize(width: 640, height: 420)
        ) {
            TodosWindowView()
        }
    }
}

struct TodosWindowView: View {
    @ObservedObject private var store = TodoStore.shared
    @ObservedObject private var model = TodosWindowController.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                TodoMonthCalendar(
                    month: $model.displayedMonth,
                    selection: $model.section,
                    todos: store.todos
                )
                Divider()
                sectionButton(.all, title: "All to-dos", icon: "checklist", count: store.visible.count)
                sectionButton(.undated, title: "No due date", icon: "tray", count: store.visible.filter { $0.dueDate == nil }.count)
                sectionButton(.archive, title: "Archive", icon: "archivebox", count: store.archived.count)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(width: 290)
            .background(.background.secondary)

            Divider()

            TodoSectionList(section: model.section)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 640, minHeight: 420)
    }

    private func sectionButton(_ section: TodosWindowSection, title: LocalizedStringKey, icon: String, count: Int) -> some View {
        Button {
            model.section = section
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(model.section == section ? Color.accentColor.opacity(0.18) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A month grid; each day shows a dot per due item (up to three) and selects that day.
struct TodoMonthCalendar: View {
    @Binding var month: Date
    @Binding var selection: TodosWindowSection
    let todos: [Todo]
    private let calendar = Calendar.current

    private var dueCounts: [Date: Int] {
        TodoRules.visible(todos).reduce(into: [:]) { counts, todo in
            guard let due = todo.dueDate, !todo.completed else { return }
            counts[calendar.startOfDay(for: due), default: 0] += 1
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
                Spacer()
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .help(Text("Previous month"))
                Button("Today") {
                    month = Date()
                    selection = .day(calendar.startOfDay(for: Date()))
                }
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    .help(Text("Next month"))
            }
            .buttonStyle(.borderless)

            let counts = dueCounts
            let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7])
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(CalendarMonthGeometry.cells(containing: month, calendar: calendar).enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayCell(date, count: counts[calendar.startOfDay(for: date)] ?? 0)
                    } else {
                        Color.clear.frame(height: 34)
                    }
                }
            }
        }
    }

    private func dayCell(_ date: Date, count: Int) -> some View {
        let isSelected = selection == .day(calendar.startOfDay(for: date))
        let isToday = calendar.isDateInToday(date)
        return Button {
            selection = .day(calendar.startOfDay(for: date))
        } label: {
            VStack(spacing: 2) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 12, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))
                HStack(spacing: 2) {
                    ForEach(0..<min(count, 3), id: \.self) { _ in
                        Circle().fill(isSelected ? Color.white : Color.orange).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(date.formatted(date: .long, time: .omitted)), \(count) due"))
    }

    private func shiftMonth(_ delta: Int) {
        if let next = calendar.date(byAdding: .month, value: delta, to: month) { month = next }
    }
}

/// The items of one section with an add field (dated to the selected day).
struct TodoSectionList: View {
    let section: TodosWindowSection
    @ObservedObject private var store = TodoStore.shared
    @State private var newTitle = ""

    private var items: [Todo] {
        switch section {
        case .day(let day): TodoRules.due(on: day, in: store.todos)
        case .all: store.visible
        case .undated: store.visible.filter { $0.dueDate == nil }
        case .archive: store.archived
        }
    }

    private var title: String {
        switch section {
        case .day(let day): day.formatted(date: .complete, time: .omitted)
        case .all: String(localized: "All to-dos")
        case .undated: String(localized: "No due date")
        case .archive: String(localized: "Archive")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                if section == .archive, !items.isEmpty {
                    Button("Clear archive", role: .destructive) { store.clearArchive() }
                }
            }
            if section != .archive {
                HStack {
                    Image(systemName: "plus.circle").foregroundStyle(.secondary)
                    TextField(addPlaceholder, text: $newTitle)
                        .textFieldStyle(.plain)
                        .onSubmit(add)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
            }
            if items.isEmpty {
                Spacer()
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                List {
                    ForEach(items) { todo in
                        if section == .archive {
                            ArchivedWindowRow(todo: todo)
                        } else {
                            TodoWindowRow(todo: todo)
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .padding(16)
    }

    private var addPlaceholder: String {
        if case .day(let day) = section {
            return String(localized: "Add a to-do due \(day.formatted(.dateTime.month(.abbreviated).day()))…")
        }
        return String(localized: "Add a to-do…")
    }

    private var emptyText: String {
        switch section {
        case .day: String(localized: "Nothing due this day.")
        case .all: String(localized: "No to-dos.")
        case .undated: String(localized: "Every to-do has a due date.")
        case .archive: String(localized: "Checked-off to-dos move here after the delay set in Settings.")
        }
    }

    private func add() {
        if case .day(let day) = section {
            store.add(newTitle, dueDate: day)
        } else {
            store.add(newTitle)
        }
        newTitle = ""
    }
}

private struct TodoWindowRow: View {
    let todo: Todo
    @ObservedObject private var store = TodoStore.shared
    @ObservedObject private var pomodoro = PomodoroManager.shared
    @Default(.enablePomodoro) private var pomodoroEnabled
    @State private var title = ""
    @State private var showsDuePicker = false

    var body: some View {
        HStack(spacing: 10) {
            Button { store.toggle(todo) } label: {
                Image(systemName: todo.completed ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(todo.completed ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(todo.completed ? Text("Mark as incomplete") : Text("Mark as complete"))

            TextField("", text: $title)
                .textFieldStyle(.plain)
                .strikethrough(todo.completed)
                .foregroundStyle(todo.completed ? .secondary : .primary)
                .onSubmit { store.edit(todo, title: title) }
                .onAppear { title = todo.title }
                .onChange(of: todo.title) { _, new in title = new }

            Spacer(minLength: 0)

            Button { showsDuePicker.toggle() } label: {
                if let due = todo.dueDate {
                    TodoDueBadge(date: due, overdue: TodoRules.isOverdue(todo, now: Date()))
                        .colorScheme(.dark)
                } else {
                    Image(systemName: "calendar.badge.plus").foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .help(Text("Set a due date"))
            .popover(isPresented: $showsDuePicker) {
                DueDatePopover(todo: todo)
            }

            Button { store.toggleFavorite(todo) } label: {
                Image(systemName: todo.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(todo.isFavorite ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(todo.isFavorite ? Text("Unpin from the top") : Text("Pin to the top"))

            Button {
                PomodoroManager.shared.startFocus(on: todo.title)
            } label: {
                Image(systemName: isFocusing ? "timer.circle.fill" : "timer")
                    .foregroundStyle(isFocusing ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!pomodoroEnabled || todo.completed)
            .help(pomodoroEnabled ? Text("Start a focus session for this to-do") : Text("Turn on the focus timer in Settings to use this"))

            Button { store.delete(todo) } label: {
                Image(systemName: "trash").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(Text("Delete"))
        }
        .padding(.vertical, 2)
    }

    private var isFocusing: Bool {
        pomodoro.isRunning && pomodoro.phase == .focus && pomodoro.focusTitle == todo.title
    }
}

private struct DueDatePopover: View {
    let todo: Todo
    @ObservedObject private var store = TodoStore.shared
    @State private var date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            DatePicker("Due", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            HStack {
                Button("No due date") { store.setDueDate(nil, for: todo) }
                    .disabled(todo.dueDate == nil)
                Spacer()
                Button("Set") { store.setDueDate(date, for: todo) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .onAppear { date = todo.dueDate ?? Date() }
    }
}

private struct ArchivedWindowRow: View {
    let todo: Todo
    @ObservedObject private var store = TodoStore.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
            Text(todo.title).foregroundStyle(.secondary)
            Spacer()
            if let archived = todo.archivedAt {
                Text(archived, format: .dateTime.month(.abbreviated).day())
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Button("Restore") { store.restore(todo) }
            Button { store.delete(todo) } label: { Image(systemName: "trash") }
                .buttonStyle(.plain)
                .help(Text("Delete"))
        }
    }
}
