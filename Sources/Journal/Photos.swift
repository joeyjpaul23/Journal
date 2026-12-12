import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Saved beside each entry as layout.json in its photos folder.
struct PhotoLayout: Codable {
    struct Photo: Codable {
        var file: String
        var y: CGFloat          // distance from the top of the page
        var aspect: CGFloat     // height / width
    }
    var split: CGFloat = 0.62   // share of the page width the text gets
    var photos: [Photo] = []
}

/// The page: text on the left, and once there are photos, a right-hand photo column
/// separated by a margin you can drag.
final class PageTextView: NSTextView {
    var entryURL: () -> URL = { URL(fileURLWithPath: "/") }
    private(set) var layout = PhotoLayout()
    private var photoViews: [PhotoView] = []
    private let handle = MarginHandle()

    static let gutter: CGFloat = 36
    static let topInset: CGFloat = 44
    static let splitRange: ClosedRange<CGFloat> = 0.35...0.82

    private var folder: URL { Journal.photosFolder(for: entryURL()) }
    private var hasPhotos: Bool { !layout.photos.isEmpty }

    // MARK: Geometry

    private struct Geometry { var left, page, textWidth, photoX, photoWidth: CGFloat }

    private var geometry: Geometry {
        let width = bounds.width
        let page = max(200, min(width - 96, hasPhotos ? 1000 : Style.pageWidth))
        let left = max(48, (width - page) / 2)
        let text = hasPhotos ? (page * layout.split).rounded() : page
        let photoX = left + text + Self.gutter
        return Geometry(left: left, page: page, textWidth: text, photoX: photoX, photoWidth: max(40, left + page - photoX))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        relayout()
    }

    /// Positions the text column, the margin handle and every photo.
    func relayout() {
        let g = geometry
        if abs(textContainerInset.width - g.left) > 0.5 || textContainerInset.height != Self.topInset {
            textContainerInset = NSSize(width: g.left, height: Self.topInset)
        }
        if let c = textContainer, abs(c.containerSize.width - g.textWidth) > 0.5 {
            c.containerSize = NSSize(width: g.textWidth, height: .greatestFiniteMagnitude)
        }

        var bottom: CGFloat = 0
        for (view, photo) in zip(photoViews, layout.photos) {
            view.frame = NSRect(x: g.photoX, y: photo.y, width: g.photoWidth, height: (g.photoWidth * photo.aspect).rounded())
            bottom = max(bottom, view.frame.maxY)
        }

        handle.isHidden = !hasPhotos
        handle.frame = NSRect(x: g.left + g.textWidth + Self.gutter / 2 - 6, y: 0, width: 12, height: bounds.height)

        // Make the page tall enough to scroll to the lowest photo.
        let visible = enclosingScrollView?.contentSize.height ?? 0
        let needed = max(visible, bottom + 80)
        if abs(minSize.height - needed) > 1 {
            minSize.height = needed
            sizeToFit()
        }
    }

    // MARK: Loading & saving

    func loadPhotos() {
        let url = folder.appendingPathComponent("layout.json")
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(PhotoLayout.self, from: data) {
            layout = saved
        }
        layout.photos.removeAll { !FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.file).path) }
        addSubview(handle)
        handle.onDrag = { [weak self] x in self?.dragMargin(to: x) }
        handle.onEnd = { [weak self] in self?.saveLayout() }
        rebuildPhotoViews()
    }

    private func saveLayout() {
        let fm = FileManager.default
        if layout.photos.isEmpty {
            try? fm.removeItem(at: folder)
            return
        }
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(layout) {
            try? data.write(to: folder.appendingPathComponent("layout.json"), options: .atomic)
        }
    }

    private func rebuildPhotoViews() {
        photoViews.forEach { $0.removeFromSuperview() }
        photoViews = layout.photos.enumerated().map { i, photo in
            let v = PhotoView(url: folder.appendingPathComponent(photo.file))
            v.onMove = { [weak self] dy in self?.movePhoto(i, by: dy) }
            v.onEnd = { [weak self] in self?.saveLayout() }
            v.onRemove = { [weak self] in self?.removePhoto(i) }
            addSubview(v)
            return v
        }
        relayout()
    }

    // MARK: Editing photos

    private func dragMargin(to x: CGFloat) {
        let g = geometry
        let split = ((x - Self.gutter / 2 - g.left) / g.page).clamped(to: Self.splitRange)
        guard abs(split - layout.split) > 0.001 else { return }
        layout.split = split
        relayout()
    }

    private func movePhoto(_ i: Int, by dy: CGFloat) {
        guard layout.photos.indices.contains(i) else { return }
        layout.photos[i].y = max(Self.topInset, layout.photos[i].y + dy)
        relayout()
    }

    private func removePhoto(_ i: Int) {
        guard layout.photos.indices.contains(i) else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(layout.photos[i].file))
        layout.photos.remove(at: i)
        saveLayout()
        rebuildPhotoViews()
    }

    func choosePhotos() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.message = "Choose photos to add beside your writing"
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            self.insert(images: panel.urls.compactMap { try? Data(contentsOf: $0) })
        }
    }

    /// Adds photos to the right column, level with the line the cursor is on.
    func insert(images: [Data]) {
        guard !images.isEmpty else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let firstPhoto = !hasPhotos
        var added: [PhotoLayout.Photo] = []
        for data in images {
            guard let (file, aspect) = Self.storeImage(data, in: folder) else { continue }
            added.append(.init(file: file, y: 0, aspect: aspect))
        }
        guard !added.isEmpty else { NSSound.beep(); return }

        if firstPhoto {   // the split appears now, so let the text reflow before measuring the cursor
            layout.photos = [added[0]]
            relayout()
            layoutManager?.ensureLayout(for: textContainer!)
            layout.photos = []
        }
        var y = cursorY()
        let width = geometry.photoWidth
        for var photo in added {
            // Don't cover a photo that's already there: go below it.
            var moved = true
            while moved {
                moved = false
                for p in layout.photos where y < p.y + width * p.aspect + 16 && y + width * photo.aspect + 16 > p.y {
                    y = p.y + width * p.aspect + 16
                    moved = true
                }
            }
            photo.y = y
            layout.photos.append(photo)
            y += width * photo.aspect + 16
        }
        saveLayout()
        rebuildPhotoViews()
        scrollToVisible(photoViews.last?.frame ?? .zero)
    }

    private func cursorY() -> CGFloat {
        guard let window else { return Self.topInset }
        let screenRect = firstRect(forCharacterRange: selectedRange(), actualRange: nil)
        let rect = convert(window.convertFromScreen(screenRect), from: nil)
        return max(Self.topInset, rect.minY.isFinite ? rect.minY : Self.topInset)
    }

    /// Saves a downsized JPEG copy (longest side 2000px, rotated upright) and returns its name and shape.
    static func storeImage(_ data: Data, in folder: URL) -> (String, CGFloat)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 2000,
              ] as CFDictionary),
              image.width > 0
        else { return nil }
        let name = UUID().uuidString.prefix(8) + ".jpg"
        let url = folder.appendingPathComponent(String(name))
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (String(name), CGFloat(image.height) / CGFloat(image.width))
    }

    // MARK: Drag & drop and paste

    private static func imageData(from pb: NSPasteboard) -> [Data] {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]) as? [URL]) ?? []
        if !urls.isEmpty { return urls.compactMap { try? Data(contentsOf: $0) } }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg"), NSPasteboard.PasteboardType("public.heic")] {
            if let d = pb.data(forType: type) { return [d] }
        }
        return []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.imageData(from: sender.draggingPasteboard).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.imageData(from: sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let images = Self.imageData(from: sender.draggingPasteboard)
        guard !images.isEmpty else { return super.performDragOperation(sender) }
        // Put the cursor where the photos were dropped so they land at that height.
        let point = convert(sender.draggingLocation, from: nil)
        let index = characterIndexForInsertion(at: point)
        setSelectedRange(NSRange(location: index, length: 0))
        insert(images: images)
        return true
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let hasText = pb.string(forType: .string) != nil || pb.data(forType: .rtf) != nil
        let images = hasText ? [] : Self.imageData(from: pb)
        if images.isEmpty { super.paste(sender) } else { insert(images: images) }
    }
}

// MARK: - Photo view

final class PhotoView: NSView {
    let url: URL
    var onMove: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    var onRemove: (() -> Void)?
    private let image: NSImage?
    private var lastY: CGFloat = 0
    private var hovering = false { didSet { needsDisplay = true } }

    init(url: URL) {
        self.url = url
        image = NSImage(contentsOf: url)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 3
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        toolTip = "Drag to move · double-click to open · right-click to remove"
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        image?.draw(in: bounds)
        if hovering {
            NSColor.black.withAlphaComponent(0.25).setStroke()
            NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5)).stroke()
        }
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { NSWorkspace.shared.open(url); return }
        lastY = superview?.convert(event.locationInWindow, from: nil).y ?? 0
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let sv = superview else { return }
        let y = sv.convert(event.locationInWindow, from: nil).y
        onMove?(y - lastY)
        lastY = y
        sv.autoscroll(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        onEnd?()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open in Preview", action: #selector(openPhoto), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Remove Photo", action: #selector(removePhoto), keyEquivalent: "").target = self
        return menu
    }

    @objc private func openPhoto() { NSWorkspace.shared.open(url) }
    @objc private func removePhoto() { onRemove?() }
}

// MARK: - Margin handle

/// The thin line between the text and the photos. Drag it left or right.
final class MarginHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private var active = false { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(active ? 0.35 : 0.1).setFill()
        NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { active = true }
    override func mouseExited(with event: NSEvent) { active = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func mouseDragged(with event: NSEvent) {
        guard let sv = superview else { return }
        onDrag?(sv.convert(event.locationInWindow, from: nil).x)
    }

    override func mouseUp(with event: NSEvent) { onEnd?() }
}

extension Comparable {
    func clamped(to r: ClosedRange<Self>) -> Self { min(max(self, r.lowerBound), r.upperBound) }
}
