import Foundation

/// Keep references only. Never copy, move or remove the user's source media.
actor HistoryFiles {
    struct Listing: Sendable {
        var items: [HistoryItem] = []
        var inaccessible = false
    }

    private struct Snapshot {
        let folder: URL
        let modified: Date
        let listing: Listing
    }

    private var screenshots: Snapshot?
    private var recordings: Snapshot?

    static var systemScreenshotFolder: URL {
        if let location = UserDefaults.standard.persistentDomain(forName: "com.apple.screencapture")?["location"] as? String {
            let path = (location as NSString).expandingTildeInPath
            if path.hasPrefix("/") { return URL(filePath: path, directoryHint: .isDirectory) }
        }
        return .desktopDirectory
    }

    func scan(shots: URL?, movies: URL, refresh: Bool) -> (screenshots: Listing, recordings: Listing) {
        if let shots {
            screenshots = snapshot(in: shots, movie: false, previous: refresh ? nil : screenshots)
        } else {
            screenshots = nil
        }
        recordings = snapshot(in: movies, movie: true, previous: refresh ? nil : recordings)
        return (screenshots?.listing ?? Listing(), recordings?.listing ?? Listing())
    }

    private func snapshot(in folder: URL, movie: Bool, previous: Snapshot?) -> Snapshot? {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
            let modified = attributes[.modificationDate] as? Date ?? .now
            if let previous, previous.folder == folder, previous.modified == modified { return previous }
            let keys: Set<URLResourceKey> = [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
            ]
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            )
            let items = urls.compactMap { url -> HistoryItem? in
                let ext = url.pathExtension.lowercased()
                guard movie ? ["mp4", "mov", "m4v"].contains(ext) : Self.isScreenshot(url),
                      let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) > 0,
                      !(values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded),
                      let date = values.contentModificationDate else { return nil }
                return HistoryItem(content: movie ? .recording(url) : .screenshot(url), date: date)
            }
            let recent = items.sorted { $0.date > $1.date }.prefix(60)
            return Snapshot(folder: folder, modified: modified, listing: Listing(items: Array(recent)))
        } catch {
            if movie && (error as? CocoaError)?.code == .fileReadNoSuchFile { return nil }
            return Snapshot(folder: folder, modified: .distantPast, listing: Listing(inaccessible: true))
        }
    }

    static func isScreenshot(_ file: URL) -> Bool {
        guard ["png", "jpg", "jpeg", "heic", "tiff", "tif"].contains(file.pathExtension.lowercased()) else {
            return false
        }
        // Finder's metadata survives a rename, even in an unindexed folder. Also handle
        // files moved through a service that stripped the original extended attributes.
        if getxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, XATTR_NOFOLLOW) > 0 {
            return true
        }
        let name = file.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        return ["screenshot ", "screen shot ", "снимок экрана ", "скриншот "].contains(where: name.hasPrefix)
    }
}
