//
//  TerminalWorkspaceView.swift
//  Notchyard
//
//  The Terminal workspace: the shell's screen, its title and a restart button.
//

import Defaults
import SwiftUI

struct TerminalWorkspaceView: View {
    @ObservedObject private var controller = TerminalSessionController.shared
    @State private var focused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            ZStack {
                TerminalScreenView(controller: controller) { focused = $0 }
                overlay
            }
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(.horizontal, 2)
        .onAppear { controller.startIfNeeded() }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(controller.title.isEmpty ? String(localized: "Terminal") : controller.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 6)
            if controller.state == .running {
                Text(focused ? "Esc to stop typing" : "Click to type")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            Button {
                controller.restart()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(Text("Restart the shell"))
            .accessibilityLabel(Text("Restart the shell"))
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var overlay: some View {
        switch controller.state {
        case .exited:
            notice(String(localized: "The shell exited. Press Return to start a new one."))
        case .failed:
            notice(String(localized: "The shell could not be started. The helper may have stopped; press Return to try again."))
        case .idle where !Defaults[.showTerminalTab]:
            notice(String(localized: "Turn on the Terminal workspace in Settings."))
        case .idle, .starting, .running:
            EmptyView()
        }
    }

    private func notice(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.75), in: Capsule())
                .padding(.bottom, 8)
        }
        .allowsHitTesting(false)
    }
}
