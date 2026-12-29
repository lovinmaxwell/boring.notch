//
//  ScriptLibrary.swift
//  Notchyard
//
//  Scripts the user puts in ~/Library/Application Scripts/<bundle id>, the one folder a
//  sandboxed app may run scripts from (through NSUserScriptTask). The app can only read
//  that folder; the user adds and removes scripts in Finder.
//

import AppKit
import Combine
import Defaults
import Foundation

enum ScriptKind: String, Equatable {
    case appleScript
    case automator
    case shell

    var title: String {
        switch self {
        case .appleScript: String(localized: "AppleScript", comment: "Script kind")
        case .automator: String(localized: "Automator workflow", comment: "Script kind")
        case .shell: String(localized: "Shell script", comment: "Script kind")
        }
    }

    var symbol: String {
        switch self {
        case .appleScript: "applescript"
        case .automator: "gearshape.2"
        case .shell: "terminal"
        }
    }

    /// The kind NSUserScriptTask will run a file as, or nil when it cannot run it.
    /// Unix scripts must be executable; AppleScript and Automator files are run by the system.
    static func classify(fileName: String, isDirectory: Bool, isExecutable: Bool) -> ScriptKind? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "scpt", "scptd", "applescript": return .appleScript
        case "workflow": return .automator
        default:
            return !isDirectory && isExecutable ? .shell : nil
        }
    }
}

struct ScriptEntry: Identifiable, Equatable {
    /// The file name, unique inside the folder; favourites are stored by it.
    var id: String { fileName }
    let fileName: String
    let url: URL
    let kind: ScriptKind

    /// The file name without its extension.
    var name: String { (fileName as NSString).deletingPathExtension }
}

/// A file found in the scripts folder, before classification (separate for tests).
struct ScriptFileInfo: Equatable {
    let name: String
    let isDirectory: Bool
    let isExecutable: Bool
}

enum ScriptListing {
    /// Runnable scripts among `files`, hidden files skipped, sorted by name.
    static func entries(from files: [ScriptFileInfo], in folder: URL) -> [ScriptEntry] {
        files.compactMap { file -> ScriptEntry? in
            guard !file.name.hasPrefix("."),
                  let kind = ScriptKind.classify(fileName: file.name, isDirectory: file.isDirectory, isExecutable: file.isExecutable)
            else { return nil }
            return ScriptEntry(fileName: file.name, url: folder.appendingPathComponent(file.name, isDirectory: file.isDirectory), kind: kind)
        }
        .sorted { $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending }
    }

    /// Favourites that still exist, in the order the user starred them.
    static func favorites(_ names: [String], in entries: [ScriptEntry]) -> [ScriptEntry] {
        names.compactMap { name in entries.first { $0.fileName == name } }
    }
}

@MainActor
final class ScriptLibrary: ObservableObject {
    static let shared = ScriptLibrary()

    @Published private(set) var entries: [ScriptEntry] = []
    @Published private(set) var folderError: String?

    private var watcher: DispatchSourceFileSystemObject?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        Defaults.publisher(.scriptsEnabled)
            .sink { [weak self] change in
                Task { @MainActor in
                    if change.newValue { self?.startWatching() } else { self?.stopWatching() }
                }
            }
            .store(in: &cancellables)
    }

    /// ~/Library/Application Scripts/<bundle id>. The sandbox may not let the app create it;
    /// then the user creates it in Finder.
    var folderURL: URL? {
        let fm = FileManager.default
        return (try? fm.url(for: .applicationScriptsDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? (try? fm.url(for: .applicationScriptsDirectory, in: .userDomainMask, appropriateFor: nil, create: false))
    }

    var favorites: [ScriptEntry] { ScriptListing.favorites(Defaults[.scriptsFavorites], in: entries) }

    func reload() {
        guard Defaults[.scriptsEnabled], let folder = folderURL else {
            entries = []
            return
        }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isExecutableKey]
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            let files = urls.map { url -> ScriptFileInfo in
                let values = try? url.resourceValues(forKeys: Set(keys))
                return ScriptFileInfo(name: url.lastPathComponent, isDirectory: values?.isDirectory ?? false, isExecutable: values?.isExecutable ?? false)
            }
            entries = ScriptListing.entries(from: files, in: folder)
            folderError = nil
        } catch {
            entries = []
            folderError = String(localized: "The scripts folder can't be read. Create it in Finder if it doesn't exist: \(folder.path)")
        }
    }

    func isFavorite(_ entry: ScriptEntry) -> Bool { Defaults[.scriptsFavorites].contains(entry.fileName) }

    func toggleFavorite(_ entry: ScriptEntry) {
        var names = Defaults[.scriptsFavorites]
        if let index = names.firstIndex(of: entry.fileName) {
            names.remove(at: index)
        } else {
            names.append(entry.fileName)
        }
        Defaults[.scriptsFavorites] = names
        objectWillChange.send()
    }

    func openFolder() {
        guard let folder = folderURL else { return }
        NSWorkspace.shared.open(folder)
    }

    // MARK: - Watching the folder

    private func startWatching() {
        reload()
        guard watcher == nil, let folder = folderURL else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
    }

    private func stopWatching() {
        watcher?.cancel()
        watcher = nil
        entries = []
    }
}

extension Defaults.Keys {
    /// Running the user's scripts from the notch. Off by default.
    static let scriptsEnabled = Key<Bool>("scriptsEnabled", default: false)
    /// File names of the starred scripts, in the order they were starred.
    static let scriptsFavorites = Key<[String]>("scriptsFavorites", default: [])
}
