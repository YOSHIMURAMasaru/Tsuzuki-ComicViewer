import Foundation

public enum FinishedBookFolder {
    public enum MoveError: LocalizedError {
        case unknownVolume
        case invalidFolder
        case differentVolume
        case sourceFolder

        public var errorDescription: String? {
            switch self {
            case .unknownVolume: "本の保存先がローカルかネットワーク共有かを確認できませんでした。"
            case .invalidFolder: "利用できる読了フォルダを選んでください。"
            case .differentVolume: "本と同じNAS共有内の読了フォルダを選んでください。"
            case .sourceFolder: "本があるフォルダとは別の読了フォルダを選んでください。"
            }
        }
    }

    /// Returns the mounted share root for a network file, or nil for a local file.
    public static func networkVolume(of book: URL) throws -> URL? {
        let resources = try book.resourceValues(forKeys: [.volumeIsLocalKey, .volumeURLKey])
        guard let isLocal = resources.volumeIsLocal else { throw MoveError.unknownVolume }
        if isLocal { return nil }
        guard let volume = resources.volume else { throw MoveError.unknownVolume }
        return canonical(volume)
    }

    public static func validate(_ folder: URL, for book: URL) throws -> URL {
        let destination = canonical(folder)
        let source = canonical(book.deletingLastPathComponent())
        let resources = try destination.resourceValues(forKeys: [.isDirectoryKey, .volumeURLKey])
        guard resources.isDirectory == true else { throw MoveError.invalidFolder }
        guard destination.path != source.path else { throw MoveError.sourceFolder }
        guard let targetVolume = resources.volume,
              let sourceVolume = try source.resourceValues(forKeys: [.volumeURLKey]).volume,
              canonical(targetVolume).path == canonical(sourceVolume).path else {
            throw MoveError.differentVolume
        }
        return destination
    }

    public static func move(_ book: URL, to folder: URL) throws {
        let destination = try validate(folder, for: book).appendingPathComponent(book.lastPathComponent)
        // moveItem reports an error for an existing destination. Do not remove or replace it.
        try FileManager.default.moveItem(at: book, to: destination)
    }

    private static func canonical(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }
}
