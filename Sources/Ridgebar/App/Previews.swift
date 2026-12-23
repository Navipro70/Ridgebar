import SwiftUI

@MainActor enum Previews {
    static func export(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = Dashboard(demo: true)
        let views: [(String, Landscape, Destination)] = [
            ("overview", .sunset, .home), ("night", .night, .home), ("aurora", .aurora, .home),
            ("day", .daylight, .home), ("resources", .night, .resources), ("usage", .night, .usage),
            ("history", .night, .history), ("settings", .night, .settings),
        ]
        for (name, sky, page) in views {
            model.previewSky = sky
            model.destination = page
            let host = NSHostingView(rootView: DashboardView(model: model))
            host.frame = CGRect(x: 0, y: 0, width: 416, height: 538)
            let window = NSWindow(
                contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.backgroundColor = .clear
            window.isOpaque = false
            window.contentView = host
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.10))
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw CocoaError(.fileWriteUnknown)
            }
            host.cacheDisplay(in: host.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: directory.appending(path: name + ".png"))
            window.contentView = nil
        }
    }
}
