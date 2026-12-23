import AVFoundation
import ScreenCaptureKit
import SwiftUI
import Testing

@testable import Ridgebar

struct AppTests {
    @Test @MainActor func hiddenPanelDropsItsHostAndReopensWithTheSameModel() throws {
        _ = NSApplication.shared
        let model = Dashboard(demo: true)
        let size = NSSize(width: 416, height: 538)
        let panel = DashboardPanel(contentRect: NSRect(origin: .zero, size: size),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        for _ in 0..<3 {
            panel.attachDashboard(model)
            let host = try #require(panel.contentView as? NSHostingView<DashboardView>)
            #expect(host.rootView.model === model)
            #expect(host.bounds.size == size)
            #expect(host.sizingOptions.isEmpty)
            panel.attachDashboard(model)
            #expect(panel.contentView === host)
            panel.dismissDashboard()
            #expect(!(panel.contentView is NSHostingView<DashboardView>))
        }
    }

    @Test @MainActor func dashboardRoutesOwnSamplingAndArrangementWithoutAView() {
        let model = Dashboard(demo: true)
        #expect(!model.resources.detailed)
        #expect(!model.icons.arranging)
        model.destination = .resources
        #expect(model.resources.detailed)
        model.destination = .settings
        #expect(!model.resources.detailed)
        #expect(model.icons.arranging)
        model.destination = .history
        #expect(!model.icons.arranging)
        model.destination = .resources
        model.destination = .home
        #expect(!model.resources.detailed)
        #expect(model.resources.cpuHistory.last == 16)
        #expect(!model.history.items.isEmpty)
    }

    @Test func landscapeFollowsLocalHour() {
        #expect(Landscape(hour: 5) == .night)
        #expect(Landscape(hour: 6) == .sunset)
        #expect(Landscape(hour: 10) == .daylight)
        #expect(Landscape(hour: 17) == .sunset)
        #expect(Landscape(hour: 20) == .aurora)
        #expect(Landscape(hour: 23) == .night)
    }

    @Test func resetLabels() {
        let now = Date(timeIntervalSince1970: 1_734_820_000)
        #expect(ClockLabel.reset(nil, now: now, countdown: true) == "—")
        #expect(ClockLabel.reset(now, now: now, countdown: false) == L("Due"))
        #expect(ClockLabel.reset(now + 23, now: now, countdown: true) == L("<1m"))
        #expect(ClockLabel.reset(now + 7_500, now: now, countdown: true) == L("%dh %02dm", 2, 5))
        #expect(ClockLabel.reset(now + 86_400, now: now, countdown: true) == L("%dd %dh", 1, 0))
    }

    @Test func audioConfigurationDoesNotCollectUnselectedSources() {
        let config = SCStreamConfiguration()
        #expect(RecordingAudio.microphone.configure(config) == .microphone)
        #expect(config.captureMicrophone && !config.capturesAudio)
        #expect(RecordingAudio.system.configure(config) == .audio)
        #expect(!config.captureMicrophone && config.capturesAudio)
        #expect(RecordingAudio.silent.configure(config) == nil)
        #expect(!config.captureMicrophone && !config.capturesAudio)
    }

    private func audioSample(_ channels: AVAudioChannelCount, at offset: Int64) throws -> CMSampleBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: channels))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        pcm.frameLength = 1024
        let samples = try #require(pcm.floatChannelData)
        for channel in 0..<Int(channels) {
            for frame in 0..<1024 { samples[channel][frame] = sin(Float(frame) * 0.1) * 0.01 }
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 48000),
            presentationTimeStamp: CMTime(value: offset, timescale: 48000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let status = CMSampleBufferCreate(
            allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil,
            refcon: nil, formatDescription: format.formatDescription, sampleCount: 1024, sampleTimingEntryCount: 1,
            sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample)
        #expect(status == noErr)
        let result = try #require(sample)
        let copied = CMSampleBufferSetDataBufferFromAudioBufferList(
            result, blockBufferAllocator: nil,
            blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList)
        #expect(copied == noErr)
        #expect(CMSampleBufferSetDataReady(result) == noErr)
        return result
    }

    @Test(arguments: RecordingAudio.allCases)
    func syntheticMovieFinalizesBeforeDiscovery(source: RecordingAudio) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: ".Screen Recording 2026-01-01 at 12.30.00-ABC123.mp4")
        let writer = try MovieSink(url: url, width: 128, height: 128, fps: 30, source: source)
        let history = HistoryFiles()
        let initial = await history.scan(shots: nil, movies: directory, refresh: true)
        #expect(initial.recordings.items.isEmpty)
        var pixelBuffer: CVPixelBuffer?
        let code = CVPixelBufferCreate(nil, 128, 128, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        #expect(code == kCVReturnSuccess)
        let image = try #require(pixelBuffer)
        CVPixelBufferLockBaseAddress(image, [])
        memset(CVPixelBufferGetBaseAddress(image), 0, CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        let format = try CMVideoFormatDescription(imageBuffer: image)
        for i in 0..<4 {
            let time = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: 30),
                presentationTimeStamp: CMTime(value: Int64(i), timescale: 30), decodeTimeStamp: .invalid)
            let frame = try CMSampleBuffer(imageBuffer: image, formatDescription: format, sampleTiming: time)
            writer.append(frame)
            writer.appendAudio(try audioSample(source == .system ? 2 : 1, at: Int64(i) * 1024))
        }
        let done = await withCheckedContinuation { result in
            writer.finish(at: CMTime(value: 30, timescale: 30)) { result.resume(returning: $0) }
        }
        #expect(done)
        let final = try RecordingFiles.complete(url)
        let asset = AVURLAsset(url: final)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        #expect(audio.count == (source == .silent ? 0 : 1))
        if let track = audio.first {
            let time = try await track.load(.timeRange)
            #expect(time.duration.seconds > 0)
            let formats = try await track.load(.formatDescriptions)
            #expect(formats.first?.mediaSubType.rawValue == kAudioFormatMPEG4AAC)
        }
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0)
        let visible = await history.scan(shots: nil, movies: directory, refresh: true)
        #expect(
            visible.recordings.items.flatMap(\.files).map { $0.resolvingSymlinksInPath() } == [
                final.resolvingSymlinksInPath()
            ])
    }
}
