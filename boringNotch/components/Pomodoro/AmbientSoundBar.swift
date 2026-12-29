//
//  AmbientSoundBar.swift
//  boringNotch
//
//  Compact focus-sound picker for the Timer tab: a horizontally scrolling
//  strip of icon chips plus an inline volume slider that appears while playing.
//

import SwiftUI

struct AmbientSoundBar: View {
    var accent: Color
    @ObservedObject private var sound = AmbientSoundManager.shared
    @ObservedObject private var ownFiles = UserFocusSounds.shared

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(AmbientSoundManager.Sound.allCases) { item in
                        chip(item)
                    }
                    ownFilesChip
                }
                .padding(.vertical, 1)
            }

            if sound.current != nil || ownFiles.isPlaying {
                volumeControl
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(.snappy(duration: 0.2), value: sound.current)
        .animation(.snappy(duration: 0.2), value: ownFiles.isPlaying)
    }

    /// The user's own audio files instead of a generated sound.
    private var ownFilesChip: some View {
        let active = ownFiles.isPlaying
        return Button {
            sound.toggleOwnFiles()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 9, weight: .semibold))
                if active {
                    Text("My sounds")
                        .font(.system(size: 9, weight: .bold))
                        .fixedSize()
                }
            }
            .foregroundStyle(active ? Color.black : Color.white.opacity(0.6))
            .frame(height: 22)
            .padding(.horizontal, active ? 9 : 7)
            .background(Capsule().fill(active ? accent : Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(ownFiles.hasFiles ? Text("Play your own sound files") : Text("Choose your own sound files"))
        .contextMenu {
            Button("Choose sound files…") {
                if ownFiles.chooseFiles() {
                    sound.stop()
                    sound.toggleOwnFiles()
                }
            }
            if ownFiles.hasFiles {
                Button("Remove my sound files", role: .destructive) { ownFiles.removeFiles() }
            }
        }
    }

    private func chip(_ item: AmbientSoundManager.Sound) -> some View {
        let active = sound.current == item
        return Button {
            sound.toggle(item)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: item.icon)
                    .font(.system(size: 9, weight: .semibold))
                if active {
                    Text(item.label)
                        .font(.system(size: 9, weight: .bold))
                        .fixedSize()
                }
            }
            .foregroundStyle(active ? Color.black : Color.white.opacity(0.6))
            .frame(height: 22)
            .padding(.horizontal, active ? 9 : 7)
            .background(Capsule().fill(active ? accent : Color.white.opacity(0.08)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(item.label)
    }

    private var volumeControl: some View {
        HStack(spacing: 4) {
            Image(systemName: sound.volume < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 12)
            Slider(value: $sound.volume, in: 0...1)
                .controlSize(.mini)
                .tint(accent)
                .frame(width: 52)
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }
}
