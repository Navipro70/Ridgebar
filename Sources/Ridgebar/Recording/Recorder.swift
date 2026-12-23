import AVFoundation
@preconcurrency import ScreenCaptureKit
import SwiftUI

// The stream and finalization use the same serial queue. Only that queue touches sink after init.
private final class FrameWriter: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "Ridgebar.encoder")
    private var sink: MovieSink?
    let url: URL

    init(url: URL, configuration: SCStreamConfiguration, audio: RecordingAudio) throws {
        self.url = url
        sink = try MovieSink(
            url: url, width: configuration.width, height: configuration.height, fps: 30, source: audio)
    }
    func finish(at end: CMTime) async -> Bool {
        await withCheckedContinuation { result in
            queue.async { [self] in
                guard let sink else {
                    result.resume(returning: false)
                    return
                }
                self.sink = nil
                sink.finish(at: end) { result.resume(returning: $0) }
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio || type == .microphone {
            if sb.isValid && sb.dataReadiness == .ready { sink?.appendAudio(sb) }
            return
        }
        // only frames with new pixels; idle frames carry no image
        guard type == .screen, sb.isValid,
            let info =
                (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
            let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete
        else { return }
        sink?.append(sb)
    }

}

@MainActor final class Recorder: NSObject, ObservableObject, SCStreamDelegate {
    enum Phase { case idle, picking, ready, starting, recording, stopping }
    @Published private(set) var phase: Phase = .idle { didSet { onChange?() } }
    @Published var audio: RecordingAudio = .silent
    @Published private(set) var target: CaptureTarget?
    static let folder = URL.moviesDirectory.appending(path: "Ridgebar", directoryHint: .isDirectory)
    static let maxSide: CGFloat = 1920
    static let fps: Int32 = 30
    private var bar: CaptureBarPanel?
    private var frameWindow: NSWindow?
    private var stream: SCStream?
    private var writer: FrameWriter?
    private var started = Date()
    var onChange: (() -> Void)?
    var onSaved: ((URL) -> Void)?
    var elapsedText: String {
        let n = max(0, Int(-started.timeIntervalSinceNow))
        return String(format: "%02d:%02d", n / 60, n % 60)
    }

    /// opens the capture bar in `mode`; Area and Window ask for the area or window first
    func prepare(_ mode: CaptureMode, screen: NSScreen) {
        guard phase == .idle else { return }
        audio = .silent
        pick(mode, screen: screen, fallback: nil)
    }

    /// switches the mode from the bar
    func choose(_ mode: CaptureMode) {
        guard phase == .ready else { return }
        let screen = currentScreen()
        if mode == .screen {
            setReady(.screen(screen))
            return
        }
        pick(mode, screen: screen, fallback: target)
    }

    private func pick(_ mode: CaptureMode, screen: NSScreen, fallback: CaptureTarget?) {
        phase = .picking
        let back = { [weak self] in
            guard let self else { return }
            if let fallback { self.setReady(fallback) } else { self.cancel() }
        }
        switch mode {
        case .screen:
            setReady(.screen(screen))
        case .area:
            hideOverlays()
            AreaPicker.pick(on: screen) { [weak self] rect in
                if let rect { self?.setReady(.area(screen, rect)) } else { back() }
            }
        case .window:
            hideOverlays()
            WindowChooser.show(onError: { [weak self] in self?.fail($0) }) { [weak self] item in
                if let item {
                    self?.setReady(.window(item.id, item.frame))
                } else {
                    back()
                }
            }
        }
    }

    private func setReady(_ t: CaptureTarget) {
        target = t
        phase = .ready
        showBar(on: screen(of: t))
        switch t {
        case .screen:
            frameWindow?.orderOut(nil)
            frameWindow = nil
        case .area(_, let r): showFrame(r, dashed: true)
        case .window(_, let r): showFrame(r, dashed: false)
        }
        NSApp.activate()
        bar?.makeKey()  // Return starts, Esc cancels
    }

    func cancel() {
        guard phase == .ready || phase == .picking else { return }
        hideOverlays()
        target = nil
        phase = .idle
    }

    private func currentScreen() -> NSScreen {
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            ?? NSScreen.screens[0]
    }
    private func screen(of t: CaptureTarget) -> NSScreen {
        switch t {
        case .screen(let s), .area(let s, _): return s
        case .window(_, let r):
            return NSScreen.screens.max { $0.frame.intersection(r).area < $1.frame.intersection(r).area }
                ?? currentScreen()
        }
    }

    func start() {
        guard phase == .ready, let target else { return }
        phase = .starting
        Task {
            do { try await begin(target) } catch { fail(error) }
        }
    }
    private func begin(_ target: CaptureTarget) async throws {
        if audio == .microphone {
            guard await AVCaptureDevice.requestAccess(for: .audio),
                AVCaptureDevice.default(for: .audio) != nil
            else {
                throw NSError(
                    domain: "Ridgebar", code: 5,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            L("Check microphone access in System Settings or select another audio source.")
                    ])
            }
        }
        try? await Task.sleep(nanoseconds: 120_000_000)  // let the bar redraw before the first frame
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let cfg = SCStreamConfiguration()
        let filter: SCContentFilter
        var pixels: CGSize

        switch target {
        case .screen(let screen), .area(let screen, _):
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw NSError(
                    domain: "Ridgebar", code: 1, userInfo: [NSLocalizedDescriptionKey: L("Screen not found")])
            }
            // our bar, frame, popover and widget never end up in the video
            let pid = ProcessInfo.processInfo.processIdentifier
            filter = SCContentFilter(
                display: display,
                excludingWindows: content.windows.filter { $0.owningApplication?.processID == pid })
            let scale = screen.backingScaleFactor
            if case .area(_, let rect) = target {
                let src = CGRect(
                    x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width,
                    height: rect.height)
                cfg.sourceRect = src
                pixels = CGSize(width: src.width * scale, height: src.height * scale)
            } else {
                pixels = CGSize(width: CGFloat(display.width) * scale, height: CGFloat(display.height) * scale)
            }
        case .window(let id, _):
            guard let w = content.windows.first(where: { $0.windowID == id }) else {
                throw NSError(
                    domain: "Ridgebar", code: 2,
                    userInfo: [NSLocalizedDescriptionKey: L("The window is gone. Choose another one.")])
            }
            filter = SCContentFilter(desktopIndependentWindow: w)
            let scale = CGFloat(filter.pointPixelScale)
            pixels = CGSize(width: filter.contentRect.width * scale, height: filter.contentRect.height * scale)
        }

        // at most 1920 px on the longer side; small areas keep their size
        let k = min(1, Self.maxSide / max(pixels.width, pixels.height, 1))
        cfg.width = even(pixels.width * k)
        cfg.height = even(pixels.height * k)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: Self.fps)
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        cfg.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        cfg.colorSpaceName = CGColorSpace.sRGB
        cfg.showsCursor = true
        cfg.queueDepth = 6
        let audioOutput = audio.configure(cfg)

        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"

        let name = ".Screen Recording \(f.string(from: Date()))-\(UUID().uuidString.prefix(6)).mp4"
        let output = try FrameWriter(url: Self.folder.appending(path: name), configuration: cfg, audio: audio)
        let session = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            try session.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            if let audioOutput {
                try session.addStreamOutput(output, type: audioOutput, sampleHandlerQueue: output.queue)
            }
            stream = session
            writer = output
            try await session.startCapture()
        } catch {
            _ = await output.finish(at: CMClockGetTime(CMClockGetHostTimeClock()))
            try? FileManager.default.removeItem(at: output.url)
            throw error
        }
        guard phase == .starting else { return }
        started = Date()
        phase = .recording
        resizeBar()
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let identity = ObjectIdentifier(stream)
        Task { @MainActor in
            guard let active = self.stream, ObjectIdentifier(active) == identity else { return }
            self.stop(interruption: error)
        }
    }

    func stop(interruption: Error? = nil) {
        guard phase == .recording || (phase == .starting && interruption != nil),
            let stream, let writer
        else { return }
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        phase = .stopping
        hideOverlays()
        Task {
            if interruption == nil { try? await stream.stopCapture() }
            guard await writer.finish(at: end) else {
                try? FileManager.default.removeItem(at: writer.url)
                fail(interruption ?? CocoaError(.fileWriteUnknown))
                return
            }
            do {
                let file = try RecordingFiles.complete(writer.url)
                RecordingFiles.register(file)
                onSaved?(file)
                NSWorkspace.shared.activateFileViewerSelecting([file])
                reset()
            } catch { fail(error) }
        }
    }

    private func reset() {
        hideOverlays()
        stream = nil
        writer = nil
        target = nil
        phase = .idle
    }

    private func fail(_ error: Error) {
        reset()
        let alert = NSAlert(error: error)
        alert.messageText = L("Recording failed")
        NSApp.activate()
        alert.runModal()
    }

    // MARK: overlays (never captured: sharingType = .none, and our windows are excluded)

    private func hideOverlays() {
        bar?.orderOut(nil)
        bar = nil
        frameWindow?.orderOut(nil)
        frameWindow = nil
    }

    private var barSize: NSSize {
        phase == .recording ? NSSize(width: 236, height: 48) : NSSize(width: 606, height: 48)
    }

    private func showBar(on screen: NSScreen) {
        if bar == nil {
            let panel = CaptureBarPanel(
                contentRect: NSRect(origin: .zero, size: barSize),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .statusBar
            panel.isFloatingPanel = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.sharingType = .none
            panel.contentView = NSHostingView(rootView: CaptureBar(recorder: self))
            bar = panel
        }
        let size = barSize
        let vf = screen.visibleFrame
        bar?.setFrame(
            NSRect(
                x: vf.midX - size.width / 2, y: vf.maxY - size.height - 12, width: size.width, height: size.height),
            display: true)
        bar?.orderFrontRegardless()
    }

    /// ready → recording: the bar shrinks around its center
    private func resizeBar() {
        guard let b = bar else { return }
        let size = barSize
        let f = b.frame
        b.setFrame(
            NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height),
            display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func showFrame(_ rect: CGRect, dashed: Bool) {
        frameWindow?.orderOut(nil)
        let w = NSWindow(
            contentRect: rect.insetBy(dx: -3, dy: -3), styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .statusBar
        w.backgroundColor = .clear
        w.isOpaque = false
        w.ignoresMouseEvents = true
        w.sharingType = .none
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        w.contentView = NSHostingView(
            rootView:
                RoundedRectangle(cornerRadius: dashed ? 3 : 10)
                .strokeBorder(
                    Color.accentColor, style: StrokeStyle(lineWidth: dashed ? 2 : 3, dash: dashed ? [7, 5] : [])))
        w.orderFrontRegardless()
        frameWindow = w
    }
}

extension CGRect { fileprivate var area: CGFloat { isNull ? 0 : width * height } }
