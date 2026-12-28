import AVFoundation
@preconcurrency import ScreenCaptureKit
import SwiftUI

// The stream and finalization use the same serial queue. Only that queue touches sink after init.
private final class FrameWriter: NSObject, SCStreamOutput, AVCaptureAudioDataOutputSampleBufferDelegate,
    @unchecked Sendable
{
    let queue = DispatchQueue(label: "Ridgebar.encoder")
    private var sink: MovieSink?
    let url: URL

    private var voice: VoiceSession?

    @concurrent static func make(audioOnly: Bool, source: RecordingAudio, width: Int = 0, height: Int = 0)
        async throws -> FrameWriter
    {
        let folder = audioOnly ? Recorder.audioFolder : Recorder.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let stamp = f.string(from: Date()) + "-" + UUID().uuidString.prefix(6)
        let name = audioOnly ? ".Audio Recording \(stamp).m4a" : ".Screen Recording \(stamp).mp4"
        let url = folder.appending(path: name)
        do {
            let sink = try MovieSink(
                url: url, width: width, height: height, fps: 30, source: source, audioOnly: audioOnly)
            return FrameWriter(url: url, sink: sink)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    private init(url: URL, sink: MovieSink) {
        self.url = url
        self.sink = sink
    }

    func startVoice(deviceID: String, interrupted: @escaping @Sendable () -> Void) async throws {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                let session = VoiceSession()
                voice = session
                do {
                    try session.start(deviceID: deviceID, delegate: self, queue: queue, interrupted: interrupted)
                    result.resume()
                } catch { result.resume(throwing: error) }
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection
    ) { if sample.isValid && sample.dataReadiness == .ready { sink?.appendAudio(sample, microphone: true) } }

    func discard() async {
        _ = await finish(at: CMClockGetTime(CMClockGetHostTimeClock()))
        try? FileManager.default.removeItem(at: url)
    }

    func finish(at end: CMTime) async -> (saved: Bool, audioError: Bool) {
        await withCheckedContinuation { result in
            queue.async { [self] in
                voice?.stop()
                voice = nil
                guard let sink else {
                    result.resume(returning: (false, false))
                    return
                }
                self.sink = nil
                sink.finish(at: end, report: { result.resume(returning: ($0, $1)) })
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio || type == .microphone {
            if sb.isValid && sb.dataReadiness == .ready { sink?.appendAudio(sb, microphone: type == .microphone) }
            return
        }
        // only frames with new pixels; idle frames carry no image
        guard type == .screen, sb.isValid,
            let info =
                (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first, let raw = info[.status] as? Int,
            SCFrameStatus(rawValue: raw) == .complete
        else { return }
        sink?.append(sb)
    }

}

@MainActor final class Recorder: NSObject, ObservableObject, SCStreamDelegate {
    enum Phase { case idle, picking, ready, starting, recording, stopping }
    @Published private(set) var phase: Phase = .idle { didSet { onChange?() } }
    @Published var audio: RecordingAudio = .silent {
        didSet { if phase == .ready && audio.usesMic != oldValue.usesMic { resizeBar() } }
    }
    var sources: [RecordingAudio] { RecordingAudio.allCases.filter { target?.mode != .audio || $0 != .silent } }
    var readyWidth: CGFloat { audio.usesMic ? 842 : 682 }
    @Published private(set) var target: CaptureTarget?
    nonisolated static let audioFolder = URL.musicDirectory.appending(
        path: "Ridgebar", directoryHint: .isDirectory)
    nonisolated static let folder = URL.moviesDirectory.appending(path: "Ridgebar", directoryHint: .isDirectory)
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
        audio = mode == .audio ? .microphone : .silent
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
        case .audio: setReady(.audio(screen))
        case .screen: setReady(.screen(screen))
        case .area:
            hideOverlays()
            AreaPicker.pick(on: screen) { [weak self] rect in
                if let rect { self?.setReady(.area(screen, rect)) } else { back() }
            }
        case .window:
            hideOverlays()
            WindowChooser.show(onError: { [weak self] in self?.fail($0) }) { [weak self] item in
                if let item { self?.setReady(.window(item.id, item.frame)) } else { back() }
            }
        }
    }

    private func setReady(_ t: CaptureTarget) {
        if t.mode == .audio && audio == .silent { audio = .microphone }
        if t.mode != .audio && target?.mode == .audio { audio = .silent }
        target = t
        phase = .ready
        showBar(on: screen(of: t))
        switch t {
        case .screen, .audio:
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
        case .audio(let s), .screen(let s), .area(let s, _): return s
        case .window(_, let r):
            return NSScreen.screens.max { $0.frame.intersection(r).area < $1.frame.intersection(r).area }
                ?? currentScreen()
        }
    }

    func start(microphone: String = "") {
        guard phase == .ready, let target else { return }
        phase = .starting
        Task {
            do {
                let deviceID = audio.usesMic ? try await Microphone.resolve(microphone) : nil
                try await begin(target, deviceID: deviceID)
            } catch { if phase == .starting { fail(error) } }
        }
    }

    private func begin(_ target: CaptureTarget, deviceID: String?) async throws {
        let audioOnly = target.mode == .audio
        if audioOnly, audio == .microphone, let deviceID {
            let output = try await FrameWriter.make(audioOnly: true, source: audio)
            writer = output
            do {
                try await output.startVoice(deviceID: deviceID) { [weak self, weak output] in
                    Task { @MainActor in
                        guard let self, let output, self.writer === output else { return }
                        self.stop(interruption: Microphone.unavailable)
                    }
                }
            } catch {
                if phase == .starting { await output.discard() }
                throw error
            }
            didStart()
            return
        }
        try? await Task.sleep(nanoseconds: 120_000_000)  // let the bar redraw before the first frame
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let cfg = SCStreamConfiguration()
        let filter: SCContentFilter
        var pixels: CGSize

        switch target {
        case .audio(let screen), .screen(let screen), .area(let screen, _):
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
        cfg.width = audioOnly ? 2 : even(pixels.width * k)
        cfg.height = audioOnly ? 2 : even(pixels.height * k)
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: audioOnly ? 1 : Self.fps)
        cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        cfg.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        cfg.colorSpaceName = CGColorSpace.sRGB
        cfg.showsCursor = true
        cfg.queueDepth = audioOnly ? 3 : 6
        let outputs = audio.configure(cfg, deviceID: deviceID)
        let output = try await FrameWriter.make(
            audioOnly: audioOnly, source: audio, width: cfg.width, height: cfg.height)
        let session = SCStream(filter: filter, configuration: cfg, delegate: self)
        do {
            if !audioOnly { try session.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue) }
            for audioOutput in outputs {
                try session.addStreamOutput(output, type: audioOutput, sampleHandlerQueue: output.queue)
            }
            stream = session
            writer = output
            try await session.startCapture()
        } catch {
            if phase == .starting { await output.discard() }
            throw error
        }
        didStart()
    }

    private func didStart() {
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
        guard phase == .recording || (phase == .starting && interruption != nil), let writer else { return }
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        phase = .stopping
        hideOverlays()
        Task {
            if interruption == nil { try? await stream?.stopCapture() }
            let result = await writer.finish(at: end)
            guard result.saved else {
                try? FileManager.default.removeItem(at: writer.url)
                fail(interruption ?? CocoaError(.fileWriteUnknown))
                return
            }
            do {
                let file = try RecordingFiles.complete(writer.url)
                if file.pathExtension == "mp4" { RecordingFiles.register(file) }
                onSaved?(file)
                NSWorkspace.shared.activateFileViewerSelecting([file])
                if (result.audioError || interruption != nil) && NSApp.isRunning {
                    let alert = NSAlert()
                    alert.messageText = L("Recording saved")
                    alert.informativeText = L(
                        "Capture was interrupted or some audio is missing. Check the saved file.")
                    alert.runModal()
                }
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

    static func failureAlert(_ error: Error) -> (alert: NSAlert, opensSettings: Bool) {
        if let failure = error as? SCStreamError, failure.code == .userDeclined {
            let alert = NSAlert()
            alert.messageText = L("Allow screen recording")
            alert.informativeText = L("Enable Ridgebar in Privacy & Security → Screen & System Audio Recording, then reopen Ridgebar. If it’s already enabled, remove it and add it again.")
            alert.addButton(withTitle: L("System Settings"))
            alert.addButton(withTitle: L("Cancel"))
            return (alert, true)
        }
        let alert = NSAlert(error: error)
        alert.messageText = L("Recording failed")
        return (alert, false)
    }

    private func fail(_ error: Error) {
        reset()
        let (alert, opensSettings) = Self.failureAlert(error)
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
            opensSettings,
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: overlays (never captured: sharingType = .none, and our windows are excluded)

    private func hideOverlays() {
        bar?.orderOut(nil)
        bar = nil
        frameWindow?.orderOut(nil)
        frameWindow = nil
    }

    private var barSize: NSSize {
        phase == .recording ? NSSize(width: 236, height: 48) : NSSize(width: readyWidth, height: 48)
    }

    private func showBar(on screen: NSScreen) {
        if bar == nil {
            let panel = CaptureBarPanel(
                contentRect: NSRect(origin: .zero, size: barSize), styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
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
            rootView: RoundedRectangle(cornerRadius: dashed ? 3 : 10).strokeBorder(
                Color.accentColor, style: StrokeStyle(lineWidth: dashed ? 2 : 3, dash: dashed ? [7, 5] : [])))
        w.orderFrontRegardless()
        frameWindow = w
    }
}

extension CGRect { fileprivate var area: CGFloat { isNull ? 0 : width * height } }
