import SwiftUI

/// Which days have writing on them. A day counts if an entry was started or last edited that day.
struct DayIndex {
    var entries: [Date: [URL]] = [:]    // keyed by start of day

    var current: Int { Self.streak(endingAt: Date(), in: entries) }
    var longest: Int {
        let cal = Calendar.current
        var best = 0, run = 0
        var previous: Date?
        for day in entries.keys.sorted() {
            if let p = previous, cal.date(byAdding: .day, value: 1, to: p) == day { run += 1 } else { run = 1 }
            best = max(best, run)
            previous = day
        }
        return best
    }

    /// Consecutive days up to today. Today not written yet doesn't break the streak until it's over.
    static func streak(endingAt now: Date, in entries: [Date: [URL]]) -> Int {
        let cal = Calendar.current
        var day = cal.startOfDay(for: now)
        if entries[day] == nil { day = cal.date(byAdding: .day, value: -1, to: day)! }
        var n = 0
        while entries[day] != nil {
            n += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return n
    }

    static func build(root: URL) -> DayIndex {
        let cal = Calendar.current
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey]
        var index = DayIndex()
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                          options: [.skipsHiddenFiles]) else { return index }
        for case let url as URL in walker where url.pathExtension.lowercased() == "rtf" {
            let v = try? url.resourceValues(forKeys: keys)
            let days = Set([v?.creationDate, v?.contentModificationDate].compactMap { $0 }.map { cal.startOfDay(for: $0) })
            for d in days { index.entries[d, default: []].append(url) }
        }
        return index
    }
}

extension Journal {
    func refreshDays() {
        Task {
            let index = await Task.detached { DayIndex.build(root: Journal.root) }.value
            days = index
        }
    }

    func showCalendar() {
        if case .calendar = path.last { return }
        popEntryIfOpen()
        path.append(.calendar)
    }
}

// MARK: - Streak badge (home screen path bar)

struct StreakBadge: View {
    @EnvironmentObject private var journal: Journal

    var body: some View {
        let n = journal.days.current
        Button { journal.showCalendar() } label: {
            HStack(spacing: 4) {
                Image(systemName: n > 0 ? "flame.fill" : "flame")
                    .foregroundStyle(n > 0 ? Color(nsColor: Style.colors[3].color) : .secondary)
                Text(n == 0 ? "No streak yet" : "\(n)-day streak")
            }
            .font(Style.ui(11))
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("Open the calendar  ⌘K")
    }
}

// MARK: - Calendar screen

struct CalendarView: View {
    @EnvironmentObject private var journal: Journal
    @State private var month = Calendar.current.dateInterval(of: .month, for: Date())!.start
    @State private var selected: Date? = Calendar.current.startOfDay(for: Date())

    private let cal = Calendar.current
    private let ink = Color(nsColor: Style.colors[0].color)

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                stats
                monthGrid
                dayDetail
            }
            .frame(maxWidth: 560)
            .padding(.vertical, 32)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
        }
        .background(Color.white)
        .navigationTitle("Calendar")
        .onAppear { journal.refreshDays() }
    }

    // Streak numbers.
    private var stats: some View {
        HStack(spacing: 0) {
            stat("\(journal.days.current)", "day streak", flame: true)
            Divider().frame(height: 44)
            stat("\(journal.days.longest)", "longest streak")
            Divider().frame(height: 44)
            stat("\(journal.days.entries.count)", journal.days.entries.count == 1 ? "day written" : "days written")
        }
        .padding(.vertical, 14)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.black.opacity(0.1)))
    }

    private func stat(_ value: String, _ label: String, flame: Bool = false) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if flame && journal.days.current > 0 {
                    Image(systemName: "flame.fill").foregroundStyle(Color(nsColor: Style.colors[3].color))
                }
                Text(value).font(Style.ui(28, bold: true))
            }
            Text(label).font(Style.ui(12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // Month grid.
    private var monthGrid: some View {
        VStack(spacing: 14) {
            HStack {
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(Style.ui(18, bold: true))
                    .onTapGesture(count: 2) { month = cal.dateInterval(of: .month, for: Date())!.start }
                    .help("Double-click to jump to this month")
                Spacer()
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .buttonStyle(.plain)
            .font(.system(size: 14, weight: .medium))

            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(weekdaySymbols, id: \.self) { s in
                    Text(s).font(Style.ui(11)).foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    if let day { dayCell(day) } else { Color.clear.frame(height: 44) }
                }
            }
        }
    }

    private func dayCell(_ day: Date) -> some View {
        let written = journal.days.entries[day] != nil
        let isToday = cal.isDateInToday(day)
        let isSelected = selected == day
        let future = day > Date()
        return Button { selected = day } label: {
            Text("\(cal.component(.day, from: day))")
                .font(Style.ui(14, bold: written))
                .foregroundStyle(written ? Color.white : future ? Color.secondary.opacity(0.5) : ink)
                .frame(width: 40, height: 40)
                .background(Circle().fill(written ? ink : .clear))
                .overlay(Circle().stroke(isToday ? Color(nsColor: Style.colors[2].color) : .clear, lineWidth: 2))
                .overlay(Circle().stroke(isSelected ? Color.black.opacity(0.25) : .clear, lineWidth: 1).padding(-4))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(future)
    }

    // Entries for the selected day.
    @ViewBuilder private var dayDetail: some View {
        if let day = selected {
            let urls = (journal.days.entries[day] ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
            VStack(alignment: .leading, spacing: 10) {
                Text(day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                    .font(Style.ui(14, bold: true))
                if urls.isEmpty {
                    if cal.isDateInToday(day) {
                        Button("Start today's entry") { journal.openToday() }
                            .font(Style.ui(13))
                    } else {
                        Text("Nothing written this day.").font(Style.ui(13)).foregroundStyle(.secondary)
                    }
                }
                ForEach(urls, id: \.self) { url in
                    Button { journal.openEntry(url) } label: {
                        HStack(spacing: 12) {
                            PageIcon().scaleEffect(0.5).frame(width: 24, height: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.deletingPathExtension().lastPathComponent).font(Style.ui(13, bold: true))
                                Text(folderPath(of: url)).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Helpers

    private var weekdaySymbols: [String] {
        let s = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(s[first...] + s[..<first]).enumerated().map { "\($0.element)\(String(repeating: "\u{200B}", count: $0.offset))" }
    }

    /// The month's days, padded with blanks so the 1st lands on the right weekday.
    private var cells: [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let days = range.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: month) }
        return Array(repeating: nil, count: lead) + days
    }

    private func shiftMonth(_ n: Int) {
        month = cal.date(byAdding: .month, value: n, to: month)!
    }

    private func folderPath(of url: URL) -> String {
        let rel = url.deletingLastPathComponent().path.replacingOccurrences(of: Journal.root.path, with: "")
        return (["Journal"] + rel.split(separator: "/").map(String.init)).joined(separator: " › ")
    }
}
