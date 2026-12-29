//
//  CalendarAddEventButton.swift
//  Notchyard
//
//  The + button that opens the add-event form in the notch's calendars.
//

import Defaults
import SwiftUI

struct CalendarAddEventButton: View {
    @Default(.calendarQuickAdd) private var calendarQuickAdd
    let action: () -> Void

    var body: some View {
        if calendarQuickAdd {
            Button(action: action) {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color(white: 0.65))
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(Color.white.opacity(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(Text("Add an event"))
            .accessibilityLabel(Text("Add an event"))
        }
    }
}
