import Foundation
import Dispatch
import Darwin

/// One directory snapshot per reader. Directory events invalidate and prefetch it off the UI thread.
@MainActor
public final class BookDirectory {
    private var directory: URL?
    private var files: [URL]?
    private var revision = 0
    private var watcher: DispatchSourceFileSystemObject?
    private var refresh: Task<[URL], Error>?

    public init() {}

    public func siblings(of book: URL) async throws -> [URL] {
        let parent = book.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        if directory != parent || watcher == nil {
            watcher?.cancel()
            watcher = nil
            directory = parent
            invalidate()
            let descriptor = Darwin.open(parent.path, O_EVTONLY)
            if descriptor >= 0 {
                let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                    eventMask: [.write, .rename, .delete, .revoke], queue: .main)
                source.setEventHandler { [weak self, weak source] in
                    let events = source?.data ?? []
                    Task { @MainActor [weak self] in
                        guard let self, self.directory == parent else { return }
                        let terminal: DispatchSource.FileSystemEvent = [.rename, .delete, .revoke]
                        if !events.intersection(terminal).isEmpty {
                            self.watcher?.cancel()
                            self.watcher = nil
                        }
                        self.invalidate()
                        let generation = self.revision
                        // Coalesce bursts of changes before rebuilding the snapshot.
                        try? await Task.sleep(for: .milliseconds(150))
                        guard self.directory == parent, self.revision == generation else { return }
                        _ = try? await self.siblings(of: parent.appendingPathComponent("snapshot.zip"))
                    }
                }
                source.setCancelHandler { Darwin.close(descriptor) }
                watcher = source
                source.resume()
            }
        }
        while true {
            if let files { return files }
            let generation = revision
            let task: Task<[URL], Error>
            if let refresh { task = refresh }
            else {
                task = Task.detached(priority: .userInitiated) {
                    try ComicArchive.siblings(of: parent.appendingPathComponent("snapshot.zip"))
                }
                refresh = task
            }
            do {
                let result = try await task.value
                guard directory == parent else { throw CancellationError() }
                if revision != generation { continue }
                files = watcher == nil ? nil : result
                refresh = nil
                return result
            } catch {
                if revision == generation { refresh = nil }
                throw error
            }
        }
    }

    /// Use immediately after an app-initiated deletion, without waiting for the filesystem event.
    public func invalidate() {
        revision += 1
        files = nil
        refresh = nil
    }

    deinit { watcher?.cancel() }
}
