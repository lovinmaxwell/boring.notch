//
//  ShortcutsWorkspaceView.swift
//  Notchyard
//
//  The Shortcuts workspace: the user's favourite Shortcuts as buttons. Right-click one to run it
//  with text input.
//

import Defaults
import SwiftUI

struct ShortcutsWorkspaceView: View {
    @ObservedObject private var store = ShortcutsStore.shared
    @Default(.favouriteShortcuts) private var favourites
    @Default(.showShortcutsTab) private var enabled
    @State private var inputTarget: ShortcutEntry?
    @State private var inputText = ""
    @State private var hostWindow: BoringNotchSkyLightWindow?
    @FocusState private var inputFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 130), spacing: 8)]

    var body: some View {
        VStack(spacing: 6) {
            if !enabled {
                emptyState(String(localized: "Turn on the Shortcuts workspace in Settings."))
            } else if favourites.isEmpty {
                emptyState(String(localized: "Choose your favourite Shortcuts in Settings."))
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(favourites) { entry in
                            ShortcutButton(entry: entry, isRunning: store.running.contains(entry.id)) {
                                store.run(entry)
                            }
                            .contextMenu {
                                Button("Run with Text…") { beginInput(for: entry) }
                            }
                        }
                    }
                    .padding(.top, 8)
                    .padding(.horizontal, 6)
                }
                footer
            }
        }
        .background(HostWindowReader { hostWindow = $0 as? BoringNotchSkyLightWindow })
        .onChange(of: inputFocused) { _, focused in
            if focused { hostWindow?.wantsKeyForTextInput = true }
        }
        .onDisappear {
            hostWindow?.wantsKeyForTextInput = false
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let target = inputTarget {
            HStack(spacing: 6) {
                TextField(String(localized: "Text for \(target.name)"), text: $inputText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .focused($inputFocused)
                    .onSubmit { submitInput() }
                Button("Run") { submitInput() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                Button("Cancel") { inputTarget = nil }
                    .controlSize(.small)
            }
            .padding(.horizontal, 6)
        } else if let result = store.lastResult {
            HStack(spacing: 6) {
                Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(result.succeeded ? .green : .orange)
                Text(result.message)
                    .lineLimit(2)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button {
                    store.clearResult()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("Dismiss"))
            }
            .font(.system(size: 11))
            .padding(.horizontal, 8)
        }
    }

    private func emptyState(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.circle")
                .font(.system(size: 24))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Button("Open Settings") {
                SettingsWindowController.shared.showWindow(tab: .runShortcuts)
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func beginInput(for entry: ShortcutEntry) {
        inputText = ""
        inputTarget = entry
        hostWindow?.wantsKeyForTextInput = true
        inputFocused = true
    }

    private func submitInput() {
        guard let target = inputTarget else { return }
        store.run(target, input: inputText)
        inputTarget = nil
        inputFocused = false
    }
}

struct ShortcutButton: View {
    let entry: ShortcutEntry
    let isRunning: Bool
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                ZStack {
                    if isRunning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: compact ? 9 : 11, weight: .semibold))
                            .foregroundStyle(.yellow)
                    }
                }
                .frame(width: compact ? 12 : 16)
                Text(entry.name)
                    .font(.system(size: compact ? 10 : 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, compact ? 6 : 10)
            .padding(.vertical, compact ? 4 : 10)
            .frame(maxWidth: .infinity)
            .background(.white.opacity(compact ? 0.08 : 0.07), in: RoundedRectangle(cornerRadius: compact ? 7 : 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: compact ? 7 : 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isRunning)
        .help(Text("Run \(entry.name)"))
    }
}

/// The widget on the Widgets workspace: the first favourites as small buttons.
struct ShortcutsWidget: View {
    @ObservedObject private var store = ShortcutsStore.shared
    @Default(.favouriteShortcuts) private var favourites

    var body: some View {
        WidgetTileLayout(symbol: NotchWidgetKind.shortcuts.symbol, title: NotchWidgetKind.shortcuts.title) {
            if favourites.isEmpty {
                Button {
                    SettingsWindowController.shared.showWindow(tab: .runShortcuts)
                } label: {
                    Text("Choose favourites")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 3) {
                    ForEach(favourites.prefix(2)) { entry in
                        ShortcutButton(entry: entry, isRunning: store.running.contains(entry.id), compact: true) {
                            store.run(entry)
                        }
                    }
                }
            }
        }
    }
}

/// Hands the hosting window to `onResolve` once the view is in one.
private struct HostWindowReader: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
