//
//  TodoView.swift
//  boringNotch
//
//  Created by Sidharth Sangelia on 11/07/26.
//


import SwiftUI

struct TodoView: View {
    @ObservedObject private var store = TodoStore.shared
    @EnvironmentObject var vm: BoringViewModel
    @State private var showsArchive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header

            if showsArchive {
                archiveList
            } else {
                AddTodoField()

                let visible = store.visible
                if !visible.isEmpty {
                    Divider()
                        .background(Color.white.opacity(0.1))
                        .padding(.vertical, 2)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(visible) { todo in
                                TodoRow(todo: todo)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .scrollIndicators(.never)
                    .onHover { vm.isHoveringTodos = $0 }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(showsArchive ? "Archive" : "Todos")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundColor(Color.white.opacity(0.5))
            Spacer(minLength: 0)
            Button {
                withAnimation(.smooth(duration: 0.2)) { showsArchive.toggle() }
            } label: {
                Image(systemName: showsArchive ? "checklist" : "archivebox")
                    .font(.caption)
                    .foregroundColor(Color.white.opacity(showsArchive ? 0.9 : 0.5))
            }
            .buttonStyle(.plain)
            .help(showsArchive ? Text("Back to the list") : Text("Show archived to-dos"))

            Button {
                TodosWindowController.shared.show()
            } label: {
                Image(systemName: "calendar")
                    .font(.caption)
                    .foregroundColor(Color.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .help(Text("Open the to-dos window with a calendar"))
        }
    }

    @ViewBuilder
    private var archiveList: some View {
        let archived = store.archived
        if archived.isEmpty {
            Text("Checked-off to-dos move here after the delay set in Settings.")
                .font(.caption)
                .foregroundColor(Color.white.opacity(0.4))
                .padding(.top, 4)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(archived) { todo in
                        ArchivedTodoRow(todo: todo)
                    }
                }
            }
            .scrollIndicators(.never)
            .onHover { vm.isHoveringTodos = $0 }
        }
    }
}

/// One archived item: restore it to the list, or delete it for good.
struct ArchivedTodoRow: View {
    let todo: Todo
    @ObservedObject private var store = TodoStore.shared

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.caption)
                .foregroundColor(Color.white.opacity(0.35))
            Text(todo.title)
                .font(.callout)
                .foregroundColor(Color.white.opacity(0.55))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Button { store.restore(todo) } label: {
                Image(systemName: "arrow.uturn.backward.circle")
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(white: 0.6))
            .help(Text("Restore to the list"))
            Button { store.delete(todo) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(white: 0.6))
            .help(Text("Delete"))
        }
        .padding(.vertical, 3)
    }
}

#Preview {
    TodoView()
        .environmentObject(BoringViewModel(camera: CameraModel()))
        .frame(width: 320, height: 150)
        .background(.black)
}
