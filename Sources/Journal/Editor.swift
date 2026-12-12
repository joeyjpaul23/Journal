import AppKit
import SwiftUI

// MARK: - Formatting controller

/// Bridges the SwiftUI format bar and the AppKit text view.
@MainActor
final class EditorController: ObservableObject {
    weak var textView: NSTextView?

    @Published var bold = false
    @Published var italic = false
    @Published var underline = false
    @Published var strike = false
    @Published var size = Style.defaultSize
    @Published var color: NSColor? = Style.colors[0].color
    @Published var words = 0
    @Published var typing = false     // used by focus mode to hide the toolbar

    private let fonts = NSFontManager.shared

    /// Reads the formatting at the cursor so the toolbar buttons light up correctly.
    func refresh() {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let sel = tv.selectedRange()
        let attrs = (sel.length == 0 || sel.location >= storage.length)
            ? tv.typingAttributes
            : storage.attributes(at: sel.location, effectiveRange: nil)
        let font = attrs[.font] as? NSFont ?? Style.font()
        let traits = fonts.traits(of: font)
        bold = traits.contains(.boldFontMask)
        italic = traits.contains(.italicFontMask)
        underline = (attrs[.underlineStyle] as? Int ?? 0) != 0
        strike = (attrs[.strikethroughStyle] as? Int ?? 0) != 0
        size = font.pointSize
        color = attrs[.foregroundColor] as? NSColor
    }

    func countWords() {
        guard let s = textView?.string else { return }
        var n = 0
        s.enumerateSubstrings(in: s.startIndex..., options: [.byWords, .substringNotRequired]) { _, _, _, _ in n += 1 }
        words = n
    }

    func toggleBold() {
        let on = !bold
        changeFont { [fonts] in on ? fonts.convert($0, toHaveTrait: .boldFontMask) : fonts.convert($0, toNotHaveTrait: .boldFontMask) }
    }

    func toggleItalic() {
        let on = !italic
        changeFont { [fonts] in on ? fonts.convert($0, toHaveTrait: .italicFontMask) : fonts.convert($0, toNotHaveTrait: .italicFontMask) }
    }

    func setSize(_ size: CGFloat) {
        changeFont { [fonts] in fonts.convert($0, toSize: size) }
    }

    func toggleUnderline() { set(.underlineStyle, underline ? nil : NSUnderlineStyle.single.rawValue) }
    func toggleStrike() { set(.strikethroughStyle, strike ? nil : NSUnderlineStyle.single.rawValue) }
    func setColor(_ c: NSColor) { set(.foregroundColor, c) }

    private func changeFont(_ transform: (NSFont) -> NSFont) {
        apply(
            range: { storage, range in
                storage.enumerateAttribute(.font, in: range) { value, sub, _ in
                    storage.addAttribute(.font, value: transform(value as? NSFont ?? Style.font()), range: sub)
                }
            },
            typing: { $0[.font] = transform($0[.font] as? NSFont ?? Style.font()) }
        )
    }

    private func set(_ key: NSAttributedString.Key, _ value: Any?) {
        apply(
            range: { storage, range in
                if let value { storage.addAttribute(key, value: value, range: range) } else { storage.removeAttribute(key, range: range) }
            },
            typing: { $0[key] = value }
        )
    }

    /// Applies a change to the selected text, or, with nothing selected, to whatever is typed next.
    private func apply(range change: (NSTextStorage, NSRange) -> Void,
                       typing: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let tv = textView, let storage = tv.textStorage else { return }
        let ranges = tv.selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        if ranges.isEmpty {
            var attrs = tv.typingAttributes
            typing(&attrs)
            tv.typingAttributes = attrs
        } else {
            for r in ranges where tv.shouldChangeText(in: r, replacementString: nil) {   // registers undo
                storage.beginEditing()
                change(storage, r)
                storage.endEditing()
            }
            tv.didChangeText()
        }
        tv.window?.makeFirstResponder(tv)
        refresh()
    }
}

// MARK: - Text view

struct RichTextEditor: NSViewRepresentable {
    let ref: EntryRef
    let controller: EditorController

    func makeCoordinator() -> Coordinator { Coordinator(ref: ref, controller: controller) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .white

        let size = scroll.contentSize
        let tv = PageTextView(frame: NSRect(origin: .zero, size: size))
        tv.minSize = NSSize(width: 0, height: size.height)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.containerSize = NSSize(width: size.width, height: .greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = false   // PageTextView sizes the text column itself

        tv.isRichText = true
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.drawsBackground = true
        tv.backgroundColor = .white
        tv.insertionPointColor = Style.colors[0].color
        tv.selectedTextAttributes = [.backgroundColor: NSColor(srgbRed: 1, green: 0.93, blue: 0.62, alpha: 1)]
        tv.typingAttributes = Style.defaultAttributes
        tv.defaultParagraphStyle = Style.paragraph
        tv.delegate = context.coordinator
        scroll.documentView = tv

        if let text = try? NSAttributedString(url: ref.url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil), text.length > 0 {
            tv.textStorage?.setAttributedString(text)
            tv.setSelectedRange(NSRange(location: text.length, length: 0))
        }

        tv.entryURL = { [ref] in ref.url }
        tv.loadPhotos()

        context.coordinator.textView = tv
        controller.textView = tv
        DispatchQueue.main.async {
            tv.window?.makeFirstResponder(tv)
            tv.scrollRangeToVisible(tv.selectedRange())
            controller.refresh()
            controller.countWords()
        }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.save()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let ref: EntryRef
        let controller: EditorController
        weak var textView: NSTextView?
        private var dirty = false
        private var pending: DispatchWorkItem?
        private var observers: [NSObjectProtocol] = []

        init(ref: EntryRef, controller: EditorController) {
            self.ref = ref
            self.controller = controller
            super.init()
            let nc = NotificationCenter.default
            for name in [Notification.Name.journalSaveNow, NSApplication.willTerminateNotification, NSApplication.willResignActiveNotification] {
                observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.save() }
                })
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        func textDidChange(_ notification: Notification) {
            dirty = true
            controller.typing = true
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.save()
                self?.controller.countWords()
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)   // autosave
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            controller.refresh()
        }

        func save() {
            pending?.cancel()
            guard dirty, let storage = textView?.textStorage else { return }
            Journal.save(storage, to: ref.url)
            dirty = false
        }
    }
}

// MARK: - Editor screen

struct EditorView: View {
    @EnvironmentObject private var journal: Journal
    let ref: EntryRef
    @StateObject private var controller = EditorController()
    @AppStorage("focusMode") private var focusMode = false
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    private var hideChrome: Bool { focusMode && controller.typing }

    var body: some View {
        VStack(spacing: 0) {
            FormatBar(controller: controller, focusMode: $focusMode)
                .opacity(hideChrome ? 0 : 1)
            Divider().opacity(hideChrome ? 0 : 1)
            RichTextEditor(ref: ref, controller: controller)
        }
        .animation(.easeInOut(duration: 0.5), value: hideChrome)
        .background(Color.white)
        .onContinuousHover { _ in if controller.typing { controller.typing = false } }
        .toolbar {
            ToolbarItem(placement: .principal) {
                TextField("Title", text: $title)
                    .textFieldStyle(.plain)
                    .font(Style.ui(15, bold: true))
                    .multilineTextAlignment(.center)
                    .frame(minWidth: 180, idealWidth: 280)
                    .focused($titleFocused)
                    .onSubmit(commitTitle)
                    .onChange(of: titleFocused) { _, focused in if !focused { commitTitle() } }
                    .help("Rename this entry")
            }
        }
        .navigationTitle("")
        .onAppear { title = ref.url.deletingPathExtension().lastPathComponent }
        .onDisappear(perform: commitTitle)
    }

    private func commitTitle() {
        let current = ref.url.deletingPathExtension().lastPathComponent
        guard title != current else { return }
        NotificationCenter.default.post(name: .journalSaveNow, object: nil)
        if let newURL = journal.rename(ref.url, to: title) {
            ref.url = newURL
            title = newURL.deletingPathExtension().lastPathComponent
        } else {
            title = current
        }
    }
}

// MARK: - Format bar

struct FormatBar: View {
    @ObservedObject var controller: EditorController
    @Binding var focusMode: Bool

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 2) {
                ForEach(Array(zip(["S", "M", "L"], Style.sizes)), id: \.0) { label, size in
                    BarButton(isOn: abs(controller.size - size) < 0.5, help: "\(label == "S" ? "Small" : label == "M" ? "Medium" : "Large") text") {
                        controller.setSize(size)
                    } label: {
                        Text(label).font(Style.ui(13, bold: true))
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(Style.sizes.firstIndex(of: size)! + 1))), modifiers: .command)
                }
            }

            Divider().frame(height: 18)

            HStack(spacing: 2) {
                BarButton(isOn: controller.bold, help: "Bold  ⌘B", action: controller.toggleBold) {
                    Text("B").font(Style.ui(15, bold: true))
                }.keyboardShortcut("b", modifiers: .command)
                BarButton(isOn: controller.italic, help: "Italic  ⌘I", action: controller.toggleItalic) {
                    Text("I").font(.custom("CourierPrime-Italic", size: 15))
                }.keyboardShortcut("i", modifiers: .command)
                BarButton(isOn: controller.underline, help: "Underline  ⌘U", action: controller.toggleUnderline) {
                    Text("U").font(Style.ui(15)).underline()
                }.keyboardShortcut("u", modifiers: .command)
                BarButton(isOn: controller.strike, help: "Strikethrough  ⇧⌘X", action: controller.toggleStrike) {
                    Text("S").font(Style.ui(15)).strikethrough()
                }.keyboardShortcut("x", modifiers: [.command, .shift])
            }

            Divider().frame(height: 18)

            HStack(spacing: 7) {
                ForEach(Style.colors, id: \.name) { ink in
                    let selected = Style.sameColor(controller.color, ink.color)
                        || (controller.color == nil && ink.name == "Black")
                    Button { controller.setColor(ink.color) } label: {
                        Circle()
                            .fill(Color(nsColor: ink.color))
                            .frame(width: 15, height: 15)
                            .padding(3)
                            .overlay(Circle().stroke(Color.black.opacity(selected ? 0.55 : 0), lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .help(ink.name)
                }
            }

            Divider().frame(height: 18)

            BarButton(isOn: false, help: "Add photos  ⇧⌘P  (or drag / paste them onto the page)") {
                (controller.textView as? PageTextView)?.choosePhotos()
            } label: {
                Image(systemName: "photo.badge.plus").font(.system(size: 13))
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Spacer()

            Text("\(controller.words) \(controller.words == 1 ? "word" : "words")")
                .font(Style.ui(12))
                .foregroundStyle(.secondary)
                .monospacedDigit()

            BarButton(isOn: focusMode, help: "Focus mode: hide this bar while you type  ⇧⌘F") {
                focusMode.toggle()
            } label: {
                Image(systemName: focusMode ? "eye.slash" : "eye").font(.system(size: 13))
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.white)
        .foregroundStyle(Color(nsColor: Style.colors[0].color))
    }
}

struct BarButton<Label: View>: View {
    let isOn: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .frame(width: 28, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(isOn ? 0.12 : hovering ? 0.05 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}
