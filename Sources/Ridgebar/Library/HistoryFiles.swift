import Foundation

/// Keep references only. Never copy, move or remove the user's source media.
actor HistoryFiles {
    // Unchanged folders return the same immutable listing so the UI can skip an entire merge.
    final class Listing: Sendable {
        static let empty = Listing()
        let items: [HistoryItem]
        let inaccessible: Bool

        init(items: [HistoryItem] = [], inaccessible: Bool = false) {
            self.items = items
            self.inaccessible = inaccessible
        }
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
        return (screenshots?.listing ?? .empty, recordings?.listing ?? .empty)
    }

    private func snapshot(in folder: URL, movie: Bool, previous: Snapshot?) -> Snapshot? {
        guard !Task.isCancelled else { return previous }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
            let modified = attributes[.modificationDate] as? Date ?? .now
            if let previous, previous.folder == folder, previous.modified == modified { return previous }
            let keys: Set<URLResourceKey> = [
                .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                .fileIdentifierKey, .attributeModificationDateKey,
                .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
            ]
            let urls = try FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            )
            var recent = [HistoryItem]()
            for url in urls {
                guard !Task.isCancelled else { return previous }
                guard movie ? ["mp4", "mov", "m4v"].contains(url.pathExtension.lowercased()) : Self.isScreenshot(url),
                      let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? 0) > 0,
                      !(values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded),
                      let date = values.contentModificationDate else { continue }
                if recent.count == 60, let oldest = recent.last, date <= oldest.date { continue }
                let stamp = HistoryItem.FileStamp(
                    identifier: values.fileIdentifier, attributesChanged: values.attributeModificationDate,
                    size: values.fileSize)
                let item = HistoryItem(content: movie ? .recording(url) : .screenshot(url), date: date, stamp: stamp)
                let index = recent.firstIndex { $0.date < date } ?? recent.endIndex
                recent.insert(item, at: index)
                if recent.count > 60 { recent.removeLast() }
            }
            return Snapshot(folder: folder, modified: modified, listing: Listing(items: recent))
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
        let name = file.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()
        if ["screenshot ", "screen shot ", "снимок экрана ", "скриншот "].contains(where: name.hasPrefix) {
            return true
        }
        return getxattr(file.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, XATTR_NOFOLLOW) > 0
    }
}
