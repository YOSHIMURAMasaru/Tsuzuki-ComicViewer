import AppKit
import PDFKit

/// Keep PDF pages in their original document and rasterize only the visible spread.
@MainActor
public final class ComicBook {
    private enum Source {
        case archive([ComicPage])
        case pdf(PDFDocument)
    }
    private let source: Source
    private let singlePages: Set<Int>
    public let pageCount: Int
    public private(set) var layout: SpreadLayout

    private init(source: Source, sizes: [CGSize]) throws {
        guard !sizes.isEmpty else { throw ReaderError.noImages }
        guard sizes.allSatisfy({ $0.width.isFinite && $0.height.isFinite && $0.width > 0 && $0.height > 0 }) else {
            throw ReaderError.invalidPage
        }
        self.source = source
        pageCount = sizes.count
        singlePages = Set(sizes.indices.filter { sizes[$0].width > sizes[$0].height || SpreadGeometry.isTallPage(sizes[$0]) })
        layout = SpreadLayout(pageCount: sizes.count, singlePages: singlePages)
    }

    public func setSeparateCover(_ enabled: Bool) {
        layout = SpreadLayout(pageCount: pageCount, singlePages: singlePages, separateCover: enabled)
    }

    public static func load(_ url: URL) async throws -> ComicBook {
        if url.pathExtension.lowercased() == "pdf" {
            guard let document = PDFDocument(url: url) else { throw ReaderError.invalidPDF }
            guard !document.isLocked else { throw ReaderError.lockedPDF }
            let sizes = try (0..<document.pageCount).map { index -> CGSize in
                guard let page = document.page(at: index) else { throw ReaderError.invalidPage }
                let size = page.bounds(for: .cropBox).size
                // PDF bounds are in unrotated page coordinates.
                return page.rotation % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
            }
            return try ComicBook(source: .pdf(document), sizes: sizes)
        }
        let pages = try await Task.detached(priority: .userInitiated) { try ComicArchive.load(url) }.value
        let sizes = try pages.map { page -> CGSize in
            guard let image = NSImage(data: page.data) else { throw ReaderError.invalidPage }
            return image.size
        }
        return try ComicBook(source: .archive(pages), sizes: sizes)
    }

    public func image(at index: Int) throws -> NSImage {
        guard (0..<pageCount).contains(index) else { throw ReaderError.invalidPage }
        switch source {
        case .archive(let pages):
            guard let image = NSImage(data: pages[index].data) else { throw ReaderError.invalidPage }
            return image
        case .pdf(let document):
            guard let page = document.page(at: index), let pageRef = page.pageRef else { throw ReaderError.invalidPage }
            let bounds = page.bounds(for: .cropBox)
            let size = page.rotation % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
            if SpreadGeometry.isTallPage(size) {
                // Keep long PDF pages as vectors, rather than shrinking their width to fit a raster limit.
                guard let data = page.dataRepresentation, let image = NSImage(data: data) else { throw ReaderError.invalidPage }
                image.size = size
                image.cacheMode = .never
                return image
            }
            // Limit memory per visible page, while retaining enough detail for a 4K screen.
            let longest = max(size.width, size.height)
            let width = max(1, Int(ceil(size.width / longest * 4096)))
            let height = max(1, Int(ceil(size.height / longest * 4096)))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw ReaderError.invalidPage
            }
            let destination = CGRect(x: 0, y: 0, width: width, height: height)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(destination)
            // Apply raster scaling explicitly: the PDF drawing transform may decline to upscale.
            context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
            context.concatenate(pageRef.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size),
                                                            rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(pageRef)
            guard let image = context.makeImage() else { throw ReaderError.invalidPage }
            return NSImage(cgImage: image, size: size)
        }
    }
}
