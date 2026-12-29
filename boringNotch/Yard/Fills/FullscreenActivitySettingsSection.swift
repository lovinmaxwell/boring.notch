//
//  FullscreenActivitySettingsSection.swift
//  Notchyard
//
//  Per-activity switches for what still shows while a full-screen app hides the notch.
//

import Defaults
import SwiftUI

struct FullscreenActivitySettingsSection: View {
    @Default(.fullscreenShownActivities) private var shown

    var body: some View {
        Section {
            ForEach(FullscreenActivityKind.allCases) { kind in
                Toggle(kind.title, isOn: binding(for: kind))
            }
        } header: {
            Text("Show over full-screen apps")
        } footer: {
            Text("While a full-screen app hides the closed notch, the activities switched on here still appear.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .settingsSearchAnchor(MediaSettingsView.SearchKey.fullscreenActivities)
    }

    private func binding(for kind: FullscreenActivityKind) -> Binding<Bool> {
        Binding(
            get: { shown.contains(kind) },
            set: { isOn in
                if isOn { shown.insert(kind) } else { shown.remove(kind) }
            }
        )
    }
}
