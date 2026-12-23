import AppKit
import Testing
@testable import Ridgebar

struct LibraryTests {
    private let files = FileManager.default
    private let now = Date(timeIntervalSince1970: 1_798_500_000)

    private func temporaryFolder() throws -> URL {
        let url = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func sample(_ payload: HistoryClip.Payload, age: Double = 0) -> HistoryClip {
        HistoryClip(date: now - age, app: "Notes", bundleID: nil, payload: payload)
    }

    @Test func archiveIsPrivateDeduplicatedAndClearPreservesOriginals() async throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let folder = root.appending(path: "Ridgebar/Clipboard")
        let original = root.appending(path: "design.txt")
        try Data("sample".utf8).write(to: original)
        let archive = ClipArchive(folder: folder)
        let copy = sample(.files([original]))
        _ = try await archive.apply(.insert(sample(.files([original]), age: 20)), at: now)
        let items = try await archive.apply(.insert(copy), at: now)
        #expect(items == [copy])
        let records = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(records.count == 1)
        let attrs = try files.attributesOfItem(atPath: folder.path)
        #expect(attrs[.posixPermissions] as? Int == 0o700)
        let record = try #require(records.first)
        let fileAttrs = try files.attributesOfItem(atPath: record.path)
        #expect(fileAttrs[.posixPermissions] as? Int == 0o600)
        let restarted = ClipArchive(folder: folder)
        let restored = try await restarted.apply(.reload, at: now)
        #expect(restored == [copy])
        _ = try await restarted.apply(.clear)
        #expect(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
        #expect(files.fileExists(atPath: original.path))
    }

    @Test func expiryAndDeleteRemoveDiskRecords() async throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let folder = root.appending(path: "Ridgebar/Clipboard")
        let archive = ClipArchive(folder: folder)
        let first = sample(.text("first"), age: ClipArchive.lifetime - 1)
        let second = sample(.image(Data([1, 2, 3]), format: .png))
        _ = try await archive.apply(.insert(first), at: now)
        _ = try await archive.apply(.insert(second), at: now)
        let survivors = try await archive.apply(.expire, at: now + 60)
        #expect(survivors == [second])
        _ = try await archive.apply(.delete(second.id), at: now + 60)
        #expect(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func archiveRejectsRedirectedStorage() async throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let folder = root.appending(path: "Ridgebar")
        let target = root.appending(path: "other")
        try files.createDirectory(at: target, withIntermediateDirectories: false)
        try files.createSymbolicLink(at: folder, withDestinationURL: target)
        let archive = ClipArchive(folder: folder.appending(path: "Clipboard"))
        await #expect(throws: CocoaError.self) {
            _ = try await archive.apply(.insert(sample(.text("private"))), at: now)
        }
        #expect(try files.contentsOfDirectory(atPath: target.path).isEmpty)
    }

    @Test func renamedScreenshotKeepsItsCaptureAttribute() throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let url = root.appending(path: "cover.png")
        try Data([1]).write(to: url)
        #expect(!HistoryFiles.isScreenshot(url))
        let attribute = "com.apple.metadata:kMDItemIsScreenCapture"
        let value = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        let result = value.withUnsafeBytes { bytes in
            setxattr(url.path, attribute, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        try #require(result == 0)
        #expect(HistoryFiles.isScreenshot(url))
    }

    @Test func retentionByCountAndBytes() {
        let many = (0..<105).map { sample(.text("item \($0)"), age: Double($0)) }
        #expect(ClipArchive.trim(many, at: now) == Array(many.prefix(100)))
        let bytes = 16 * 1024 * 1024
        let images = [UInt8(0), 1].map { sample(.image(Data(repeating: $0, count: bytes), format: .tiff)) }
        #expect(ClipArchive.trim(images + [sample(.text("older"))], at: now) == images)
        #expect(!HistoryClip.Payload.text(String(repeating: "x", count: 131_073)).supported)
        #expect(!HistoryClip.Payload.files([URL(string: "https://example.com/doc")!]).supported)
        #expect(!HistoryClip.Payload.files([URL(string: "file://untrusted/test")!]).supported)
    }

    @MainActor @Test func clipboardOnlyCapturesNewUnmarkedItemsAndIgnoresOwnWrites() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var watcher = Clipboard()
        func read() -> HistoryClip? { watcher.poll(board, app: "Test", bundleID: "test.library") }
        board.clearContents()
        board.setString("before opt-in", forType: .string)
        watcher.reset(board)
        #expect(read() == nil)
        for marker in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                       "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"] {
            board.clearContents()
            board.setString("ignored", forType: .string)
            board.setData(Data(), forType: .init(marker))
            #expect(read() == nil)
        }
        board.clearContents()
        board.setString("ignored", forType: .string)
        #expect(watcher.poll(board, app: "Passwords", bundleID: "com.apple.Passwords") == nil)
        board.clearContents()
        board.setString("test copy", forType: .string)
        let captured = try #require(read())
        #expect(captured.payload == .text("test copy"))
        #expect(read() == nil)
        let item = HistoryItem(content: .clip(captured), date: now)
        let success = watcher.write(item, to: board)
        #expect(success)
        #expect(board.string(forType: .string) == "test copy")
        #expect(read() == nil)
    }

    @Test func fileDiscoveryIsScopedAndReportsMissingFolders() async throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let movies = root.appending(path: "Movies")
        let scanner = HistoryFiles()
        let unavailable = await scanner.scan(shots: movies, movies: movies, refresh: true)
        #expect(unavailable.screenshots.inaccessible)
        #expect(!unavailable.recordings.inaccessible)
        try files.createDirectory(at: movies, withIntermediateDirectories: false)
        let image = root.appending(path: "Screenshot 2026-01-03.png")
        let russian = root.appending(path: "Снимок экрана 2026-01-03.png")
        let movie = movies.appending(path: "Demo.MP4")
        for url in [image, russian, movie, root.appending(path: "unrelated.png"), movies.appending(path: ".in-progress.mp4")] {
            try Data([1]).write(to: url)
        }
        try files.createSymbolicLink(at: root.appending(path: "Screenshot alias.png"), withDestinationURL: image)
        let listing = await scanner.scan(shots: root, movies: movies, refresh: true)
        let names = listing.screenshots.items.flatMap(\.files).map(\.lastPathComponent)
        #expect(Set(names) == Set([image.lastPathComponent, russian.lastPathComponent]))
        #expect(listing.recordings.items.flatMap(\.files).map(\.lastPathComponent) == [movie.lastPathComponent])
        let off = await scanner.scan(shots: nil, movies: movies, refresh: false)
        #expect(off.screenshots.items.isEmpty)
    }

    @Test func mediaRefreshHonorsInPlaceChangesAndKeepsOnlyNewestFiles() async throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        for i in 0..<90 {
            let file = root.appending(path: "Screenshot \(i).png")
            try Data([1]).write(to: file)
            try files.setAttributes([.modificationDate: now + Double(i)], ofItemAtPath: file.path)
        }
        let scanner = HistoryFiles()
        let initial = await scanner.scan(shots: root, movies: root, refresh: true)
        #expect(initial.screenshots.items.map(\.date) == (30..<90).reversed().map { now + Double($0) })
        let unchanged = await scanner.scan(shots: root, movies: root, refresh: false)
        #expect(unchanged.screenshots === initial.screenshots)
        #expect(unchanged.recordings === initial.recordings)
        let file = root.appending(path: "Screenshot 0.png")
        try files.setAttributes([.modificationDate: now + 100], ofItemAtPath: file.path)
        let refreshed = await scanner.scan(shots: root, movies: root, refresh: true)
        #expect(refreshed.screenshots.items.first?.date == now + 100)
        #expect(refreshed.screenshots.items.count == 60)
    }

    @Test func replacingAFileWhilePreservingDateAndSizeInvalidatesItsPreview() async throws {
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let scanner = HistoryFiles()
        let file = root.appending(path: "Screenshot demo.png")
        func replace(_ byte: UInt8) async throws -> HistoryItem {
            try Data([byte]).write(to: file, options: .atomic)
            try files.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
            let listing = await scanner.scan(shots: root, movies: root, refresh: true)
            return try #require(listing.screenshots.items.first)
        }
        var cache = HistoryPreviewCache()
        let original = try await replace(1)
        cache.insert(HistoryPreview(image: nil, detail: "original"), for: original)
        let replacement = try await replace(2)
        #expect(original.id == replacement.id && original.date == replacement.date)
        #expect(cache.preview(for: replacement) == nil)
        cache.retain([replacement])
        #expect(cache.preview(for: original) == nil)
    }

    @Test func previewCacheIsBoundedAndDropsRemovedAndModifiedItems() {
        var cache = HistoryPreviewCache(limit: 2)
        func photo(_ name: String, _ date: Date) -> HistoryItem {
            HistoryItem(content: .screenshot(URL(filePath: "/Demo/\(name).png")), date: date)
        }
        let first = photo("first", now)
        let second = photo("second", now)
        let third = photo("third", now)
        let updated = photo("first", now + 30)
        cache.insert(HistoryPreview(image: nil, detail: "first"), for: first)
        cache.insert(HistoryPreview(image: nil, detail: "second"), for: second)
        #expect(cache.preview(for: first)?.detail == "first")
        #expect(cache.preview(for: updated) == nil)
        cache.insert(HistoryPreview(image: nil, detail: "third"), for: third)
        #expect(cache.preview(for: second) == nil)
        #expect(cache.preview(for: third)?.detail == "third")
        cache.retain([updated])
        #expect(cache.preview(for: first) == nil)
        #expect(cache.preview(for: third) == nil)
    }

    @MainActor @Test func fileAndImageCopiesRoundTripInAPrivatePasteboard() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let root = try temporaryFolder()
        defer { try? files.removeItem(at: root) }
        let urls = ["one.txt", "two files.txt"].map { root.appending(path: $0) }
        for url in urls { try Data([1]).write(to: url) }
        var watcher = Clipboard()
        watcher.reset(board)
        board.clearContents()
        board.writeObjects(urls.map { $0 as NSURL })
        let captured = watcher.poll(board, app: "Test", bundleID: nil)
        #expect(captured?.payload == .files(urls))
        let bytes = Data([0x89, 0x50, 0x4e, 0x47])
        board.clearContents()
        board.setData(bytes, forType: .png)
        let imageClip = watcher.poll(board, app: "Test", bundleID: nil)
        let image = try #require(imageClip)
        #expect(image.payload == .image(bytes, format: .png))
        let success = watcher.write(HistoryItem(content: .clip(image), date: now), to: board)
        #expect(success)
        #expect(board.data(forType: .png) == bytes)
    }

    @Test func filtersIncludeFullTextAndFilenames() {
        let clip = sample(.text(String(repeating: "a", count: 240) + " résumé"))
        let item = HistoryItem(content: .clip(clip), date: now - 60)
        #expect(item.matches(.all, query: "Notes"))
        #expect(item.matches(.clipboard, query: "RÉSUMÉ"))
        #expect(!item.matches(.screenshots, query: ""))
        #expect(item.group(at: now) == .recent)
        let movie = HistoryItem(content: .recording(URL(filePath: "/Demo/Ridge.mp4")), date: now - 86400)
        #expect(movie.matches(.recordings, query: "ridge"))
        #expect(movie.group(at: now) == .yesterday)
    }

    @MainActor @Test func demoRowsAreSelfContained() {
        let store = HistoryStore(demo: true)
        store.start()
        #expect(store.items.prefix(3).map(\.category) == [.screenshots, .clipboard, .recordings])
        store.clearClipboard()
        #expect(store.items.allSatisfy { $0.category != .clipboard })
        store.setScreenshots(false)
        #expect(store.items.map(\.category) == [.recordings])
        store.setScreenshots(true)
        #expect(store.items.count == 3)
        store.stop()
    }
}
