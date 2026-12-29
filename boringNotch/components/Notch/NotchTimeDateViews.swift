//
//  NotchTimeDateViews.swift
//  boringNotch
//
//  Time and date tabs (upstream PR 1369 "Add basic home view").
//

import SwiftUI

struct NotchTimeView: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            Text(context.date, format: .dateTime.hour().minute())
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct NotchDateView: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 4) {
                Text(context.date, format: .dateTime.weekday(.wide))
                    .font(.title3)
                    .foregroundStyle(.gray)
                Text(context.date, format: .dateTime.month(.wide).day().year())
                    .font(.title)
                    .bold()
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
