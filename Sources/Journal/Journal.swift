import AppKit
import SwiftUI

/// A file or folder shown on the home screen.
struct Item: Identifiable, Hashable {
    let url: URL
    let isFolder: Bool
    let created: Date
    let modified: Date
    var id: URL { url }
    var name: String { isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }
}

/// Reference to an open entry. A class, so renaming an open entry doesn't rebuild its editor.
final class EntryRef: Hashable {
    var url: URL
    init(_ url: URL) { self.url = url }
    static func == (a: EntryRef, b: EntryRef) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }
}

enum Route: Hashable {
    case folder(URL)
    case entry(EntryRef)
    case calendar
}

struct SearchHit: Identifiable {
    let url: URL
    let title: String
    let location: String
    let snippet: String
    var id: URL { url }
}

extension Notification.Name {
    static let journalSaveNow = Notification.Name("journalSaveNow")
}

/// App state + everything that touches the disk. Entries are plain .rtf files inside
/// ~/Documents/Journal, and folders are real folders, so Finder and Time Machine see them.
@MainActor
final class Journal: ObservableObject {
    /// ~/Documents/Journal (JOURNAL_ROOT overrides it, for testing).
    nonisolated static let root: URL = ProcessInfo.processInfo.environment["JOURNAL_ROOT"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Journal", isDirectory: true)

    @Published var path: [Route] = []
    @Published var version = 0          // bump to make folder views reload
    @Published var searchText = ""
    @Published var renaming: URL?       // item showing an inline rename field
    @Published var locked: Bool
    @Published var days = DayIndex()     // which days have writing, for the calendar + streak

    @Published var lockEnabled = UserDefaults.standard.object(forKey: "lockEnabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(lockEnabled, forKey: "lockEnabled") }
    }
    @Published var autoLockMinutes = UserDefaults.standard.object(forKey: "autoLockMinutes") as? Int ?? 5 {   // 0 = never
        didSet { UserDefaults.standard.set(autoLockMinutes, forKey: "autoLockMinutes") }
    }

    private let fm = FileManager.default
    private var resignedAt: Date?
    private var observers: [NSObjectProtocol] = []

    init() {
        try? FileManager.default.createDirectory(at: Self.root, withIntermediateDirectories: true)
        locked = UserDefaults.standard.object(forKey: "lockEnabled") as? Bool ?? true

        if let open = ProcessInfo.processInfo.environment["JOURNAL_OPEN"] {   // testing aid
            switch open {
            case ":calendar": path = [.calendar]
            case ":new": newEntry()
            default: path = [.entry(EntryRef(Self.root.appendingPathComponent(open)))]
            }
        }

        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resignedAt = Date() }
        })
        observers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let t = self.resignedAt, self.autoLockMinutes > 0,
                   Date().timeIntervalSince(t) > Double(self.autoLockMinutes) * 60 {
                    self.lock()
                }
                self.resignedAt = nil
                self.version += 1   // pick up changes made in Finder
            }
        })
        let wc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            })
        }
    }

    // MARK: Lock

    func lock() {
        guard lockEnabled, !locked else { return }
        NotificationCenter.default.post(name: .journalSaveNow, object: nil)
        NSApp.keyWindow?.makeFirstResponder(nil)
        locked = true
    }

    // MARK: Navigation

    /// The folder new things get created in: the one on screen, or the open entry's folder.
    var currentFolder: URL {
        switch path.last {
        case .entry(let ref): return ref.url.deletingLastPathComponent()
        case .folder(let url): return url
        case .calendar, nil: return Self.root
        }
    }

    func open(_ item: Item) {
        if item.isFolder { path.append(.folder(item.url)) } else { openEntry(item.url) }
    }

    func openEntry(_ url: URL) {
        if case .entry = path.last { path.removeLast() }
        path.append(.entry(EntryRef(url)))
    }

    func popEntryIfOpen() {
        if case .entry = path.last { path.removeLast() }
    }

    // MARK: Reading

    func contents(of dir: URL) -> [Item] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        let items: [Item] = urls.compactMap { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            let isFolder = v?.isDirectory ?? false
            if !isFolder && url.pathExtension.lowercased() != "rtf" { return nil }
            return Item(url: url, isFolder: isFolder,
                        created: v?.creationDate ?? .distantPast,
                        modified: v?.contentModificationDate ?? .distantPast)
        }
        let folders = items.filter(\.isFolder).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let entries = items.filter { !$0.isFolder }.sorted { $0.created > $1.created }
        return folders + entries
    }

    nonisolated static func search(_ query: String) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty,
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return [] }
        var hits: [SearchHit] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "rtf" {
            let title = url.deletingPathExtension().lastPathComponent
            let text = (try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                documentAttributes: nil))?.string ?? ""
            let inTitle = title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let match = text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
            guard inTitle || match != nil else { continue }

            var snippet = String(text.prefix(120))
            if let m = match {
                let start = text.index(m.lowerBound, offsetBy: -50, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(m.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
                snippet = (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
            }
            snippet = snippet.replacingOccurrences(of: "\n", with: " ")

            let rel = url.deletingLastPathComponent().path.replacingOccurrences(of: root.path, with: "")
            let location = (["Journal"] + rel.split(separator: "/").map(String.init)).joined(separator: " › ")
            hits.append(SearchHit(url: url, title: title, location: location, snippet: snippet))
        }
        return hits
    }

    // MARK: Writing

    private func uniqueURL(in dir: URL, base: String, ext: String?) -> URL {
        func make(_ name: String) -> URL {
            let u = dir.appendingPathComponent(name, isDirectory: ext == nil)
            return ext.map { u.appendingPathExtension($0) } ?? u
        }
        var url = make(base)
        var n = 2
        while fm.fileExists(atPath: url.path) {
            url = make("\(base) (\(n))")
            n += 1
        }
        return url
    }

    static func dateStamp(_ date: Date = Date()) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().year())   // "Dec 12, 2026"
    }

    /// The next entry number: one more than the highest "Entry N" anywhere in the journal.
    private func nextEntryNumber() -> Int {
        var highest = 0
        if let walker = fm.enumerator(at: Self.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in walker where url.pathExtension.lowercased() == "rtf" {
                let name = url.deletingPathExtension().lastPathComponent
                guard name.hasPrefix("Entry ") else { continue }
                let digits = name.dropFirst(6).prefix { $0.isNumber }
                if let n = Int(digits) { highest = max(highest, n) }
            }
        }
        return highest + 1
    }

    /// New entries are named "Entry 001 · Dec 12, 2026" and start as a blank page.
    func newEntry() {
        popEntryIfOpen()
        let name = "Entry " + String(format: "%03d", nextEntryNumber()) + " · " + Self.dateStamp()
        let url = uniqueURL(in: currentFolder, base: name, ext: "rtf")
        let doc = NSAttributedString(string: "", attributes: Style.defaultAttributes)
        if let data = try? doc.data(from: NSRange(location: 0, length: 0),
                                    documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            try? data.write(to: url)
        }
        version += 1
        openEntry(url)
    }

    /// Opens an entry named with today's date if one exists anywhere, otherwise starts one.
    func openToday() {
        let stamp = Self.dateStamp()
        if let walker = fm.enumerator(at: Self.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for case let url as URL in walker where url.pathExtension.lowercased() == "rtf" {
                let name = url.deletingPathExtension().lastPathComponent
                if name == stamp || name.hasSuffix(" · " + stamp) {
                    openEntry(url)
                    return
                }
            }
        }
        newEntry()
    }

    func newFolder() {
        popEntryIfOpen()
        let url = uniqueURL(in: currentFolder, base: "untitled folder", ext: nil)
        try? fm.createDirectory(at: url, withIntermediateDirectories: false)
        version += 1
        renaming = url
    }

    /// Renames a file or folder. Returns the new URL, or nil if the name is taken or invalid.
    @discardableResult
    func rename(_ url: URL, to newName: String) -> URL? {
        let clean = newName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix(".") else { return nil }
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
        var dest = url.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: isFolder)
        if !isFolder { dest.appendPathExtension("rtf") }
        if dest == url { return url }
        // Allow changing only the capitalisation of a name.
        let caseOnly = dest.path.lowercased() == url.path.lowercased()
        guard caseOnly || !fm.fileExists(atPath: dest.path) else { NSSound.beep(); return nil }
        do { try fm.moveItem(at: url, to: dest) } catch { NSSound.beep(); return nil }
        if !isFolder { Self.moveSidecar(from: url, to: dest) }
        version += 1
        return dest
    }

    func trash(_ url: URL) {
        try? fm.trashItem(at: url, resultingItemURL: nil)
        let photos = Self.photosFolder(for: url)
        if fm.fileExists(atPath: photos.path) { try? fm.trashItem(at: photos, resultingItemURL: nil) }
        version += 1
    }

    /// Moves items (dragged inside the journal) into a folder.
    func move(_ urls: [URL], into folder: URL) -> Bool {
        let rootPath = Self.root.standardizedFileURL.path
        var moved = false
        for url in urls {
            let src = url.standardizedFileURL
            // Only move things that already live in the journal, never into themselves.
            guard src.path.hasPrefix(rootPath + "/"),
                  !folder.standardizedFileURL.path.hasPrefix(src.path),
                  src.deletingLastPathComponent() != folder.standardizedFileURL else { continue }
            let isFolder = (try? src.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            let name = isFolder ? src.lastPathComponent : src.deletingPathExtension().lastPathComponent
            let dest = uniqueURL(in: folder, base: name, ext: isFolder ? nil : src.pathExtension)
            if (try? fm.moveItem(at: src, to: dest)) != nil {
                moved = true
                if !isFolder { Self.moveSidecar(from: src, to: dest) }
            }
        }
        if moved { version += 1 }
        return moved
    }

    /// An entry's photos live in a hidden folder beside it: ".Entry 008 · Dec 12, 2026.photos".
    nonisolated static func photosFolder(for entry: URL) -> URL {
        entry.deletingLastPathComponent()
            .appendingPathComponent("." + entry.deletingPathExtension().lastPathComponent + ".photos", isDirectory: true)
    }

    nonisolated static func moveSidecar(from old: URL, to new: URL) {
        let src = photosFolder(for: old), dst = photosFolder(for: new)
        guard src != dst, FileManager.default.fileExists(atPath: src.path) else { return }
        try? FileManager.default.moveItem(at: src, to: dst)
    }

    static func save(_ text: NSAttributedString, to url: URL) {
        guard let data = try? text.data(from: NSRange(location: 0, length: text.length),
                                        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        else { return }
        let fm = FileManager.default
        // Write to a temp file, then swap it in: safe against crashes and keeps the file's creation date.
        if let tmpDir = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true) {
            let tmp = tmpDir.appendingPathComponent(url.lastPathComponent)
            if (try? data.write(to: tmp)) != nil, (try? fm.replaceItemAt(url, withItemAt: tmp)) != nil {
                try? fm.removeItem(at: tmpDir)
                return
            }
            try? fm.removeItem(at: tmpDir)
        }
        try? data.write(to: url, options: .atomic)
    }
}
