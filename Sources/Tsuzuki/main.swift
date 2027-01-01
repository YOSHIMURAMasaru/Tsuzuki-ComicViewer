import AppKit
import UniformTypeIdentifiers
import ReaderCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    var window: NSWindow!
    let canvas = ComicCanvas(frame: .zero)
    var current: URL?
    var book: ComicBook?
    var position = SpreadPosition()
    var busy = false
    var monitor: Any?
    var presentation = PresentationState()
    var pendingURL: URL?
    let directory = BookDirectory()
    let fileCache = BookFileCache()
    private var displayedCopy: URL?
    private var readAhead: Task<Void, Never>?
    private var readAheadTarget: URL?
    private var randomQueue: [URL] = []
    var randomReading = false
    var separateCover = true
    var coverModeAnchor: Int?

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        setTitle("つづき")
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = canvas
        window.delegate = self
        canvas.navigate = { [weak self] in self?.navigate(forward: $0) }
        canvas.openFile = { [weak self] in self?.open($0) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Allow arrow-key repeat for continuous reading, but never repeat trash operations.
            if event.isARepeat && event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "d" { return nil }
            return event
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        NSApp.activate(ignoringOtherApps: true)
        if let pendingURL { self.pendingURL = nil; open(pendingURL) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func windowDidEnterFullScreen(_ notification: Notification) { canvas.needsDisplay = true }
    func windowDidExitFullScreen(_ notification: Notification) { canvas.needsDisplay = true }
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        if let name = filenames.first {
            let url = URL(fileURLWithPath: name)
            if window == nil { pendingURL = url } else { open(url) }
        }
        sender.reply(toOpenOrPrint: .success)
    }
    func makeMenu() {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            item.submenu = submenu
            main.addItem(item)
            return submenu
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ menu: NSMenu,
                  modifiers: NSEvent.ModifierFlags = .command, hidden: Bool = false) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = self
            entry.keyEquivalentModifierMask = modifiers
            entry.isHidden = hidden
            entry.allowsKeyEquivalentWhenHidden = hidden
            menu.addItem(entry)
        }
        item("つづきを終了", #selector(quit), "q", menu("つづき"))
        let file = menu("ファイル")
        item("ZIP・PDFを開く…", #selector(chooseFile), "o", file)
        item("Finderで表示", #selector(revealInFinder), "r", file)
        item("Finderで表示", #selector(revealInFinder), "r", file, modifiers: [.command, .shift], hidden: true)
        item("次の本を開く", #selector(nextBook), "\u{F702}", file)
        item("前の本を開く", #selector(previousBook), "\u{F703}", file)
        item("表示中の本を片づけて次へ", #selector(trashCurrent), "d", file)
        let view = menu("表示")
        item("全画面を切り替え", #selector(toggleFullscreen), "f", view)
        item("本をランダムに選ぶ", #selector(toggleRandomReading), "s", view)
        item("表紙を1枚で表示", #selector(toggleCoverMode), "c", view)
        item("表紙を1枚で表示", #selector(toggleCoverMode), "c", view, modifiers: [.command, .shift], hidden: true)
        item("ショートカット一覧", #selector(showShortcutHelp), "h", menu("ヘルプ"))
        NSApp.mainMenu = main
    }
    @objc func quit() { NSApp.terminate(nil) }
    @objc func toggleFullscreen() { window.toggleFullScreen(nil) }
    @objc func showShortcutHelp() {
        guard NSApp.modalWindow == nil else { return }
        let alert = NSAlert()
        alert.messageText = "つづきのショートカット"
        alert.informativeText = """
        ⌘O　ZIP・PDFを開く
        ←　次の見開きへ（長押しで連続）
        →　前の見開きへ（長押しで連続）
        ⌘←　次の本の先頭へ
        ⌘→　前の本の最後の見開きへ
        ⌘F　全画面を切り替え
        ⌘R　表示中の本をFinderで選択
        ⌘C　表紙あり／なしを切り替え
        ⌘S　ランダムモードを切り替え
        ⌘D　表示中の本を片づけて次へ（ローカルはゴミ箱、NASは読了フォルダ）
        ⌘H　このヘルプを表示
        ⌘Q　アプリを終了

        縦長画像は自動で縦読みになります。
        スクロール・↑↓・Page Up/Downで上下移動。
        Home/Endで先頭・末尾へ。
        縦読みでは←→で画面送り、端で画像切替。

        ランダム中は次も前も抽選した本を先頭から開きます。
        ⌘⇧R・⌘⇧Cでも操作できます。
        """
        alert.addButton(withTitle: "閉じる")
        alert.runModal()
        window?.makeFirstResponder(canvas)
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(revealInFinder) || menuItem.action == #selector(nextBook) || menuItem.action == #selector(previousBook) {
            return !busy && current != nil
        }
        if menuItem.action == #selector(toggleRandomReading) {
            menuItem.state = randomReading ? .on : .off
            return !busy
        }
        if menuItem.action == #selector(toggleCoverMode) {
            menuItem.state = separateCover ? .on : .off
            return !busy
        }
        return true
    }
    @objc func revealInFinder() {
        guard !busy, let current else { return }
        NSWorkspace.shared.activateFileViewerSelecting([current])
    }
    @objc func toggleRandomReading() {
        guard !busy else { return }
        randomReading.toggle()
        randomQueue.removeAll()
        prepareNextBooks()
        updateTitle()
    }
    @objc func nextBook() { navigateBook(forward: true) }
    @objc func previousBook() { navigateBook(forward: false) }
    @objc func toggleCoverMode() {
        guard !busy else { return }
        guard let book else { separateCover.toggle(); return }
        // Keep the same anchor across repeated toggles; normal navigation resets it.
        let oldPages = position.indices(in: book.layout)
        let anchor = coverModeAnchor ?? oldPages.first ?? 0
        book.setSeparateCover(!separateCover)
        let newPosition = SpreadPosition(containing: anchor, in: book.layout)
        do {
            let images = try newPosition.indices(in: book.layout).map { try book.image(at: $0) }
            separateCover.toggle()
            coverModeAnchor = anchor
            position = newPosition
            if newPosition.indices(in: book.layout) != oldPages { canvas.images = images }
            updateTitle()
        } catch {
            book.setSeparateCover(separateCover)
            showError(error)
        }
    }
    @objc func chooseFile() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "zip")!, .pdf]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }
    func open(_ url: URL, atEnd: Bool = false) {
        guard !busy else { return }
        busy = true
        if readAheadTarget != url { readAhead?.cancel() }
        setTitle("読み込み中 — \(url.lastPathComponent)")
        Task {
            do {
                let readingURL = await fileCache.readingURL(for: url, keeping: displayedCopy.map { [$0] } ?? [])
                let loaded = try await ComicBook.load(readingURL)
                loaded.setSeparateCover(separateCover)
                let newPosition = atEnd ? SpreadPosition(lastSpreadIn: loaded.layout) : SpreadPosition()
                // Prepare the visible images before replacing the current book, so a failure preserves it.
                let images = try newPosition.indices(in: loaded.layout).map { try loaded.image(at: $0) }
                if randomQueue.first == url {
                    randomQueue.removeFirst()
                } else {
                    randomQueue.removeAll()
                }
                current = url
                displayedCopy = readingURL == url ? nil : readingURL
                book = loaded
                position = newPosition
                coverModeAnchor = nil
                canvas.images = images
                if atEnd { canvas.scrollToEnd() }
                prepareNextBooks()
                updateTitle()
                if presentation.didOpen(isFullScreen: window.styleMask.contains(.fullScreen)) { window.toggleFullScreen(nil) }
            } catch { showError(error) }
            busy = false
            updateTitle()
        }
    }
    private func prepareNextBooks() {
        readAhead?.cancel()
        readAheadTarget = nil
        guard let current else { return }
        readAhead = Task {
            guard let files = try? await directory.siblings(of: current), !Task.isCancelled else { return }
            let nextBooks = ComicArchive.readAhead(after: current, in: files, random: randomReading,
                                                    keeping: randomQueue)
            if randomReading { randomQueue = nextBooks }
            var protectedCopies: Set<URL> = displayedCopy.map { [$0] } ?? []
            for next in nextBooks {
                // Foreground opens can cancel a later copy, or join the copy of their target.
                guard !Task.isCancelled, !busy else { break }
                readAheadTarget = next
                let copy = await fileCache.readingURL(for: next, keeping: protectedCopies)
                guard copy != next else { break }
                protectedCopies.insert(copy)
            }
            if !Task.isCancelled { readAheadTarget = nil }
        }
    }

    private func nextRandomBook(from current: URL, in files: [URL]) -> URL? {
        if let next = randomQueue.first(where: { files.contains($0) }) { return next }
        return ComicArchive.random(excluding: current, in: files)
    }

    func render(_ newPosition: SpreadPosition, atEnd: Bool = false) {
        guard let book else { return }
        do {
            let images = try newPosition.indices(in: book.layout).map { try book.image(at: $0) }
            position = newPosition
            coverModeAnchor = nil
            canvas.images = images
            if atEnd { canvas.scrollToEnd() }
            updateTitle()
        } catch { showError(error) }
    }
    func updateTitle() {
        guard let current, let book else { setTitle("つづき"); return }
        let numbers = position.indices(in: book.layout).map { String($0 + 1) }.joined(separator: "–")
        let mode = separateCover ? "表紙あり" : "表紙なし"
        let vertical = canvas.isVerticalReading ? " · 縦読み" : ""
        let random = randomReading ? " · ランダム" : ""
        setTitle("\(current.lastPathComponent) — \(numbers) / \(book.pageCount) · \(mode)\(vertical)\(random)")
    }
    func setTitle(_ title: String) {
        window?.title = title
        canvas.needsDisplay = true
    }
    func navigate(forward: Bool) {
        guard !busy, let book else { return }
        if canvas.pageVertically(forward: forward) { return }
        var newPosition = position
        if !forward {
            if position.spreadIndex > 0 { newPosition.back(); render(newPosition, atEnd: true); return }
            navigateBook(forward: false)
            return
        }
        if newPosition.advance(in: book.layout) { render(newPosition); return }
        navigateBook(forward: true)
    }
    func navigateBook(forward: Bool) {
        guard !busy, let current else { return }
        busy = true
        Task {
            do {
                let files = try await directory.siblings(of: current)
                busy = false
                let target = randomReading ? (nextRandomBook(from: current, in: files) ?? files.first)
                    : (forward ? ComicArchive.next(after: current, in: files) : ComicArchive.previous(before: current, in: files))
                if let target { open(target, atEnd: !forward && !randomReading) }
                else if randomReading { setTitle("\(current.lastPathComponent) — ほかの漫画がありません") }
                else {
                    let boundary = forward ? "最後" : "最初"
                    setTitle("\(current.lastPathComponent) — \(boundary)の漫画です")
                }
            } catch { busy = false; showError(error) }
        }
    }
    private func chooseFinishedFolder(for book: URL, on volume: URL) throws -> URL? {
        let key = "finishedBookFolder:" + volume.path
        if let saved = UserDefaults.standard.string(forKey: key),
           let folder = try? FinishedBookFolder.validate(URL(fileURLWithPath: saved), for: book) {
            return folder
        }
        let panel = NSOpenPanel()
        panel.title = "NASの読了フォルダを選ぶ"
        panel.message = "この共有にある読了フォルダを選んでください。選択は次回も使います。"
        panel.prompt = "読了フォルダにする"
        panel.directoryURL = book.deletingLastPathComponent()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let selected = panel.url else { return nil }
        let folder = try FinishedBookFolder.validate(selected, for: book)
        UserDefaults.standard.set(folder.path, forKey: key)
        return folder
    }

    @objc func trashCurrent() {
        guard !busy, let current else { return }
        busy = true
        Task {
            do {
                let volume = try await Task.detached { try FinishedBookFolder.networkVolume(of: current) }.value
                let folder: URL?
                if let volume {
                    guard let selected = try chooseFinishedFolder(for: current, on: volume) else {
                        busy = false
                        window?.makeFirstResponder(canvas)
                        return
                    }
                    folder = selected
                } else {
                    folder = nil
                }

                // Resolve the next file before removing the current path from the directory.
                let files = try await directory.siblings(of: current)
                let next = randomReading ? nextRandomBook(from: current, in: files)
                    : ComicArchive.next(after: current, in: files)
                let movedMessage: String
                if let folder {
                    try await Task.detached { try FinishedBookFolder.move(current, to: folder) }.value
                    movedMessage = "本を読了フォルダへ移しました。"
                } else {
                    try FileManager.default.trashItem(at: current, resultingItemURL: nil)
                    movedMessage = "本をゴミ箱へ移しました。"
                }
                readAhead?.cancel()
                randomQueue.removeAll()
                displayedCopy = nil
                directory.invalidate()
                self.current = nil
                book = nil
                position = SpreadPosition()
                coverModeAnchor = nil
                canvas.images = []
                canvas.message = movedMessage + "\n次の漫画はありません。⌘Oで開けます。"
                updateTitle()
                busy = false
                if let next { open(next) }
            } catch { busy = false; showError(error) }
        }
    }
    func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "操作を完了できませんでした"
        alert.informativeText = error.localizedDescription
        alert.runModal()
        window?.makeFirstResponder(canvas)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
