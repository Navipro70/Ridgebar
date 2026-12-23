import SwiftUI

@MainActor enum Previews {
    static func export(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let model = Dashboard(demo: true)
        let views: [(String, Landscape, Destination)] = [
            ("overview", .sunset, .home), ("night", .night, .home), ("aurora", .aurora, .home),
            ("day", .daylight, .home), ("resources", .night, .resources), ("usage", .night, .usage),
            ("history", .night, .history), ("settings", .night, .settings),
            ("gemini", .sunset, .connect(.gemini)),
        ]
        for (name, sky, page) in views {
            model.previewSky = sky
            model.destination = page
            try render(DashboardView(model: model), name: name, in: directory)
        }
        model.destination = .home
        model.shadeOpen = true
        model.shade.enable(true)
        try render(DashboardView(model: model), name: "shade", in: directory)
        for source in RecordingAudio.allCases {
            model.recorder.audio = source
            try render(
                CaptureBar(recorder: model.recorder, previewMode: source.usesMic ? .audio : .screen).ready
                    .background(Capsule().fill(Color(white: 0.11))).environment(\.colorScheme, .dark),
                name: "audio-" + source.rawValue, in: directory)
        }
    }

    private static func render(_ view: some View, name: String, in directory: URL) throws {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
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
