// Standalone checks: no Xcode or XCTest installation required.
import Foundation
import AppKit
import PDFKit
import ReaderCore

@MainActor
struct ReaderCoreTests {
    func testFinishedBookMovePreservesBothFilesOnCollision() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let read = root.appendingPathComponent("読了", isDirectory: true)
        try FileManager.default.createDirectory(at: read, withIntermediateDirectories: false)
        let book = root.appendingPathComponent("漫画.zip")
        let destination = read.appendingPathComponent(book.lastPathComponent)
        let original = Data([1, 2])
        let existing = Data([3, 4])
        try original.write(to: book)
        try existing.write(to: destination)

        do {
            try FinishedBookFolder.move(book, to: read)
            fail("A duplicate title must not be overwritten")
        } catch {
            expectEqual(try Data(contentsOf: book), original)
            expectEqual(try Data(contentsOf: destination), existing)
        }

        do {
            try FinishedBookFolder.move(book, to: root)
            fail("The book's own folder must not be accepted as the destination")
        } catch FinishedBookFolder.MoveError.sourceFolder {
            expectEqual(try Data(contentsOf: book), original)
        }

        try FileManager.default.removeItem(at: destination)
        try FinishedBookFolder.move(book, to: read)
        expectTrue(!FileManager.default.fileExists(atPath: book.path))
        expectEqual(try Data(contentsOf: destination), original)
    }

    func testReadAheadPlan() {
        let books = (1...5).map { URL(fileURLWithPath: "/fixture/\($0).zip") }
        expectEqual(ComicArchive.readAhead(after: books[0], in: books, random: false),
                    Array(books[1...3]))
        expectEqual(ComicArchive.readAhead(after: books[3], in: books, random: false), [books[4]])
        expectTrue(ComicArchive.readAhead(after: books[4], in: books, random: false).isEmpty)

        let random = ComicArchive.readAhead(after: books[0], in: books, random: true)
        expectEqual(random.count, 3)
        expectEqual(Set(random).count, 3)
        expectTrue(!random.contains(books[0]))
        guard let current = random.first else { return }
        let remaining = Array(random.dropFirst())
        let advanced = ComicArchive.readAhead(after: current, in: books, random: true, keeping: remaining)
        expectEqual(Array(advanced.prefix(remaining.count)), remaining)
        let surviving = books.filter { $0 != remaining.first }
        let updated = ComicArchive.readAhead(after: current, in: surviving, random: true, keeping: remaining)
        expectTrue(updated.allSatisfy { surviving.contains($0) && $0 != current })
        expectTrue(ComicArchive.readAhead(after: current, in: [current], random: true).isEmpty)
    }

    func testDirectoryCacheTracksChanges() async throws {
        let folder = try temporaryDirectory().resolvingSymlinksInPath().standardizedFileURL
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = folder.appendingPathComponent("1.zip")
        let second = folder.appendingPathComponent("2.pdf")
        try Data().write(to: first)
        let cache = BookDirectory()
        expectEqual(try await cache.siblings(of: first).map(\.lastPathComponent), ["1.zip"])
        expectEqual(try await cache.siblings(of: first).map(\.lastPathComponent), ["1.zip"])
        try Data().write(to: second)
        try await waitForFiles(cache, book: first, expected: [first, second])
        let renamed = folder.appendingPathComponent("3.pdf")
        try FileManager.default.moveItem(at: second, to: renamed)
        try await waitForFiles(cache, book: first, expected: [first, renamed])
        try FileManager.default.removeItem(at: renamed)
        try await waitForFiles(cache, book: first, expected: [first])
        try Data().write(to: second)
        cache.invalidate()
        expectEqual(try await cache.siblings(of: first).map(\.lastPathComponent), ["1.zip", "2.pdf"])
        // A burst of writes must converge on one complete, sorted snapshot.
        let added = (10..<42).map { folder.appendingPathComponent("book\($0).zip") }
        for url in added { try Data().write(to: url) }
        try await waitForFiles(cache, book: first, expected: [first, second] + added)
        let other = try temporaryDirectory().resolvingSymlinksInPath().standardizedFileURL
        defer { try? FileManager.default.removeItem(at: other) }
        let third = other.appendingPathComponent("3.zip")
        try Data().write(to: third)
        expectEqual(try await cache.siblings(of: third).map(\.lastPathComponent), ["3.zip"])
        try Data().write(to: folder.appendingPathComponent("4.zip"))
        try await Task.sleep(for: .milliseconds(250))
        expectEqual(try await cache.siblings(of: third).map(\.lastPathComponent), ["3.zip"])
    }
    private func waitForFiles(_ cache: BookDirectory, book: URL, expected: [URL]) async throws {
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(25))
            if try await cache.siblings(of: book).map(\.lastPathComponent) == expected.map(\.lastPathComponent) { return }
        }
        fail("Directory notification did not refresh the snapshot")
    }
    func testRandomBooksWithoutHistory() {
        let a = URL(fileURLWithPath: "/books/a.zip")
        let b = URL(fileURLWithPath: "/books/b.pdf")
        let c = URL(fileURLWithPath: "/books/c.zip")
        expectNil(ComicArchive.random(excluding: a, in: []))
        expectNil(ComicArchive.random(excluding: a, in: [a]))
        let alias = URL(fileURLWithPath: "/books/sub/../a.zip")
        expectNil(ComicArchive.random(excluding: alias, in: [a]))
        var current = a
        // Two books can alternate indefinitely, including books already visited.
        for _ in 0..<12 {
            let expected = current == a ? b : a
            expectEqual(ComicArchive.random(excluding: current, in: [a, b]), expected)
            current = expected
        }
        for _ in 0..<32 {
            let selected = ComicArchive.random(excluding: a, in: [a, b, c])
            expectTrue(selected == b || selected == c)
        }
        // The current file need not still appear in the directory (e.g. after deletion).
        expectEqual(ComicArchive.random(excluding: a, in: [b]), b)
    }
    func testVerticalPageStepsAndPhoneWidth() {
        let size = CGSize(width: 1000, height: 10000)
        let viewport = CGRect(x: 10, y: 20, width: 1000, height: 800)
        let top = VerticalPageLayout(imageSize: size, viewport: viewport, offset: 0)
        expectEqual(top.destinationRect, CGRect(x: 290, y: 20, width: 440, height: 800))
        expectEqual(top.maximumOffset, 3600)
        expectEqual(top.offsetAfterPaging(forward: true), 720)
        expectNil(top.offsetAfterPaging(forward: false))
        var offset: CGFloat = 0
        for expected: CGFloat in [720, 1440, 2160, 2880, 3600] {
            let layout = VerticalPageLayout(imageSize: size, viewport: viewport, offset: offset)
            offset = layout.offsetAfterPaging(forward: true)!
            expectEqual(offset, expected)
        }
        let bottom = VerticalPageLayout(imageSize: size, viewport: viewport, offset: offset)
        expectEqual(bottom.sourceRect.minY, 0)
        expectNil(bottom.offsetAfterPaging(forward: true))
        for expected: CGFloat in [2880, 2160, 1440, 720, 0] {
            offset = VerticalPageLayout(imageSize: size, viewport: viewport, offset: offset).offsetAfterPaging(forward: false)!
            expectEqual(offset, expected)
        }
        expectNil(VerticalPageLayout(imageSize: size, viewport: viewport, offset: offset).offsetAfterPaging(forward: false))
        let almostBottom = VerticalPageLayout(imageSize: size, viewport: viewport, offset: 3599)
        expectEqual(almostBottom.offsetAfterPaging(forward: true), 3600)
        let fits = VerticalPageLayout(imageSize: CGSize(width: 100, height: 300),
                                      viewport: CGRect(x: 0, y: 0, width: 200, height: 800), offset: 0)
        expectEqual(fits.destinationRect.width, 200)
        expectEqual(fits.maximumOffset, 0)
        expectNil(fits.offsetAfterPaging(forward: true))
        expectNil(fits.offsetAfterPaging(forward: false))
    }
    func testTallPDFVisibleSliceRendering() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("tall.pdf")
        try makePDF(url, sizes: [CGSize(width: 200, height: 1200), CGSize(width: 1200, height: 200)])
        let document = PDFDocument(url: url)!
        document.page(at: 0)!.setBounds(CGRect(x: 0, y: 100, width: 200, height: 1000), for: .cropBox)
        document.page(at: 1)!.setBounds(CGRect(x: 100, y: 0, width: 1000, height: 200), for: .cropBox)
        document.page(at: 1)!.rotation = 90
        expectTrue(document.write(to: url))
        let book = try await ComicBook.load(url)
        expectEqual(book.layout.spreads, [[0], [1]])
        for index in 0..<2 {
            let image = try book.image(at: index)
            expectEqual(image.size, CGSize(width: 200, height: 1000))
            for offset: CGFloat in [0, 300, 600] {
                let layout = VerticalPageLayout(imageSize: image.size, viewport: CGRect(x: 0, y: 0, width: 200, height: 400), offset: offset)
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 400,
                                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                              isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                image.draw(in: layout.destinationRect, from: layout.sourceRect, operation: .sourceOver,
                           fraction: 1, respectFlipped: false, hints: nil)
                NSGraphicsContext.restoreGraphicsState()
                try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/vertical-slice-\(index)-\(Int(offset)).png"))
                // The crop removed the original top/bottom white margins and blue marker.
                // Allow device-red color conversion while still rejecting white margins and blue content.
                for y in [5, 200, 395] {
                    let color = bitmap.colorAt(x: 100, y: y)!.usingColorSpace(.deviceRGB)!
                    if !(color.redComponent > 0.9 && color.greenComponent < 0.3 && color.blueComponent < 0.1) {
                        fail("Incorrect PDF slice: page=\(index), offset=\(offset), y=\(y), color=\(color)")
                    }
                }
            }
        }
    }
    func testAutomaticVerticalReadingAndScrollGeometry() {
        expectTrue(SpreadGeometry.isTallPage(CGSize(width: 1000, height: 3000)))
        expectFalse(SpreadGeometry.isTallPage(CGSize(width: 1000, height: 2999)))
        expectFalse(SpreadGeometry.isTallPage(.zero))
        expectFalse(SpreadGeometry.isTallPage(CGSize(width: 1000, height: CGFloat.infinity)))
        let viewport = CGRect(x: 10, y: 20, width: 400, height: 800)
        let size = CGSize(width: 1000, height: 10000)
        let top = VerticalPageLayout(imageSize: size, viewport: viewport, offset: 0)
        expectEqual(top.maximumOffset, 3200)
        expectEqual(top.destinationRect, viewport)
        expectEqual(top.sourceRect, CGRect(x: 0, y: 8000, width: 1000, height: 2000))
        let middle = VerticalPageLayout(imageSize: size, viewport: viewport, offset: 1000)
        expectEqual(middle.sourceRect, CGRect(x: 0, y: 5500, width: 1000, height: 2000))
        let bottom = VerticalPageLayout(imageSize: size, viewport: viewport, offset: 99999)
        expectEqual(bottom.offset, 3200)
        expectEqual(bottom.sourceRect, CGRect(x: 0, y: 0, width: 1000, height: 2000))
        expectEqual(VerticalPageLayout(imageSize: size, viewport: viewport, offset: -100).offset, 0)
        expectEqual(VerticalPageLayout(imageSize: size, viewport: .zero, offset: 0).sourceRect, .zero)
        let resized = VerticalPageLayout(imageSize: size, viewport: CGRect(x: 0, y: 0, width: 250, height: 800), offset: bottom.offset)
        expectEqual(resized.offset, 1700)
        expectEqual(resized.sourceRect.minY, 0)
        let portraitWindow = VerticalPageLayout(imageSize: CGSize(width: 100, height: 300),
                                               viewport: CGRect(x: 0, y: 0, width: 100, height: 600), offset: 30)
        expectEqual(portraitWindow.maximumOffset, 0)
        expectEqual(portraitWindow.destinationRect, CGRect(x: 0, y: 300, width: 100, height: 300))
        // A three-color strip verifies actual source slicing and top-to-bottom reading direction.
        let source = CGContext(data: nil, width: 100, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                               space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(red: 0, green: 0, blue: 1, alpha: 1),
                      CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 1, green: 0, blue: 0, alpha: 1)]
        for (band, color) in colors.enumerated() {
            source.setFillColor(color)
            source.fill(CGRect(x: 0, y: band * 200, width: 100, height: 200))
        }
        let strip = NSImage(cgImage: source.makeImage()!, size: CGSize(width: 100, height: 600))
        for (offset, component) in [(0, 0), (200, 1), (400, 2)] {
            let geometry = VerticalPageLayout(imageSize: strip.size, viewport: CGRect(x: 0, y: 0, width: 100, height: 200), offset: CGFloat(offset))
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 200, bitsPerSample: 8,
                                          samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            strip.draw(in: geometry.destinationRect, from: geometry.sourceRect, operation: .sourceOver,
                       fraction: 1, respectFlipped: false, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            let color = bitmap.colorAt(x: 50, y: 100)!.usingColorSpace(.deviceRGB)!
            let channels = [color.redComponent, color.greenComponent, color.blueComponent]
            expectTrue(channels[component] > 0.8)
            expectTrue(channels.enumerated().allSatisfy { $0.offset == component || $0.element < 0.4 })
        }
        let layout = SpreadLayout(pageCount: 7, singlePages: [2, 4], separateCover: false)
        expectEqual(layout.spreads, [[0, 1], [2], [3], [4], [5, 6]])
        var position = SpreadPosition()
        for spread in layout.spreads {
            expectEqual(position.indices(in: layout), spread)
            _ = position.advance(in: layout)
        }
        for spread in layout.spreads.reversed() {
            expectEqual(position.indices(in: layout), spread)
            position.back()
        }
    }
    func testCoverModesAndPageAnchors() {
        expectEqual(SpreadLayout(pageCount: 6, separateCover: false).spreads, [[0, 1], [2, 3], [4, 5]])
        expectEqual(SpreadLayout(pageCount: 5, separateCover: false).spreads, [[0, 1], [2, 3], [4]])
        expectEqual(SpreadLayout(pageCount: 1, separateCover: false).spreads, [[0]])
        expectEqual(SpreadLayout(pageCount: 0, separateCover: false).spreads, [])
        expectEqual(SpreadLayout(pageCount: 6, singlePages: [0, 3], separateCover: false).spreads,
                    [[0], [1, 2], [3], [4, 5]])
        let coverLayout = SpreadLayout(pageCount: 6)
        let pairedLayout = SpreadLayout(pageCount: 6, separateCover: false)
        expectEqual(SpreadPosition(containing: 3, in: coverLayout).indices(in: coverLayout), [3, 4])
        expectEqual(SpreadPosition(containing: 3, in: pairedLayout).indices(in: pairedLayout), [2, 3])
        for count in 0...8 {
            for mask in 0..<(1 << count) {
                let wide = Set((0..<count).filter { mask & (1 << $0) != 0 })
                let original = SpreadLayout(pageCount: count, singlePages: wide)
                let paired = SpreadLayout(pageCount: count, singlePages: wide, separateCover: false)
                expectEqual(paired.spreads.flatMap { $0 }, Array(0..<count))
                for spread in paired.spreads where spread.count == 2 {
                    expectTrue(spread.allSatisfy { !wide.contains($0) })
                }
                var forward = SpreadPosition()
                while forward.advance(in: paired) {}
                expectEqual(forward, SpreadPosition(lastSpreadIn: paired))
                for anchor in 0..<count {
                    let cover = SpreadPosition(containing: anchor, in: original)
                    let noCover = SpreadPosition(containing: anchor, in: paired)
                    expectTrue(cover.indices(in: original).contains(anchor))
                    expectTrue(noCover.indices(in: paired).contains(anchor))
                }
            }
        }
    }
    func testPageHeightsMatchAcrossDifferentResolutions() {
        let viewport = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let frames = SpreadGeometry.frames(for: [CGSize(width: 600, height: 900), CGSize(width: 1200, height: 1800)], in: viewport)
        expectEqual(frames, [CGRect(x: 500, y: 25, width: 500, height: 750), CGRect(x: 0, y: 25, width: 500, height: 750)])
        // Different aspect ratios keep their own proportions, but share the same height.
        let mixed = SpreadGeometry.frames(for: [CGSize(width: 600, height: 900), CGSize(width: 300, height: 600)], in: viewport)
        expectEqual(mixed.count, 2)
        expectEqual(mixed[0].height, 800)
        expectEqual(mixed[1].height, 800)
        expectTrue(abs(mixed[0].width / mixed[0].height - 2.0 / 3.0) < 0.000001)
        expectTrue(abs(mixed[1].width / mixed[1].height - 0.5) < 0.000001)
        expectTrue(abs(mixed[1].maxX - mixed[0].minX) < 0.000001)
        expectTrue(abs(mixed[1].minX + mixed[0].maxX - viewport.width) < 0.000001)
        expectEqual(SpreadGeometry.frames(for: [CGSize(width: 400, height: 200)], in: CGRect(x: 10, y: 20, width: 1000, height: 800)),
                    [CGRect(x: 10, y: 170, width: 1000, height: 500)])
        expectEqual(SpreadGeometry.frames(for: [], in: viewport), [])
        expectEqual(SpreadGeometry.frames(for: [.zero], in: viewport), [])
        expectEqual(SpreadGeometry.frames(for: [CGSize(width: 1, height: 1)], in: .zero), [])
    }
    func testCoverSpreadsAndEndDoesNotWrap() {
        var position = SpreadPosition()
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [0])
        expectTrue(position.advance(in: SpreadLayout(pageCount: 6)))
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [1, 2])
        expectTrue(position.advance(in: SpreadLayout(pageCount: 6)))
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [3, 4])
        expectTrue(position.advance(in: SpreadLayout(pageCount: 6)))
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [5])
        expectFalse(position.advance(in: SpreadLayout(pageCount: 6)))
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [5])
        position.back()
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [3, 4])
        position.back(); position.back(); position.back()
        expectEqual(position.indices(in: SpreadLayout(pageCount: 6)), [0])
    }
    func testLastSpreadMatchesForwardReading() {
        // Cover only, paired endings, and single-page endings must match normal reading.
        for count in 0...8 {
            var forward = SpreadPosition()
            while forward.advance(in: SpreadLayout(pageCount: count)) {}
            var last = SpreadPosition(lastSpreadIn: SpreadLayout(pageCount: count))
            expectEqual(last, forward)
            expectEqual(last.indices(in: SpreadLayout(pageCount: count)), forward.indices(in: SpreadLayout(pageCount: count)))
            while last.spreadIndex > 0 { last.back() }
            expectEqual(last, SpreadPosition())
        }
        expectEqual(SpreadPosition(lastSpreadIn: SpreadLayout(pageCount: 5)).indices(in: SpreadLayout(pageCount: 5)), [3, 4])
        expectEqual(SpreadPosition(lastSpreadIn: SpreadLayout(pageCount: 6)).indices(in: SpreadLayout(pageCount: 6)), [5])
    }
    func testFullscreenPreferenceSurvivesNextBook() {
        var state = PresentationState()
        expectTrue(state.didOpen(isFullScreen: false))
        expectFalse(state.didOpen(isFullScreen: true))
        expectFalse(state.didOpen(isFullScreen: false))
        var alreadyFullScreen = PresentationState()
        expectFalse(alreadyFullScreen.didOpen(isFullScreen: true))
        expectFalse(alreadyFullScreen.didOpen(isFullScreen: false))
    }
    func testOnePageAndEmpty() {
        var position = SpreadPosition()
        expectFalse(position.advance(in: SpreadLayout(pageCount: 1)))
        expectEqual(position.indices(in: SpreadLayout(pageCount: 1)), [0])
        expectEqual(position.indices(in: SpreadLayout(pageCount: 0)), [])
    }
    func testArchiveNaturalSortMetadataFilteringAndUnsafePathsStayInMemory() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let zip = directory.appendingPathComponent("book.zip")
        try makeZip(zip, entries: ["10.png", "2.png", "1.png", "日本語/3.png", "__MACOSX/fake.png", ".hidden.png", "notes.txt", "../outside.png"])
        let pages = try ComicArchive.load(zip)
        expectEqual(pages.map(\.name), ["1.png", "2.png", "10.png", "日本語/3.png"])
        expectTrue(pages.allSatisfy { String(data: $0.data, encoding: .utf8) == "fixture" })
        expectFalse(FileManager.default.fileExists(atPath: directory.deletingLastPathComponent().appendingPathComponent("outside.png").path))
    }
    func testSiblingOrderAndLastFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["book10.zip", "book2.PDF", "book1.zip", "ignore.txt", ".hidden.pdf"] {
            try Data().write(to: directory.appendingPathComponent(name))
        }
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("directory.zip"), withIntermediateDirectories: false)
        let files = try ComicArchive.siblings(of: directory.appendingPathComponent("book1.zip"))
        expectEqual(files.map(\.lastPathComponent), ["book1.zip", "book2.PDF", "book10.zip"])
        expectEqual(ComicArchive.next(after: files[0], in: files), files[1])
        expectNil(ComicArchive.next(after: files[2], in: files))
        expectNil(ComicArchive.next(after: directory, in: files))
        expectEqual(ComicArchive.previous(before: files[2], in: files), files[1])
        expectEqual(ComicArchive.previous(before: files[1], in: files), files[0])
        expectNil(ComicArchive.previous(before: files[0], in: files))
        expectNil(ComicArchive.previous(before: directory, in: files))
        expectNil(ComicArchive.previous(before: directory, in: []))
    }
    func testInvalidAndEmptyArchivesFail() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let zip = directory.appendingPathComponent("bad.zip")
        try Data("not zip".utf8).write(to: zip)
        expectThrows(try ComicArchive.load(zip))
        try makeZip(zip, entries: ["notes.txt"])
        expectThrows(try ComicArchive.load(zip)) { error in
            guard case ReaderError.noImages = error else { return fail("Unexpected error: \(error)") }
        }
    }
    func testWidePagesHaveStableSpreads() {
        expectEqual(SpreadLayout(pageCount: 8, singlePages: [2, 5, 6]).spreads,
                    [[0], [1], [2], [3, 4], [5], [6], [7]])
        for count in 0...8 {
            for mask in 0..<(1 << count) {
                let widePages = Set((0..<count).filter { mask & (1 << $0) != 0 })
                let layout = SpreadLayout(pageCount: count, singlePages: widePages)
                expectEqual(layout.spreads.flatMap { $0 }, Array(0..<count))
                for spread in layout.spreads {
                    expectTrue((1...2).contains(spread.count))
                    if spread.count == 2 { expectTrue(spread.allSatisfy { !widePages.contains($0) && $0 != 0 }) }
                }
                var position = SpreadPosition()
                for spread in layout.spreads {
                    expectEqual(position.indices(in: layout), spread)
                    _ = position.advance(in: layout)
                }
                expectEqual(position, SpreadPosition(lastSpreadIn: layout))
                for spread in layout.spreads.reversed() {
                    expectEqual(position.indices(in: layout), spread)
                    position.back()
                }
                expectEqual(position, SpreadPosition())
            }
        }
    }
    func testPDFLoadingRotationCropAndRendering() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("comic.PDF")
        try makePDF(url, sizes: [CGSize(width: 200, height: 300), CGSize(width: 200, height: 300),
                                 CGSize(width: 400, height: 300), CGSize(width: 200, height: 300),
                                 CGSize(width: 200, height: 300)])
        guard let document = PDFDocument(url: url), let page = document.page(at: 3) else { return fail("Missing fixture page") }
        // A 90-degree rotated portrait page must be treated as landscape.
        page.rotation = 90
        // Non-zero crop origins must be honored when drawing.
        document.page(at: 2)?.setBounds(CGRect(x: 50, y: 25, width: 300, height: 200), for: .cropBox)
        expectTrue(document.write(to: url))
        let book = try await ComicBook.load(url)
        expectEqual(book.pageCount, 5)
        expectEqual(book.layout.spreads, [[0], [1], [2], [3], [4]])
        let portrait = try book.image(at: 0)
        expectEqual(portrait.size, CGSize(width: 200, height: 300))
        expectEqual(try book.image(at: 2).size, CGSize(width: 300, height: 200))
        expectEqual(try book.image(at: 3).size, CGSize(width: 300, height: 200))
        guard let cgImage = portrait.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return fail("Missing raster") }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let center = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) else { return fail("Missing pixel") }
        expectTrue(center.redComponent > 0.9 && center.blueComponent < 0.1)
        expectTrue(max(bitmap.pixelsWide, bitmap.pixelsHigh) <= 4096)
        expectThrows(try book.image(at: -1))
        expectThrows(try book.image(at: 5))
        // Keep representative rendered pages for visual inspection; these are synthetic fixtures.
        let previews = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/pdf-verification")
        try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
        for index in [0, 2, 3] {
            let image = try book.image(at: index)
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return fail("Missing preview") }
            let rendered = NSBitmapImageRep(cgImage: cg)
            // Check away from the center: a misplaced/unscaled page can still have a red center.
            for x in [0.33, 0.67] {
                for y in [0.33, 0.67] {
                    guard let color = rendered.colorAt(x: Int(Double(rendered.pixelsWide) * x),
                                                       y: Int(Double(rendered.pixelsHigh) * y))?.usingColorSpace(.deviceRGB) else { return fail("Missing sample") }
                    expectTrue(color.redComponent > 0.9 && color.blueComponent < 0.1)
                }
            }
            if index == 3 {
                guard let marker = rendered.colorAt(x: Int(Double(rendered.pixelsWide) * 0.15),
                                                     y: Int(Double(rendered.pixelsHigh) * 0.20))?.usingColorSpace(.deviceRGB) else { return fail("Missing marker") }
                expectTrue(marker.blueComponent > 0.9 && marker.redComponent < 0.1)
            }
            try png.write(to: previews.appendingPathComponent("page-\(index + 1).png"))
        }
    }
    func testPDFErrorsAndSinglePage() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("single.pdf")
        try makePDF(url, sizes: [CGSize(width: 400, height: 200)])
        let single = try await ComicBook.load(url)
        expectEqual(single.layout.spreads, [[0]])
        var position = SpreadPosition(lastSpreadIn: single.layout)
        expectFalse(position.advance(in: single.layout))
        position.back()
        expectEqual(position.indices(in: single.layout), [0])
        try Data("invalid PDF".utf8).write(to: url)
        do { _ = try await ComicBook.load(url); fail("Expected invalid PDF error") }
        catch { guard case ReaderError.invalidPDF = error else { return fail("Unexpected error: \(error)") } }
        try makePDF(url, sizes: [CGSize(width: 200, height: 300)], password: "secret")
        do { _ = try await ComicBook.load(url); fail("Expected locked PDF error") }
        catch { guard case ReaderError.lockedPDF = error else { return fail("Unexpected error: \(error)") } }
    }
    func testZIPAndPDFShareReadingFlow() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sizes = [CGSize(width: 200, height: 300), CGSize(width: 200, height: 300),
                     CGSize(width: 400, height: 300), CGSize(width: 200, height: 1200),
                     CGSize(width: 200, height: 300), CGSize(width: 200, height: 300)]
        var names: [String] = []
        for (index, size) in sizes.enumerated() {
            let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(origin: .zero, size: size))
            let png = NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
            let name = "\(index + 1).png"
            names.append(name)
            try png.write(to: directory.appendingPathComponent(name))
        }
        let firstURL = directory.appendingPathComponent("book1.zip")
        let pdfURL = directory.appendingPathComponent("book2.pdf")
        let lastURL = directory.appendingPathComponent("book10.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = directory
        zip.arguments = ["-q", firstURL.path] + names
        try zip.run()
        zip.waitUntilExit()
        expectEqual(zip.terminationStatus, 0)
        try FileManager.default.copyItem(at: firstURL, to: lastURL)
        try makePDF(pdfURL, sizes: Array(repeating: CGSize(width: 200, height: 300), count: 5))
        let files = try ComicArchive.siblings(of: firstURL)
        expectEqual(files.map(\.lastPathComponent), ["book1.zip", "book2.pdf", "book10.zip"])
        let first = try await ComicBook.load(firstURL)
        expectEqual(first.layout.spreads, [[0], [1], [2], [3], [4, 5]])
        expectEqual(try first.image(at: 2).size, sizes[2])
        expectTrue(SpreadGeometry.isTallPage(try first.image(at: 3).size))
        expectEqual(ComicArchive.next(after: firstURL, in: files)?.lastPathComponent, "book2.pdf")
        let pdf = try await ComicBook.load(pdfURL)
        expectEqual(pdf.layout.spreads, [[0], [1, 2], [3, 4]])
        expectEqual(ComicArchive.previous(before: pdfURL, in: files)?.lastPathComponent, "book1.zip")
        expectEqual(SpreadPosition(lastSpreadIn: first.layout).indices(in: first.layout), [4, 5])
        expectEqual(ComicArchive.next(after: pdfURL, in: files)?.lastPathComponent, "book10.zip")
        expectEqual(SpreadPosition(lastSpreadIn: pdf.layout).indices(in: pdf.layout), [3, 4])
        first.setSeparateCover(false)
        expectEqual(first.layout.spreads, [[0, 1], [2], [3], [4, 5]])
        first.setSeparateCover(true)
        expectEqual(first.layout.spreads, [[0], [1], [2], [3], [4, 5]])
        pdf.setSeparateCover(false)
        expectEqual(pdf.layout.spreads, [[0, 1], [2, 3], [4]])
        expectEqual(SpreadPosition(lastSpreadIn: pdf.layout).indices(in: pdf.layout), [4])
        pdf.setSeparateCover(true)
        expectEqual(pdf.layout.spreads, [[0], [1, 2], [3, 4]])
        // Finder/file enumerators may return a different spelling of the same path.
        let alias = directory.appendingPathComponent("shortcut", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
        expectEqual(ComicArchive.next(after: alias.appendingPathComponent("book1.zip"), in: files)?.lastPathComponent, "book2.pdf")
        expectEqual(ComicArchive.previous(before: alias.appendingPathComponent("book2.pdf"), in: files)?.lastPathComponent, "book1.zip")
        expectEqual(ComicArchive.random(excluding: alias.appendingPathComponent("book1.zip"), in: Array(files.prefix(2)))?.lastPathComponent, "book2.pdf")
    }
    private func makePDF(_ url: URL, sizes: [CGSize], password: String? = nil) throws {
        let options: CFDictionary? = password.map {
            [kCGPDFContextUserPassword as String: $0, kCGPDFContextOwnerPassword as String: "owner"] as CFDictionary
        }
        guard let context = CGContext(url as CFURL, mediaBox: nil, options) else { return fail("Cannot create fixture") }
        for size in sizes {
            var bounds = CGRect(origin: .zero, size: size)
            let data = NSData(bytes: &bounds, length: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(bounds)
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(bounds.insetBy(dx: 20, dy: 20))
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(CGRect(x: 25, y: 25, width: 30, height: 45))
            context.endPDFPage()
        }
        context.closePDF()
    }
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func makeZip(_ url: URL, entries: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-c", "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w',compression=zipfile.ZIP_DEFLATED); [z.writestr(n,b'fixture') for n in sys.argv[2:]]; z.close()", url.path] + entries
        try process.run()
        process.waitUntilExit()
        expectEqual(process.terminationStatus, 0)
    }
}

func fail(_ message: String) { fatalError(message) }
func expectEqual<T: Equatable>(_ a: T, _ b: T) { if a != b { fail("Expected \(b), got \(a)") } }
func expectTrue(_ value: Bool) { if !value { fail("Expected true") } }
func expectFalse(_ value: Bool) { if value { fail("Expected false") } }
func expectNil<T>(_ value: T?) { if value != nil { fail("Expected nil") } }
func expectThrows<T>(_ body: @autoclosure () throws -> T, check: (Error) -> Void = { _ in }) {
    do { _ = try body(); fail("Expected an error") } catch { check(error) }
}

@main struct RunChecks {
    @MainActor static func main() async throws {
        let tests = ReaderCoreTests()
        tests.testReadAheadPlan()
        try await tests.testDirectoryCacheTracksChanges()
        tests.testRandomBooksWithoutHistory()
        tests.testVerticalPageStepsAndPhoneWidth()
        try await tests.testTallPDFVisibleSliceRendering()
        tests.testAutomaticVerticalReadingAndScrollGeometry()
        tests.testCoverModesAndPageAnchors()
        tests.testPageHeightsMatchAcrossDifferentResolutions()
        tests.testCoverSpreadsAndEndDoesNotWrap()
        tests.testOnePageAndEmpty()
        tests.testLastSpreadMatchesForwardReading()
        tests.testFullscreenPreferenceSurvivesNextBook()
        try tests.testArchiveNaturalSortMetadataFilteringAndUnsafePathsStayInMemory()
        try tests.testSiblingOrderAndLastFile()
        try tests.testInvalidAndEmptyArchivesFail()
        tests.testWidePagesHaveStableSpreads()
        try await tests.testPDFLoadingRotationCropAndRendering()
        try await tests.testPDFErrorsAndSinglePage()
        try await tests.testZIPAndPDFShareReadingFlow()
        try tests.testFinishedBookMovePreservesBothFilesOnCollision()
        print("PASS: 20 reader checks (vertical reading, cover modes, ZIP/PDF loading, rendering, rotation/crop, mixed navigation, read-ahead, spreads, read-folder moves, errors)")
    }
}
