import Foundation
import ArchiveBridge

public struct ComicPage: Sendable {
    public let name: String
    public let data: Data
}

public enum ReaderError: LocalizedError {
    case invalidArchive(String), invalidPDF, lockedPDF, invalidPage, noImages, tooLarge
    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): "ZIPを読み込めませんでした。\n\(detail)"
        case .invalidPDF: "PDFを読み込めませんでした。"
        case .lockedPDF: "パスワードで保護されたPDFには対応していません。"
        case .invalidPage: "表示できないページが含まれています。"
        case .noImages: "表示できるページがありません。"
        case .tooLarge: "画像の容量が大きすぎます（1枚100MB、合計1GBまで）。"
        }
    }
}

public enum ComicArchive {
    private static let maximumReadAheadBooks = 3

    public static func load(_ url: URL) throws -> [ComicPage] {
        guard let reader = archive_read_new() else { throw ReaderError.invalidArchive("メモリを確保できません。") }
        defer { archive_read_free(reader) }
        archive_read_support_format_zip_streamable(reader)
        archive_read_support_filter_all(reader)
        func failure() -> ReaderError {
            .invalidArchive(archive_error_string(reader).map { String(cString: $0) } ?? "不明なエラー")
        }
        guard archive_read_open_filename(reader, url.path, 10240) == 0 else { throw failure() }
        var pages: [ComicPage] = []
        var entry: OpaquePointer?
        var total = 0
        while true {
            let status = archive_read_next_header(reader, &entry)
            if status == 1 { break } // ARCHIVE_EOF
            guard status == 0, let entry, let path = archive_entry_pathname(entry) else { throw failure() }
            let name = String(cString: path)
            let components = name.split(separator: "/")
            let ext = (name as NSString).pathExtension.lowercased()
            guard archive_entry_filetype(entry) == 0o100000,
                  !components.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }),
                  ["jpg", "jpeg", "png", "gif", "webp", "heic", "tif", "tiff", "bmp"].contains(ext) else {
                archive_read_data_skip(reader)
                continue
            }
            guard archive_entry_size(entry) <= 100 * 1024 * 1024 else { throw ReaderError.tooLarge }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let count = archive_read_data(reader, &buffer, buffer.count)
                guard count >= 0 else { throw failure() }
                if count == 0 { break }
                total += count
                guard data.count + count <= 100 * 1024 * 1024, total <= 1024 * 1024 * 1024 else { throw ReaderError.tooLarge }
                data.append(contentsOf: buffer.prefix(count))
            }
            pages.append(ComicPage(name: name, data: data))
        }
        guard !pages.isEmpty else { throw ReaderError.noImages }
        return pages.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    public static func supports(_ url: URL) -> Bool {
        ["zip", "pdf"].contains(url.pathExtension.lowercased())
    }
    public static func siblings(of url: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            .filter { supports($0) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    public static func random(excluding current: URL, in files: [URL]) -> URL? {
        let resolved = current.resolvingSymlinksInPath().standardizedFileURL
        // Resolve only the chosen candidate, rather than touching every file on each move.
        var candidates = files
        while let index = candidates.indices.randomElement() {
            let candidate = candidates[index]
            if candidate.resolvingSymlinksInPath().standardizedFileURL != resolved { return candidate }
            candidates.remove(at: index)
        }
        return nil
    }

    public static func readAhead(after current: URL, in files: [URL], random: Bool,
                                 keeping reserved: [URL] = []) -> [URL] {
        if !random {
            guard let next = next(after: current, in: files), let index = files.firstIndex(of: next) else {
                return []
            }
            return Array(files[index...].prefix(maximumReadAheadBooks))
        }

        var planned = reserved.filter { $0 != current && files.contains($0) }
        var candidates = files.filter { $0 != current && !planned.contains($0) }
        while planned.count < maximumReadAheadBooks, let next = self.random(excluding: current, in: candidates) {
            planned.append(next)
            candidates.removeAll { $0 == next }
        }
        return planned
    }

    public static func previous(before current: URL, in files: [URL]) -> URL? {
        let resolved = current.resolvingSymlinksInPath().standardizedFileURL
        guard let index = (files.firstIndex(of: current) ?? files.firstIndex(of: current.standardizedFileURL) ?? files.firstIndex(of: resolved) ?? files.firstIndex(where: { $0.resolvingSymlinksInPath().standardizedFileURL == resolved })), index > 0 else { return nil }
        return files[index - 1]
    }
    public static func next(after current: URL, in files: [URL]) -> URL? {
        let resolved = current.resolvingSymlinksInPath().standardizedFileURL
        guard let index = (files.firstIndex(of: current) ?? files.firstIndex(of: current.standardizedFileURL) ?? files.firstIndex(of: resolved) ?? files.firstIndex(where: { $0.resolvingSymlinksInPath().standardizedFileURL == resolved })), index + 1 < files.count else { return nil }
        return files[index + 1]
    }
}

/// Optionally show the cover alone. Landscape and very tall pages always stand alone.
public struct SpreadLayout: Equatable, Sendable {
    public let spreads: [[Int]]
    public init(pageCount: Int, singlePages: Set<Int> = [], separateCover: Bool = true) {
        var result: [[Int]] = []
        var page = 0
        while page < pageCount {
            if (separateCover && page == 0) || singlePages.contains(page) || page + 1 >= pageCount || singlePages.contains(page + 1) {
                result.append([page])
                page += 1
            } else {
                result.append([page, page + 1])
                page += 2
            }
        }
        spreads = result
    }
}

public struct SpreadPosition: Equatable, Sendable {
    public private(set) var spreadIndex = 0
    public init() {}
    public init(lastSpreadIn layout: SpreadLayout) {
        spreadIndex = max(0, layout.spreads.count - 1)
    }
    public init(containing page: Int, in layout: SpreadLayout) {
        spreadIndex = layout.spreads.firstIndex(where: { $0.contains(page) }) ?? 0
    }
    public func indices(in layout: SpreadLayout) -> [Int] {
        guard layout.spreads.indices.contains(spreadIndex) else { return [] }
        return layout.spreads[spreadIndex]
    }
    public mutating func advance(in layout: SpreadLayout) -> Bool {
        guard spreadIndex + 1 < layout.spreads.count else { return false }
        spreadIndex += 1
        return true
    }
    public mutating func back() { spreadIndex = max(0, spreadIndex - 1) }
}

/// Enter full screen on the first successful open, then respect the user's choice.
public struct PresentationState: Sendable {
    private var opened = false
    public init() {}
    public mutating func didOpen(isFullScreen: Bool) -> Bool {
        defer { opened = true }
        return !opened && !isFullScreen
    }
}
