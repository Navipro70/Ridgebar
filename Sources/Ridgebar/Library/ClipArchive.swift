import Foundation

/// One private binary property list per clip. Saving text never rewrites older image data.
actor ClipArchive {
    static let maximumCount = 100
    static let maximumBytes = 32 * 1024 * 1024
    static let lifetime: TimeInterval = 7 * 86400

    enum Change: Sendable {
        case reload, expire, insert(HistoryClip), delete(UUID), clear
    }

    private let folder: URL
    private let files = FileManager.default
    private var clips: [HistoryClip]?

    init(folder: URL) {
        self.folder = folder
    }

    func apply(_ change: Change, at now: Date = .now) throws -> [HistoryClip] {
        if case .reload = change { clips = nil }
        let creating: Bool
        if case .insert = change { creating = true } else { creating = false }
        guard creating || files.fileExists(atPath: folder.path) else {
            clips = []
            return []
        }

        try ensurePrivateFolder()
        if case .clear = change {
            // Only our own records. Do not follow references to copied files.
            for url in try recordURLs() { try files.removeItem(at: url) }
            clips = []
            return []
        }
        var current = try clips ?? load()
        switch change {
        case .insert(let clip):
            guard clip.payload.supported else { return current }
            try save(clip)
            current.insert(clip, at: 0)
        case .delete(let id):
            current.removeAll { $0.id == id }
            try remove(id)
        case .reload, .expire, .clear:
            break
        }
        let retained = Self.trim(current, at: now)
        let keep = Set(retained.map(\.id))
        do {
            for clip in current where !keep.contains(clip.id) { try remove(clip.id) }
        } catch {
            clips = nil
            throw error
        }
        clips = retained
        return retained
    }

    /// Input is newest first. Identical copies only keep their newest timestamp and source.
    static func trim(_ clips: [HistoryClip], at now: Date) -> [HistoryClip] {
        var result: [HistoryClip] = []
        var remaining = maximumBytes
        for clip in clips where now.timeIntervalSince(clip.date) < lifetime && clip.payload.supported {
            if result.count == maximumCount { break }
            let size = clip.payload.byteCount
            guard size <= remaining, !result.contains(where: { $0.payload == clip.payload }) else { continue }
            remaining -= size
            result.append(clip)
        }
        return result
    }

    private func ensurePrivateFolder() throws {
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        for url in [folder.deletingLastPathComponent(), folder] {
            if !files.fileExists(atPath: url.path) {
                try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: attributes)
            }
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink != true else {
                throw CocoaError(.fileWriteNoPermission)
            }
            try files.setAttributes(attributes, ofItemAtPath: url.path)
        }
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
    }

    private func recordURLs() throws -> [URL] {
        try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.pathExtension == "plist" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil }
    }

    private func load() throws -> [HistoryClip] {
        let decoder = PropertyListDecoder()
        var records: [HistoryClip] = []
        for url in try recordURLs() {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true,
                  (info.fileSize ?? 0) <= 17 * 1024 * 1024,
                  let clip = try? decoder.decode(HistoryClip.self, from: Data(contentsOf: url)),
                  url.lastPathComponent == filename(clip.id), clip.payload.supported else {
                // Incomplete data (e.g. power loss) does not stop loading the remaining history.
                if info.isRegularFile == true { try files.removeItem(at: url) }
                continue
            }
            records.append(clip)
        }
        return records.sorted { $0.date > $1.date }
    }

    private func filename(_ id: UUID) -> String { id.uuidString + ".plist" }

    private func save(_ clip: HistoryClip) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(clip)
        let url = folder.appending(path: filename(clip.id))
        try data.write(to: url, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func remove(_ id: UUID) throws {
        let url = folder.appending(path: filename(id))
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
    }
}
