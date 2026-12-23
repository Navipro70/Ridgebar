import AppKit
import Observation

@Observable @MainActor
final class HistoryStore {
    let demo: Bool
    @ObservationIgnored var openHistory: (() -> Void)?
    private(set) var items: [HistoryItem] = []
    private(set) var clipboardEnabled = false
    private(set) var screenshotsEnabled = false
    private(set) var screenshotFolder: URL?
    private(set) var clipboardBlocked = false
    private(set) var screenshotsBlocked = false
    private(set) var recordingsBlocked = false
    private(set) var storageError = false
    private(set) var feedback: (id: String, success: Bool)?

    @ObservationIgnored private var clips: [HistoryClip] = []
    @ObservationIgnored private var screenshots = HistoryFiles.Listing.empty
    @ObservationIgnored private var recordings = HistoryFiles.Listing.empty
    @ObservationIgnored private var previews = HistoryPreviewCache()
    @ObservationIgnored private var pasteboard = Clipboard()
    @ObservationIgnored private let media = HistoryFiles()
    @ObservationIgnored private var archive: ClipArchive?
    @ObservationIgnored private var clipWork: Task<Void, Never>?
    @ObservationIgnored private var changeID = UUID()
    @ObservationIgnored private var fileWork: Task<Void, Never>?
    @ObservationIgnored private var monitoring: Task<Void, Never>?
    @ObservationIgnored private var clipboardWatch: Task<Void, Never>?
    @ObservationIgnored private var resetFeedback: Task<Void, Never>?

    private enum Key {
        static let clipboard = "history.clipboard"
        static let screenshots = "history.screenshots"
        static let folder = "history.screenshotFolder"
    }

    init(demo: Bool) {
        self.demo = demo
        if demo {
            clipboardEnabled = true
            screenshotsEnabled = true
            loadExamples()
            return
        }
        let defaults = UserDefaults.standard
        clipboardEnabled = defaults.bool(forKey: Key.clipboard)
        screenshotsEnabled = defaults.bool(forKey: Key.screenshots)
        screenshotFolder = defaults.url(forKey: Key.folder) ?? HistoryFiles.systemScreenshotFolder
        archive = ClipArchive(folder: URL.applicationSupportDirectory.appending(path: "Ridgebar/Clipboard"))
    }

    func start() {
        guard !demo, monitoring == nil else { return }
        refresh()
        monitoring = Task { [weak self] in
            var count = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
                guard let self else { return }
                count += 1
                if self.fileWork == nil { self.scan(refresh: count.isMultiple(of: 12)) }
                if count.isMultiple(of: 12), !self.clips.isEmpty { self.update(.expire) }
            }
        }
        monitorClipboard()
    }

    func stop() {
        monitoring?.cancel()
        monitoring = nil
        clipboardWatch?.cancel()
        clipboardWatch = nil
        fileWork?.cancel()
        fileWork = nil
        resetFeedback?.cancel()
        feedback = nil
        previews.retain([])
        // Let queued writes, especially a requested clear, finish in order.
    }

    func refresh() {
        guard !demo else { return }
        if clipWork == nil || storageError { update(.reload) }
        scan(refresh: true)
    }

    func setClipboard(_ enabled: Bool) {
        clipboardEnabled = enabled
        guard !demo else { return }
        UserDefaults.standard.set(enabled, forKey: Key.clipboard)
        monitorClipboard()
    }

    func setScreenshots(_ enabled: Bool, folder: URL? = nil) {
        screenshotsEnabled = enabled
        if !demo && !enabled {
            screenshotsBlocked = false
            screenshots = .empty
        }
        rebuild()
        guard !demo else { return }
        if let folder, folder.isFileURL {
            screenshotFolder = folder
            UserDefaults.standard.set(folder, forKey: Key.folder)
        }
        UserDefaults.standard.set(enabled, forKey: Key.screenshots)
        scan(refresh: true)
    }

    func clearClipboard() {
        clips = []
        rebuild()
        if !demo && clipboardEnabled { pasteboard.reset(.general) }
        update(.clear)
    }

    func delete(_ clip: HistoryClip) {
        clips.removeAll { $0.id == clip.id }
        rebuild()
        update(.delete(clip.id))
    }

    func addRecording(_ url: URL) {
        guard !demo, url.isFileURL else { return }
        fileWork?.cancel()
        let movie = HistoryItem(content: .recording(url), date: .now)
        recordings = HistoryFiles.Listing(items: [movie] + recordings.items.filter { $0.id != movie.id })
        rebuild()
        scan(refresh: true)
    }

    func copy(_ item: HistoryItem) {
        let success = demo || pasteboard.write(item, to: .general)
        flash(item, success: success)
    }

    func preview(for item: HistoryItem) async -> HistoryPreview? {
        guard !demo, !Task.isCancelled else { return nil }
        if let cached = previews.preview(for: item) { return cached }
        let revision = item.revision
        guard let result = await HistoryPreview.load(item), !Task.isCancelled,
              items.contains(where: { $0.revision == revision }) else { return nil }
        if result.image != nil { previews.insert(result, for: item) }
        return result
    }

    func reveal(_ item: HistoryItem) {
        if demo { return flash(item, success: true) }
        let files = item.files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return flash(item, success: false) }
        NSWorkspace.shared.activateFileViewerSelecting(files)
    }

    func openRecording(_ item: HistoryItem) {
        guard case .recording(let url) = item.content else { return }
        if demo { return flash(item, success: true) }
        if !NSWorkspace.shared.open(url) { flash(item, success: false) }
    }

    private func flash(_ item: HistoryItem, success: Bool) {
        resetFeedback?.cancel()
        feedback = (item.id, success)
        resetFeedback = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
            self?.feedback = nil
        }
    }

    private func monitorClipboard() {
        clipboardWatch?.cancel()
        clipboardBlocked = false
        guard monitoring != nil, clipboardEnabled else { return }
        pasteboard.reset(.general)
        clipboardBlocked = pasteboard.needsPermission
        clipboardWatch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(650)) } catch { break }
                guard let self else { return }
                let board = NSPasteboard.general
                guard self.pasteboard.needsPermission || self.pasteboard.changed(board) else { continue }
                let source = self.pasteboard.needsPermission ? nil : NSWorkspace.shared.frontmostApplication
                if let clip = self.pasteboard.poll(board, app: source?.localizedName ?? "", bundleID: source?.bundleIdentifier) {
                    self.update(.insert(clip))
                }
                self.clipboardBlocked = self.pasteboard.needsPermission
            }
        }
    }

    private func update(_ change: ClipArchive.Change) {
        guard let archive else { return }
        let previous = clipWork
        let id = UUID()
        changeID = id
        clipWork = Task { [weak self] in
            await previous?.value
            do {
                let saved = try await archive.apply(change)
                // A pending clear/delete must not be undone by an earlier read finishing late.
                guard let self, self.changeID == id else { return }
                self.clips = saved
                self.storageError = false
                self.rebuild()
            } catch {
                self?.storageError = true
            }
        }
    }

    private func scan(refresh: Bool) {
        fileWork?.cancel()
        let folder = screenshotsEnabled ? screenshotFolder : nil
        fileWork = Task { [weak self, media] in
            let movies = URL.moviesDirectory.appending(path: "Ridgebar")
            let result = await media.scan(shots: folder, movies: movies, sounds: Recorder.audioFolder, refresh: refresh)
            guard !Task.isCancelled, let self else { return }
            self.fileWork = nil
            guard self.screenshots !== result.screenshots || self.recordings !== result.recordings else { return }
            self.screenshotsBlocked = result.screenshots.inaccessible
            self.recordingsBlocked = result.recordings.inaccessible
            self.screenshots = result.screenshots
            self.recordings = result.recordings
            self.rebuild()
        }
    }

    private func rebuild() {
        let saved = clips.map { HistoryItem(content: .clip($0), date: $0.date) }
        let visibleShots = screenshotsEnabled ? screenshots.items : []
        let combined = (visibleShots + recordings.items + saved).sorted { $0.date > $1.date }
        if !items.elementsEqual(combined, by: { $0.revision == $1.revision }) {
            previews.retain(combined)
            items = combined
        }
    }

    private func loadExamples() {
        let now = Date()
        let root = URL(filePath: "/Demo", directoryHint: .isDirectory)
        screenshots = HistoryFiles.Listing(items: [
            HistoryItem(content: .screenshot(root.appending(path: "Screenshot.png")), date: now),
            HistoryItem(content: .screenshot(root.appending(path: "Desktop screenshot.png")), date: now - 1260)
        ])
        recordings = HistoryFiles.Listing(items: [
            HistoryItem(content: .recording(root.appending(path: "Recording.mp4")), date: now - 360)
        ])
        clips = [
            HistoryClip(date: now - 120, app: L("Notes"), bundleID: "com.apple.Notes", payload: .text(L("Design notes for Friday"))),
            HistoryClip(date: now - 480, app: "Safari", bundleID: "com.apple.Safari", payload: .text("developer.apple.com/design"))
        ]
        rebuild()
    }
}
