//
//  TodoRow.swift
//  boringNotch
//
//  Created by Sidharth Sangelia on 11/07/26.
//


import Defaults
import SwiftUI

struct TodoRow: View {
    let todo: Todo
    @ObservedObject private var store = TodoStore.shared

    @State private var isEditing = false
    @State private var editingTitle = ""
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TodoCheckbox(isOn: todo.completed) {
                store.toggle(todo)
            }

            if isEditing {
                TextField("", text: $editingTitle)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .foregroundColor(.white)
                    .focused($isFocused)
                    .onSubmit(commitEdit)
                    .onExitCommand(perform: cancelEdit)
                    .onAppear { isFocused = true }
            } else {
                Text(todo.title)
                    .font(.callout)
                    .foregroundColor(.white)
                    .strikethrough(todo.completed, color: Color(white: 0.55))
                    .opacity(todo.completed ? 0.4 : 1.0)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .onTapGesture(count: 2, perform: beginEdit)
            }

            Spacer(minLength: 0)

            if let due = todo.dueDate, !isEditing {
                TodoDueBadge(date: due, overdue: TodoRules.isOverdue(todo, now: Date()))
            }

            if (isHovering || todo.isFavorite) && !isEditing {
                Button(action: { store.toggleFavorite(todo) }) {
                    Image(systemName: todo.isFavorite ? "star.fill" : "star")
                        .foregroundColor(todo.isFavorite ? .yellow.opacity(0.85) : Color(white: 0.55))
                }
                .buttonStyle(PlainButtonStyle())
                .help(todo.isFavorite ? Text("Unpin from the top") : Text("Pin to the top"))
            }

            if isHovering && !isEditing {
                Button(action: { store.delete(todo) }) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Color(white: 0.55))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(.vertical, 3)
        .onHover { isHovering = $0 }
        .contextMenu { TodoContextMenu(todo: todo) }
    }

    private func beginEdit() {
        editingTitle = todo.title
        isEditing = true
    }

    private func commitEdit() {
        store.edit(todo, title: editingTitle)
        isEditing = false
    }

    private func cancelEdit() {
        isEditing = false
    }
}

/// Ring color is user-configurable (Settings → Todos), defaulting to a
/// neutral white rather than the system accent.
private struct TodoCheckbox: View {
    let isOn: Bool
    let action: () -> Void

    @Default(.todosCheckboxColor) private var checkboxColor

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(checkboxColor.opacity(isOn ? 0.9 : 0.4), lineWidth: 1.5)
                    .frame(width: 14, height: 14)
                if isOn {
                    Circle()
                        .fill(checkboxColor.opacity(0.9))
                        .frame(width: 7, height: 7)
                }
                // Invisible fill widens the tap target beyond the thin ring.
                Circle()
                    .fill(Color.black.opacity(0.001))
                    .frame(width: 20, height: 20)
            }
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityLabel(isOn ? "Mark as incomplete" : "Mark as complete")
    }
}

/// A short due-day label ("Today", "Tomorrow", "Mon 3"), red when overdue.
struct TodoDueBadge: View {
    let date: Date
    let overdue: Bool

    var body: some View {
        Text(Self.label(for: date))
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(overdue ? .red.opacity(0.85) : Color.white.opacity(0.5))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    static func label(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today", comment: "Due date") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "Tomorrow", comment: "Due date")
        }
        return date.formatted(.dateTime.weekday(.abbreviated).day())
    }
}

/// Due date, pin, focus and delete actions for one to-do.
struct TodoContextMenu: View {
    let todo: Todo
    @ObservedObject private var store = TodoStore.shared

    var body: some View {
        Button(todo.isFavorite ? "Unpin from the top" : "Pin to the top") { store.toggleFavorite(todo) }
        Menu("Due") {
            Button("Today") { store.setDueDate(Date(), for: todo) }
            Button("Tomorrow") { store.setDueDate(Calendar.current.date(byAdding: .day, value: 1, to: Date()), for: todo) }
            Button("Next week") { store.setDueDate(Calendar.current.date(byAdding: .day, value: 7, to: Date()), for: todo) }
            Button("Pick a day…") { TodosWindowController.shared.show(selecting: todo.dueDate ?? Date()) }
            if todo.dueDate != nil {
                Divider()
                Button("No due date") { store.setDueDate(nil, for: todo) }
            }
        }
        if !todo.completed && Defaults[.enablePomodoro] {
            Button("Focus on this") { PomodoroManager.shared.startFocus(on: todo.title) }
        }
        Divider()
        Button("Delete", role: .destructive) { store.delete(todo) }
    }
}
