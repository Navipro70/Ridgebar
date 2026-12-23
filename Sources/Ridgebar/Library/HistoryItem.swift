import Foundation

struct HistoryClip: Codable, Equatable, Sendable {
    enum Payload: Codable, Equatable, Sendable {
        case text(String)
        case files([URL])
        case image(Data, format: ImageFormat)

        enum ImageFormat: String, Codable, Sendable {
            case png, tiff
        }

        var byteCount: Int {
            switch self {
            case .text(let text): text.utf8.count
            case .files(let urls): urls.reduce(0) { $0 + $1.absoluteString.utf8.count }
            case .image(let bytes, _): bytes.count
            }
        }

        var supported: Bool {
            switch self {
            case .text(let text):
                byteCount <= 128 * 1024 && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .files(let urls):
                !urls.isEmpty && urls.count <= 32 && byteCount <= 128 * 1024
                    && urls.allSatisfy { $0.isFileURL && ($0.host ?? "").isEmpty && $0.path.hasPrefix("/") }
            case .image(let bytes, _):
                !bytes.isEmpty && bytes.count <= 16 * 1024 * 1024
            }
        }
    }

    var id = UUID()
    var date = Date()
    let app: String
    let bundleID: String?
    let payload: Payload
}

enum HistoryFilter: CaseIterable {
    case all, screenshots, recordings, clipboard

    var label: String {
        switch self {
        case .all: L("All")
        case .screenshots: L("Screenshots")
        case .recordings: L("Recordings")
        case .clipboard: L("Clipboard")
        }
    }
}

struct HistoryItem: Identifiable, Sendable {
    enum Content: Sendable {
        case screenshot(URL)
        case recording(URL)
        case clip(HistoryClip)
    }

    // A replacement may have the same path, size and modification date as its predecessor.
    struct FileStamp: Hashable, Sendable {
        let identifier: UInt64?
        let attributesChanged: Date?
        let size: Int?
    }

    struct Revision: Hashable, Sendable {
        let id: String
        let date: Date
        let stamp: FileStamp?
    }

    let content: Content
    let date: Date
    var stamp: FileStamp? = nil
    var revision: Revision { Revision(id: id, date: date, stamp: stamp) }

    var id: String {
        switch content {
        case .screenshot(let url), .recording(let url): url.path
        case .clip(let clip): clip.id.uuidString
        }
    }

    var category: HistoryFilter {
        switch content {
        case .screenshot: .screenshots
        case .recording: .recordings
        case .clip: .clipboard
        }
    }

    var files: [URL] {
        switch content {
        case .screenshot(let url), .recording(let url): return [url]
        case .clip(let clip):
            if case .files(let urls) = clip.payload { return urls }
            return []
        }
    }

    var isAudio: Bool {
        if case .recording(let url) = content { return url.pathExtension.lowercased() == "m4a" }
        return false
    }

    var title: String {
        switch content {
        case .screenshot: return L("Screenshot")
        case .recording: return isAudio ? L("Audio recording") : L("Screen recording")
        case .clip(let clip):
            switch clip.payload {
            case .text(let text):
                return text.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            case .files(let urls):
                let first = urls.first?.lastPathComponent ?? L("Files")
                return urls.count > 1 ? "\(first) +\(urls.count - 1)" : first
            case .image: return L("Clipboard image")
            }
        }
    }

    var subtitle: String {
        switch content {
        case .screenshot(let url): url.lastPathComponent
        case .recording(let url): url.pathExtension.uppercased()
        case .clip(let clip): clip.app.isEmpty ? L("Clipboard") : L("Clipboard") + " · " + clip.app
        }
    }

    func matches(_ filter: HistoryFilter, query: String) -> Bool {
        guard filter == .all || filter == category else { return false }
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty || title.localizedStandardContains(query)
            || subtitle.localizedStandardContains(query)
            || files.contains(where: { $0.lastPathComponent.localizedStandardContains(query) }) {
            return true
        }
        if case .clip(let clip) = content, case .text(let text) = clip.payload {
            return text.localizedStandardContains(query)
        }
        return false
    }

    func relativeTime(to now: Date) -> String {
        let interval = max(0, Int(now.timeIntervalSince(date)))
        switch interval {
        case 0..<60: return L("Now")
        case 60..<3600: return "\(interval / 60)" + L("m")
        case 3600..<86400: return "\(interval / 3600)" + L("h")
        default: return date.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    enum Group: CaseIterable {
        case recent, today, yesterday, older

        var label: String {
            switch self {
            case .recent: L("Last hour")
            case .today: L("Today")
            case .yesterday: L("Yesterday")
            case .older: L("Earlier")
            }
        }
    }

    func group(at now: Date, calendar: Calendar = .current) -> Group {
        if now.timeIntervalSince(date) < 3600 { return .recent }
        if calendar.isDate(date, inSameDayAs: now) { return .today }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) { return .yesterday }
        return .older
    }
}
