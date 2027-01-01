import Darwin
import Foundation
import os

/// Serializes disk access and keeps cached files alive while a reader is using them.
public final class BookFileCache: @unchecked Sendable {
    private struct Version: Equatable {
        let size: Int
        let modified: Date?
        let created: Date?

        init?(_ values: URLResourceValues) {
            guard values.isRegularFile == true, let size = values.fileSize, size > 0 else { return nil }
            self.size = size
            modified = values.contentModificationDate
            created = values.creationDate
        }
    }

    private struct Entry {
        let source: URL
        let copy: URL
        let version: Version
    }

    private static let maximumCachedBytes = 512 * 1024 * 1024
    private static let versionKeys: Set<URLResourceKey> = [
        .isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey
    ]
    private let queue = DispatchQueue(label: "local.tsuzuki.book-cache", qos: .userInitiated)
    // All mutable state is confined to queue.
    private var entries: [Entry] = []
    private var folder: URL?
    private var lock: Int32 = -1

    public init() {}

    deinit {
        if lock >= 0 { Darwin.close(lock) }
    }

    /// Returns the original URL for local books and whenever caching is unavailable.
    public func readingURL(for original: URL, keeping protectedCopies: Set<URL>) async -> URL {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    let copy = try? self.cachedCopy(of: original, keeping: protectedCopies, cancelled: cancelled)
                    continuation.resume(returning: copy ?? original)
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private func cachedCopy(of original: URL, keeping protectedCopies: Set<URL>,
                            cancelled: OSAllocatedUnfairLock<Bool>) throws -> URL? {
        guard !cancelled.withLock({ $0 }) else { return nil }
        // A fresh file URL avoids reusing resource values from a directory listing.
        let source = URL(fileURLWithPath: original.path)
        guard try source.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == false,
              let version = Version(try source.resourceValues(forKeys: Self.versionKeys)),
              version.size <= Self.maximumCachedBytes else { return nil }

        if let index = entries.firstIndex(where: { $0.source == source && $0.version == version }) {
            let entry = entries.remove(at: index)
            if FileManager.default.fileExists(atPath: entry.copy.path) {
                entries.append(entry)
                return entry.copy
            }
        }

        let protectedSize = entries.filter { protectedCopies.contains($0.copy) }
            .reduce(0) { $0 + $1.version.size }
        guard protectedSize + version.size <= Self.maximumCachedBytes, let folder = try cacheFolder() else { return nil }
        while entries.reduce(version.size, { $0 + $1.version.size }) > Self.maximumCachedBytes {
            guard !cancelled.withLock({ $0 }), let victim = entries.firstIndex(where: { !protectedCopies.contains($0.copy) }) else { return nil }
            let copy = entries[victim].copy
            if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
            entries.remove(at: victim)
        }

        let temporary = folder.appendingPathComponent(UUID().uuidString)
        let copy = temporary.appendingPathExtension(source.pathExtension)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else { return nil }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        var remaining = version.size
        while remaining > 0 {
            guard !cancelled.withLock({ $0 }) else { return nil }
            guard let data = try input.read(upToCount: min(remaining, 1024 * 1024)), !data.isEmpty else { return nil }
            try output.write(contentsOf: data)
            remaining -= data.count
        }
        let freshSource = URL(fileURLWithPath: source.path)
        guard Version(try freshSource.resourceValues(forKeys: Self.versionKeys)) == version else { return nil }
        try output.close()
        try FileManager.default.moveItem(at: temporary, to: copy)
        entries.append(Entry(source: source, copy: copy, version: version))
        return copy
    }

    private func cacheFolder() throws -> URL? {
        if let folder { return folder }
        let manager = FileManager.default
        let root = try manager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("local.tsuzuki.reader", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = Darwin.open(root.appendingPathComponent("book-cache.lock").path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { return nil }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            Darwin.close(descriptor)
            return nil
        }
        let copies = root.appendingPathComponent("Books", isDirectory: true)
        do {
            // The lock ensures no other instance is still reading copies from an earlier run.
            if manager.fileExists(atPath: copies.path) { try manager.removeItem(at: copies) }
            try manager.createDirectory(at: copies, withIntermediateDirectories: false)
            lock = descriptor
            folder = copies
            return copies
        } catch {
            Darwin.close(descriptor)
            throw error
        }
    }
}
