//
//  TodoStore.swift
//  boringNotch
//
//  Created by Sidharth Sangelia on 11/07/26.
//


import Combine
import Defaults
import Foundation
import SwiftUI

@MainActor
final class TodoStore: ObservableObject {
    static let shared = TodoStore()

    /// Every item, archived ones included, in stored order (newest first).
    @Published private(set) var todos: [Todo] = []

    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var archiveTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private init() {
        let fm = FileManager.default
        let support = try? fm.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let dir = (support ?? fm.temporaryDirectory).appendingPathComponent("boringNotch", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("todos.json")
        encoder.outputFormatting = [.prettyPrinted]

        load()

        Defaults.publisher(.todosArchiveDelay, options: [])
            .sink { [weak self] _ in Task { @MainActor in self?.archiveDueItems() } }
            .store(in: &cancellables)
    }

    /// The list shown in the notch: not archived, favourites first.
    var visible: [Todo] { TodoRules.visible(todos) }

    var archived: [Todo] { TodoRules.archived(todos) }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? decoder.decode([Todo].self, from: data) else { return }
        todos = saved
        archiveDueItems()
    }

    func save() {
        guard let data = try? encoder.encode(todos) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func add(_ title: String, dueDate: Date? = nil) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        todos.insert(Todo(title: trimmed, dueDate: dueDate.map { Calendar.current.startOfDay(for: $0) }), at: 0)
        save()
    }

    func toggle(_ todo: Todo) {
        update(todo) { item in
            item.completed.toggle()
            item.completedAt = item.completed ? Date() : nil
        }
        archiveDueItems()
    }

    func edit(_ todo: Todo, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        update(todo) { $0.title = trimmed }
    }

    func toggleFavorite(_ todo: Todo) {
        withAnimation(.smooth(duration: 0.25)) {
            update(todo) { $0.isFavorite.toggle() }
        }
    }

    /// Sets or clears the due day (stored as the start of that local day).
    func setDueDate(_ date: Date?, for todo: Todo) {
        update(todo) { $0.dueDate = date.map { Calendar.current.startOfDay(for: $0) } }
    }

    func delete(_ todo: Todo) {
        todos.removeAll { $0.id == todo.id }
        save()
        scheduleArchiveCheck()
    }

    /// Moves an archived item back to the list, unchecked.
    func restore(_ todo: Todo) {
        update(todo) { item in
            item.archivedAt = nil
            item.completed = false
            item.completedAt = nil
        }
    }

    func clearArchive() {
        todos.removeAll(where: \.isArchived)
        save()
    }

    private func update(_ todo: Todo, _ change: (inout Todo) -> Void) {
        guard let index = todos.firstIndex(where: { $0.id == todo.id }) else { return }
        change(&todos[index])
        save()
    }

    // MARK: - Automatic archive

    private func archiveDueItems() {
        let delay = Defaults[.todosArchiveDelay]
        let updated = TodoRules.archiving(todos, now: Date(), delay: delay)
        if updated != todos {
            withAnimation(.easeOut(duration: 0.25)) { todos = updated }
            save()
        }
        scheduleArchiveCheck()
    }

    /// Sleeps until the next item is due for the archive, so nothing polls while idle.
    private func scheduleArchiveCheck() {
        archiveTask?.cancel()
        guard let next = TodoRules.nextArchiveDate(in: todos, delay: Defaults[.todosArchiveDelay]) else { return }
        archiveTask = Task { [weak self] in
            let wait = max(1, next.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.archiveDueItems()
        }
    }
}

extension TodoArchiveDelay: Defaults.Serializable {}

extension Defaults.Keys {
    /// When checked-off to-dos move to the archive.
    static let todosArchiveDelay = Key<TodoArchiveDelay>("todosArchiveDelay", default: .oneDay)
}
