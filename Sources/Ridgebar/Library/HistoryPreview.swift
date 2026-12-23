import AppKit
import AVFoundation
import ImageIO

/// A row only needs a small preview. Decode off the main actor and never write thumbnails to disk.
struct HistoryPreview: Sendable {
    let image: CGImage?
    let detail: String

    @concurrent static func load(_ item: HistoryItem) async -> HistoryPreview? {
        switch item.content {
        case .screenshot(let url):
            return still(CGImageSourceCreateWithURL(url as CFURL, nil))
        case .clip(let clip):
            guard case .image(let bytes, _) = clip.payload else { return nil }
            return still(CGImageSourceCreateWithData(bytes as CFData, nil))
        case .recording(let url):
            let asset = AVURLAsset(url: url)
            guard let duration = try? await asset.load(.duration), duration.seconds.isFinite,
                  duration.seconds >= 0, !Task.isCancelled else { return nil }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.maximumSize = CGSize(width: 192, height: 128)
            generator.appliesPreferredTrackTransform = true
            let frame = try? await generator.image(at: .zero)
            let seconds = Int(duration.seconds.rounded())
            let time = String(format: "%d:%02d", seconds / 60, seconds % 60)
            return HistoryPreview(image: frame?.image, detail: item.subtitle + " · " + time)
        }
    }

    private static func still(_ source: CGImageSource?) -> HistoryPreview? {
        guard let source,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 192,
            kCGImageSourceShouldCacheImmediately: true
        ]
        let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        return HistoryPreview(image: image, detail: "\(width) × \(height)")
    }

    /// Only read built-in macOS resources for demo previews. Nothing is bundled from the user's Mac.
    @MainActor static func example(_ item: HistoryItem) -> NSImage? {
        let name: String
        switch item.content {
        case .screenshot(let url): name = url.lastPathComponent == "Screenshot.png" ? "Big Sur Light" : "Big Sur Graphic Light"
        case .recording: name = "Big Sur Mountains"
        case .clip(let clip):
            let app = clip.bundleID == "com.apple.Notes" ? "/System/Applications/Notes.app" : "/Applications/Safari.app"
            return NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: app).resolvingSymlinksInPath().path)
        }
        return NSImage(contentsOfFile: "/System/Library/Desktop Pictures/.thumbnails/\(name).heic")
    }
}
