import Foundation

enum ReceivedFileStoreError: Error, LocalizedError {
    case emptyFileName
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .emptyFileName: "文件名为空"
        case .writeFailed: "写入接收目录失败"
        }
    }
}

/// Durable storage for successfully received files (not temporary).
enum ReceivedFileStore {
    static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Received", isDirectory: true)
    }

    @discardableResult
    static func ensureRootDirectory() throws -> URL {
        let dir = rootDirectory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Saves bytes under Documents/Received, avoiding overwrite by suffixing (2), (3)...
    static func save(fileName: String, data: Data) throws -> URL {
        guard let safeName = safeFileName(fileName) else {
            throw ReceivedFileStoreError.emptyFileName
        }

        let dir = try ensureRootDirectory()
        let destination = uniqueURL(in: dir, preferredName: safeName)
        do {
            try data.write(to: destination, options: .atomic)
        } catch {
            throw ReceivedFileStoreError.writeFailed
        }
        return destination
    }

    /// Keeps peer-provided names inside the receive directory.
    static func safeFileName(_ fileName: String) -> String? {
        let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let leaf = (trimmed as NSString).lastPathComponent
        let cleaned = leaf.components(separatedBy: .controlCharacters).joined()
        guard !cleaned.isEmpty, cleaned != ".", cleaned != ".." else { return nil }
        return cleaned
    }

    static func uniqueURL(in directory: URL, preferredName: String) -> URL {
        let ns = preferredName as NSString
        let base = ns.deletingPathExtension
        let ext = ns.pathExtension
        var candidate = directory.appendingPathComponent(preferredName)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let suffix = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            candidate = directory.appendingPathComponent(suffix)
            index += 1
        }
        return candidate
    }

    static func displayPath(for url: URL) -> String {
        // Prefer a short, user-facing path.
        if let relative = url.path.components(separatedBy: "/Documents/").last, url.path.contains("/Documents/") {
            return "Documents/\(relative)"
        }
        return url.lastPathComponent
    }

    static func storedFileCount() -> Int {
        let dir = rootDirectory
        guard FileManager.default.fileExists(atPath: dir.path) else { return 0 }
        let items = (try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items.reduce(into: 0) { count, url in
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            if isFile { count += 1 }
        }
    }

    /// Deletes every regular file under Documents/Received. Returns deleted count.
    @discardableResult
    static func deleteAll() throws -> Int {
        let dir = rootDirectory
        guard FileManager.default.fileExists(atPath: dir.path) else { return 0 }
        let items = try FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )
        var deleted = 0
        for url in items {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
            guard isFile else { continue }
            try FileManager.default.removeItem(at: url)
            deleted += 1
        }
        return deleted
    }
}
