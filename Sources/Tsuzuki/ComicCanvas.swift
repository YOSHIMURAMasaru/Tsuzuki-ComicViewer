import AppKit
import ReaderCore

@MainActor
final class ComicCanvas: NSView {
    var images: [NSImage] = [] { didSet { verticalOffset = 0; needsDisplay = true } }
    private var verticalOffset: CGFloat = 0
    var isVerticalReading: Bool { images.count == 1 && SpreadGeometry.isTallPage(images[0].size) }
    var message = "⌘OでZIP・PDFを開く\n\n← 次へ    → 前へ    ⌘F 全画面    ⌘D 片づける" { didSet { needsDisplay = true } }
    var navigate: ((Bool) -> Void)?
    var openFile: ((URL) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        defer { drawFullscreenHeader() }
        NSColor.black.setFill()
        bounds.fill()
        guard !images.isEmpty else {
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let text = NSAttributedString(string: message, attributes: [.foregroundColor: NSColor.lightGray, .font: NSFont.systemFont(ofSize: 19), .paragraphStyle: style])
            let rect = NSRect(x: 24, y: bounds.midY - 70, width: max(0, bounds.width - 48), height: 140)
            text.draw(in: rect)
            return
        }
        if isVerticalReading {
            let layout = VerticalPageLayout(imageSize: images[0].size, viewport: bounds, offset: verticalOffset)
            verticalOffset = layout.offset
            images[0].draw(in: layout.destinationRect, from: layout.sourceRect, operation: .sourceOver,
                           fraction: 1, respectFlipped: false, hints: nil)
            return
        }
        let frames = SpreadGeometry.frames(for: images.map(\.size), in: bounds)
        for (image, frame) in zip(images, frames) {
            image.draw(in: frame)
        }
    }
    private func drawFullscreenHeader() {
        guard let window, window.styleMask.contains(.fullScreen), !images.isEmpty else { return }
        let font = NSFont.systemFont(ofSize: 11)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        let text = NSAttributedString(string: window.title, attributes: [
            .font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.9), .paragraphStyle: style
        ])
        let width = min(640, bounds.width - 24, ceil(text.size().width) + 16)
        let height = ceil(font.ascender - font.descender + font.leading) + 10
        guard width > 16, bounds.height > height + safeAreaInsets.top + 24 else { return }
        let badge = NSRect(x: bounds.minX + 12, y: bounds.maxY - safeAreaInsets.top - 12 - height,
                           width: width, height: height)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 5, yRadius: 5).fill()
        text.draw(in: badge.insetBy(dx: 8, dy: 5))
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 123 { navigate?(true) }
        else if event.keyCode == 124 { navigate?(false) }
        else if isVerticalReading {
            switch event.keyCode {
            case 126: scrollVertically(by: -80)
            case 125: scrollVertically(by: 80)
            case 116: scrollVertically(by: -bounds.height * 0.9)
            case 121: scrollVertically(by: bounds.height * 0.9)
            case 115: scrollVertically(by: -CGFloat.greatestFiniteMagnitude)
            case 119: scrollVertically(by: CGFloat.greatestFiniteMagnitude)
            default: super.keyDown(with: event)
            }
        }
        else { super.keyDown(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        guard isVerticalReading else { super.scrollWheel(with: event); return }
        scrollVertically(by: -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 40))
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
    private func scrollVertically(by delta: CGFloat) {
        guard isVerticalReading else { return }
        let current = VerticalPageLayout(imageSize: images[0].size, viewport: bounds, offset: verticalOffset)
        let requested = min(max(delta, -current.offset), current.maximumOffset - current.offset) + current.offset
        verticalOffset = VerticalPageLayout(imageSize: images[0].size, viewport: bounds, offset: requested).offset
        needsDisplay = true
    }
    func pageVertically(forward: Bool) -> Bool {
        guard isVerticalReading else { return false }
        let layout = VerticalPageLayout(imageSize: images[0].size, viewport: bounds, offset: verticalOffset)
        guard let nextOffset = layout.offsetAfterPaging(forward: forward) else { return false }
        verticalOffset = nextOffset
        needsDisplay = true
        return true
    }
    func scrollToEnd() { scrollVertically(by: CGFloat.greatestFiniteMagnitude) }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        super.concludeDragOperation(sender)
        // Wait until the drag session ends before activating the app and assigning keyboard focus.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(self)
        }
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL],
              let url = urls.first, ComicArchive.supports(url) else { return false }
        openFile?(url)
        return true
    }
}
