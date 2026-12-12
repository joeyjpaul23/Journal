import AppKit
import LocalAuthentication
import SwiftUI

@main
struct JournalApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var journal = Journal()

    var body: some Scene {
        Window("Journal", id: "main") {
            RootView()
                .environmentObject(journal)
                .preferredColorScheme(.light)
                .frame(minWidth: 680, minHeight: 460)
        }
        .defaultSize(width: 1000, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Entry") { journal.newEntry() }.keyboardShortcut("n")
                Button("New Folder") { journal.newFolder() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Today's Entry") { journal.openToday() }.keyboardShortcut("t")
                Button("Calendar") { journal.showCalendar() }.keyboardShortcut("k")
                Divider()
                Button("Show Journal in Finder") { NSWorkspace.shared.open(Journal.root) }
            }
            CommandGroup(after: .appSettings) {
                Button("Lock Journal") { journal.lock() }
                    .keyboardShortcut("l", modifiers: [.command, .control])
                    .disabled(!journal.lockEnabled)
            }
        }

        Settings {
            SettingsView().environmentObject(journal).preferredColorScheme(.light)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct RootView: View {
    @EnvironmentObject private var journal: Journal

    var body: some View {
        NavigationStack(path: $journal.path) {
            FolderView(folder: Journal.root)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .folder(let url): FolderView(folder: url)
                    case .entry(let ref): EditorView(ref: ref)
                    case .calendar: CalendarView()
                    }
                }
        }
        .allowsHitTesting(!journal.locked)
        .overlay { if journal.locked { LockView() } }
    }
}

// MARK: - Lock screen

struct LockView: View {
    @EnvironmentObject private var journal: Journal
    @State private var failed = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("Journal").font(Style.ui(26, bold: true))
            Button("Unlock", action: unlock)
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
            if failed {
                Text("Couldn't unlock. Try again.").font(Style.ui(12)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
        .onAppear(perform: unlock)
    }

    private func unlock() {
        let context = LAContext()
        var error: NSError?
        // Touch ID, Apple Watch, or the Mac's login password.
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            journal.locked = false   // this Mac has no password set, so there's nothing to check against
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "open your journal") { ok, _ in
            DispatchQueue.main.async {
                failed = !ok
                if ok { journal.locked = false }
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var journal: Journal

    var body: some View {
        Form {
            Toggle("Require Touch ID or your Mac password to open", isOn: $journal.lockEnabled)
            Picker("Lock automatically after", selection: $journal.autoLockMinutes) {
                Text("1 minute away").tag(1)
                Text("5 minutes away").tag(5)
                Text("15 minutes away").tag(15)
                Text("1 hour away").tag(60)
                Text("Never").tag(0)
            }
            .disabled(!journal.lockEnabled)
            LabeledContent("Entries are saved in") {
                Button(Journal.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                    NSWorkspace.shared.open(Journal.root)
                }
                .buttonStyle(.link)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
