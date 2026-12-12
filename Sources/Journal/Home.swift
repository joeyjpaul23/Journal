import AppKit
import SwiftUI

/// Finder-style grid of folders and entries.
struct FolderView: View {
    @EnvironmentObject private var journal: Journal
    let folder: URL
    @State private var items: [Item] = []
    @State private var selection: URL?

    private var isRoot: Bool { folder == Journal.root }

    var body: some View {
        Group {
            if !journal.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                SearchResultsView()
            } else if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 116, maximum: 140), spacing: 12)], spacing: 22) {
                        ForEach(items) { item in
                            ItemCell(item: item, selected: selection == item.url, select: { selection = item.url })
                        }
                    }
                    .padding(28)
                }
                .contentShape(Rectangle())
                .onTapGesture { selection = nil }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .safeAreaInset(edge: .bottom, spacing: 0) { PathBar(folder: folder) }
        .navigationTitle(isRoot ? "Journal" : folder.lastPathComponent)
        .searchable(text: $journal.searchText, placement: .toolbar, prompt: "Search all entries")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { journal.showCalendar() } label: { Label("Calendar", systemImage: "calendar") }
                    .help("Calendar and writing streak  ⌘K")
                Button { journal.openToday() } label: { Label("Today", systemImage: "sun.max") }
                    .help("Open today's entry  ⌘T")
                Button { journal.newFolder() } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .help("New folder  ⇧⌘N")
                Button { journal.newEntry() } label: { Label("New Entry", systemImage: "square.and.pencil") }
                    .help("New entry  ⌘N")
                Button {
                    if let s = selection { journal.trash(s); selection = nil }
                } label: { Label("Move to Trash", systemImage: "trash") }
                    .help("Move selected item to the Trash  ⌘⌫")
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(selection == nil || !journal.searchText.isEmpty)
            }
        }
        .onAppear(perform: reload)
        .onChange(of: journal.version) { reload() }
    }

    private func reload() {
        items = journal.contents(of: folder)
        journal.refreshDays()
        if let s = selection, !items.contains(where: { $0.url == s }) { selection = nil }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: isRoot ? "book.closed" : "folder")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.tertiary)
            Text(isRoot ? "A blank journal." : "This folder is empty.")
                .font(Style.ui(17))
            Text("Press ⌘N to start writing.")
                .font(Style.ui(13))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Grid cell

struct ItemCell: View {
    @EnvironmentObject private var journal: Journal
    let item: Item
    let selected: Bool
    let select: () -> Void
    @State private var dropTargeted = false
    @State private var draft = ""
    @FocusState private var renameFocused: Bool

    private var isRenaming: Bool { journal.renaming == item.url }

    var body: some View {
        VStack(spacing: 6) {
            icon
                .frame(width: 76, height: 66)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(selected || dropTargeted ? 0.08 : 0))
                )

            if isRenaming {
                TextField("", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(Style.ui(12))
                    .multilineTextAlignment(.center)
                    .focused($renameFocused)
                    .onAppear { draft = item.name; renameFocused = true }
                    .onSubmit(commitRename)
                    .onExitCommand { journal.renaming = nil }
                    .onChange(of: renameFocused) { _, f in if !f && isRenaming { commitRename() } }
            } else {
                Text(item.name)
                    .font(Style.ui(12))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(RoundedRectangle(cornerRadius: 4).fill(selected ? Color.accentColor : .clear))
                if !item.isFolder {
                    Text(item.modified.formatted(.relative(presentation: .named)))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 124)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { journal.open(item) }
        .simultaneousGesture(TapGesture().onEnded(select))
        .draggable(item.url) { icon.frame(width: 60, height: 60) }
        .modifier(FolderDrop(item: item, targeted: $dropTargeted))
        .contextMenu {
            Button("Open") { journal.open(item) }
            Button("Rename") { journal.renaming = item.url }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Divider()
            Button("Move to Trash", role: .destructive) { journal.trash(item.url) }
        }
    }

    @ViewBuilder private var icon: some View {
        if item.isFolder {
            Image(systemName: "folder.fill")
                .font(.system(size: 54))
                .foregroundStyle(Color(red: 0.42, green: 0.66, blue: 0.91))
        } else {
            PageIcon()
        }
    }

    private func commitRename() {
        let url = item.url
        journal.renaming = nil
        journal.rename(url, to: draft)
    }
}

/// Lets folders accept items dragged onto them.
private struct FolderDrop: ViewModifier {
    @EnvironmentObject private var journal: Journal
    let item: Item
    @Binding var targeted: Bool

    func body(content: Content) -> some View {
        if item.isFolder {
            content.dropDestination(for: URL.self) { urls, _ in
                journal.move(urls, into: item.url)
            } isTargeted: { targeted = $0 }
        } else {
            content
        }
    }
}

/// A little sheet of typed paper.
struct PageIcon: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.black.opacity(0.12), lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 4) {
                ForEach([30.0, 34, 26, 32, 20], id: \.self) { w in
                    Capsule().fill(Color.black.opacity(0.28)).frame(width: w, height: 2)
                }
            }
            .padding(.top, 9)
            .padding(.leading, 7)
        }
        .frame(width: 46, height: 58)
    }
}

// MARK: - Path bar

/// Finder-style "Journal › Travel › Paris" bar; click a segment to jump there.
struct PathBar: View {
    @EnvironmentObject private var journal: Journal
    let folder: URL

    private var segments: [URL] {
        var urls: [URL] = []
        var u = folder.standardizedFileURL
        let root = Journal.root.standardizedFileURL
        while u.path.hasPrefix(root.path) {
            urls.insert(u, at: 0)
            if u == root { break }
            u = u.deletingLastPathComponent()
        }
        return urls
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 4) {
                ForEach(Array(segments.enumerated()), id: \.offset) { i, url in
                    if i > 0 { Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary) }
                    Button { jump(to: url) } label: {
                        Label(i == 0 ? "Journal" : url.lastPathComponent,
                              systemImage: i == 0 ? "book.closed.fill" : "folder.fill")
                            .font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                StreakBadge()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(Color.white)
    }

    private func jump(to url: URL) {
        if url.standardizedFileURL == Journal.root.standardizedFileURL { journal.path = []; return }
        if let i = journal.path.lastIndex(where: { if case .folder(let u) = $0 { return u.standardizedFileURL == url.standardizedFileURL }; return false }) {
            journal.path = Array(journal.path.prefix(through: i))
        }
    }
}

// MARK: - Search

struct SearchResultsView: View {
    @EnvironmentObject private var journal: Journal
    @State private var hits: [SearchHit] = []
    @State private var searching = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !searching && hits.isEmpty {
                    Text("No entries mention “\(journal.searchText)”.")
                        .font(Style.ui(14))
                        .foregroundStyle(.secondary)
                        .padding(28)
                }
                ForEach(hits) { hit in
                    Button { journal.openEntry(hit.url) } label: {
                        HStack(alignment: .top, spacing: 14) {
                            PageIcon().scaleEffect(0.6).frame(width: 30, height: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(hit.title).font(Style.ui(14, bold: true))
                                Text(hit.location).font(.system(size: 11)).foregroundStyle(.secondary)
                                Text(hit.snippet).font(Style.ui(12)).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 72)
                }
            }
            .padding(.vertical, 8)
        }
        .task(id: journal.searchText) {
            searching = true
            try? await Task.sleep(for: .milliseconds(200))   // wait for typing to pause
            guard !Task.isCancelled else { return }
            let q = journal.searchText
            let found = await Task.detached { Journal.search(q) }.value
            guard !Task.isCancelled else { return }
            hits = found
            searching = false
        }
    }
}
