//
//  AddCalendarEventView.swift
//  Notchyard
//
//  The add-event form inside the notch's calendar.
//

import AppKit
import Defaults
import EventKit
import SwiftUI

struct AddCalendarEventView: View {
    @EnvironmentObject var vm: BoringViewModel
    @ObservedObject private var calendarManager = CalendarManager.shared
    @State private var draft: NewCalendarEventDraft
    @State private var calendars: [CalendarModel] = []
    @State private var errorText: String?
    @State private var isSaving = false
    @FocusState private var titleFocused: Bool
    let onDone: () -> Void

    init(day: Date, onDone: @escaping () -> Void) {
        _draft = State(initialValue: NewCalendarEventDraft(start: NewCalendarEventDraft.suggestedStart(on: day)))
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("New event")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                Button(action: onDone) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color(white: 0.6))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel")
            }

            if hasWriteAccess {
                form
            } else {
                accessMessage
            }
        }
        .padding(.horizontal, 4)
        .controlSize(.small)
        .task { await loadCalendars() }
        .onAppear {
            vm.isPopoverActive = true
            if let window = notchWindow {
                window.wantsKeyForTextInput = true
                window.makeKey()
            }
            titleFocused = true
        }
        .onDisappear {
            vm.isPopoverActive = false
            notchWindow?.wantsKeyForTextInput = false
        }
    }

    private var form: some View {
        AddCalendarEventFields(
            draft: $draft, calendars: calendars, errorText: errorText, isSaving: isSaving,
            titleFocused: $titleFocused, onSave: save)
    }

    private var accessMessage: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Adding events needs full access to your calendars. Notchyard only writes the events you add here.")
                .font(.caption)
                .foregroundStyle(Color(white: 0.7))
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow Access") {
                Task {
                    await calendarManager.checkCalendarAuthorization()
                    await loadCalendars()
                }
            }
        }
    }

    private var hasWriteAccess: Bool {
        if #available(macOS 14.0, *) {
            return calendarManager.calendarAuthorizationStatus == .fullAccess
        }
        return calendarManager.calendarAuthorizationStatus == .authorized
    }

    private func loadCalendars() async {
        let writable = await calendarManager.writableEventCalendars()
        calendars = writable.calendars
        if draft.calendarID == nil || !calendars.contains(where: { $0.id == draft.calendarID }) {
            draft.calendarID = NewCalendarEventDraft.preferredCalendarID(
                writable: calendars.map(\.id),
                lastUsed: Defaults[.calendarQuickAddLastCalendarID],
                systemDefault: writable.defaultID
            )
        }
    }

    private func save() {
        guard draft.canSave, !isSaving else {
            if draft.trimmedTitle.isEmpty { errorText = NewCalendarEventError.invalid.errorDescription }
            return
        }
        isSaving = true
        errorText = nil
        let draft = draft
        Task {
            do {
                try await calendarManager.addEvent(draft)
                Defaults[.calendarQuickAddLastCalendarID] = draft.calendarID
                isSaving = false
                onDone()
            } catch {
                isSaving = false
                errorText = error.localizedDescription
            }
        }
    }

    private var notchWindow: BoringNotchSkyLightWindow? {
        let notchWindows = NSApp.windows.compactMap { $0 as? BoringNotchSkyLightWindow }
        let mouse = NSEvent.mouseLocation
        return notchWindows.first { $0.isVisible && $0.frame.contains(mouse) }
            ?? notchWindows.first { $0.isVisible }
    }
}

/// The fields of the add-event form.
struct AddCalendarEventFields: View {
    @Binding var draft: NewCalendarEventDraft
    let calendars: [CalendarModel]
    let errorText: String?
    let isSaving: Bool
    var titleFocused: FocusState<Bool>.Binding
    let onSave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TextField("Title", text: $draft.title)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.1)))
                .focused(titleFocused)
                .onSubmit(onSave)

            HStack(spacing: 4) {
                DatePicker(
                    "Starts",
                    selection: $draft.start,
                    displayedComponents: draft.length == .allDay ? [.date] : [.date, .hourAndMinute]
                )
                .labelsHidden()
                .datePickerStyle(.field)

                Picker("Length", selection: $draft.length) {
                    ForEach(NewEventLength.allCases) { length in
                        Text(length.title).tag(length)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            HStack(spacing: 6) {
                Picker("Calendar", selection: $draft.calendarID) {
                    ForEach(calendars, id: \.id) { calendar in
                        Label {
                            Text(calendar.title)
                        } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(Color(nsColor: calendar.color))
                        }
                        .tag(calendar.id as String?)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onSave) {
                    Text("Add")
                        .font(.system(size: 11, weight: .semibold))
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSave || isSaving)
            }

            if let errorText {
                Text(errorText)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
    }

}
