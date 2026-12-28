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
        for initialSize in [size, .zero, NSSize(width: 416, height: 1), .zero] {
            panel.setContentSize(initialSize)
            panel.attachDashboard(model)
            let host = try #require(panel.contentView as? NSHostingView<DashboardView>)
            #expect(host.rootView.model === model)
            #expect(host.bounds.size == size)
            #expect(host.sizingOptions.isEmpty)
            panel.setContentSize(.zero)
            panel.attachDashboard(model)
            #expect(panel.frame.size == size)
            #expect(host.bounds.size == size)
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
        #expect(RecordingAudio.microphone.configure(config, deviceID: "test") == [.microphone])
        #expect(config.captureMicrophone && !config.capturesAudio)
        #expect(config.microphoneCaptureDeviceID == "test")
        #expect(RecordingAudio.both.configure(config, deviceID: "input") == [.audio, .microphone])
        #expect(config.captureMicrophone && config.capturesAudio && config.microphoneCaptureDeviceID == "input")
        #expect(RecordingAudio.system.configure(config) == [.audio])
        #expect(!config.captureMicrophone && config.capturesAudio)
        #expect(RecordingAudio.silent.configure(config).isEmpty)
        #expect(!config.captureMicrophone && !config.capturesAudio)
    }

    private func audioSample(_ channels: AVAudioChannelCount, at offset: Int64, rate: Int32 = 48000, level: Float = 0.01) throws -> CMSampleBuffer {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: channels))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        pcm.frameLength = 1024
        let samples = try #require(pcm.floatChannelData)
        for channel in 0..<Int(channels) {
            for frame in 0..<1024 { samples[channel][frame] = sin(Float(frame) * 0.1) * level }
        }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: rate),
            presentationTimeStamp: CMTime(value: offset, timescale: rate), decodeTimeStamp: .invalid)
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
            writer.appendAudio(try audioSample(source.usesSystem ? 2 : 1, at: Int64(i) * 1024))
            if source == .both {
                writer.appendAudio(try audioSample(1, at: Int64(i) * 1024), microphone: true)
            }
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

extension AppTests {
    @Test(arguments: [RecordingAudio.microphone, .system, .both])
    func audioOnlyHasOneAACTrackAndNoVideo(source: RecordingAudio) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: ".Audio Recording.m4a")
        let writer = try MovieSink(url: url, width: 0, height: 0, fps: 30, source: source, audioOnly: true)
        let history = HistoryFiles()
        let movies = folder.appending(path: "videos")
        for i in 0..<32 {
            if source.usesSystem { writer.appendAudio(try audioSample(2, at: Int64(i * 1024))) }
            if source.usesMic {
                writer.appendAudio(try audioSample(1, at: Int64(i * 1024), rate: 44100), microphone: true)
            }
        }
        let done = await withCheckedContinuation { result in
            writer.finish(at: .invalid) { result.resume(returning: $0) }
        }
        #expect(done && !writer.audioError)
        let hidden = await history.scan(shots: nil, movies: movies, sounds: folder, refresh: true)
        #expect(hidden.recordings.items.isEmpty)
        let final = try RecordingFiles.complete(url)
        let asset = AVURLAsset(url: final)
        let tracks = try await asset.load(.tracks)
        #expect(tracks.count == 1)
        let track = try #require(tracks.first)
        #expect(track.mediaType == .audio)
        let formats = try await track.load(.formatDescriptions)
        let format = try #require(formats.first)
        #expect(format.mediaSubType.rawValue == kAudioFormatMPEG4AAC)
        #expect(format.audioStreamBasicDescription?.mSampleRate == 48000)
        #expect(format.audioStreamBasicDescription?.mChannelsPerFrame == (source.usesSystem ? 2 : 1))
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0.64 && duration.seconds < 0.81)
        let result = await history.scan(shots: nil, movies: movies, sounds: folder, refresh: true)
        #expect(result.recordings.items.count == 1)
        let item = try #require(result.recordings.items.first)
        #expect(item.isAudio && item.matches(.recordings, query: "m4a"))
        let preview = await HistoryPreview.load(item)
        #expect(preview?.image == nil && preview?.detail.contains("M4A") == true)
    }

    @Test func mixerAlignsOutOfOrderCallbacksWithoutLosingEitherChannel() throws {
        let mixer = AudioMixer()
        var chunks: [CMSampleBuffer] = []
        try mixer.push(audioSample(1, at: 48000 + 128, level: 0.6), microphone: true) { chunks.append($0) }
        try mixer.push(audioSample(2, at: 48000, level: 0.2), microphone: false) { chunks.append($0) }
        try mixer.flush { chunks.append($0) }
        let first = try #require(chunks.first)
        #expect(first.presentationTimeStamp.seconds == 1)
        #expect(chunks.reduce(0) { $0 + $1.numSamples } == 1152)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let pcm = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        pcm.frameLength = 1024
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(first, at: 0, frameCount: 1024, into: pcm.mutableAudioBufferList)
        #expect(status == noErr)
        let data = try #require(pcm.floatChannelData)
        for channel in 0..<2 {
            #expect(abs(data[channel][16] - sin(Float(1.6)) * 0.1) < 0.001)
            let expected = sin(Float(14.4)) * 0.1 + sin(Float(1.6)) * 0.3
            #expect(abs(data[channel][144] - expected) < 0.001)
        }
    }

    @Test @MainActor func shadeIsOptInAndNeverBlacksOutTheScreen() {
        let shade = DisplayShade(defaults: nil)
        #expect(!shade.enabled)
        shade.adjust(-1)
        #expect(shade.enabled && shade.brightness == 0.1)
        shade.enable(false)
        #expect(!shade.enabled && shade.brightness == 0.1)
        #expect(DisplayShade.clamp(.nan) == 0.65)
        #expect(DisplayShade.clamp(2) == 1)
    }
}

extension AppTests {
    @Test func mixerWrapsAtHostTimeAndSkipsLongPauses() throws {
        let mixer = AudioMixer()
        var next: Int64 = 0
        var count = 0
        var ordered = true
        func collect(_ sample: CMSampleBuffer) {
            let time = sample.presentationTimeStamp.convertScale(48000, method: .default).value
            if time < next { ordered = false }
            next = time + Int64(sample.numSamples)
            count += sample.numSamples
        }
        for base: Int64 in [9_876_543_210, 10_876_543_210] {
            for i in 0..<90 {
                let t = base + Int64(i * 1024)
                try mixer.push(audioSample(2, at: t), microphone: false, write: collect)
                if i < 50 { try mixer.push(audioSample(1, at: t), microphone: true, write: collect) }
            }
        }
        try mixer.flush(write: collect)
        #expect(ordered)
        #expect(count == 180 * 1024)
    }

    @Test func cannotPublishEmptyVoiceNotes() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) {
            try MovieSink(url: url, width: 0, height: 0, fps: 30, source: .silent, audioOnly: true)
        }
        let writer = try MovieSink(url: url, width: 0, height: 0, fps: 30, source: .microphone, audioOnly: true)
        let saved = await withCheckedContinuation { result in
            writer.finish(at: .invalid) { result.resume(returning: $0) }
        }
        #expect(!saved)
    }
}

extension AppTests {
    @Test @MainActor func onlyScreenCaptureDenialOffersRecordingSettings() {
        _ = NSApplication.shared
        let code = SCStreamError.Code.userDeclined.rawValue
        let denial = NSError(domain: SCStreamError.errorDomain, code: code)
        let (alert, opensSettings) = Recorder.failureAlert(denial)
        #expect(opensSettings)
        #expect(alert.buttons.map(\.title) == [L("System Settings"), L("Cancel")])
        #expect(!Recorder.failureAlert(NSError(domain: "Other", code: code)).opensSettings)
        #expect(!Recorder.failureAlert(SCStreamError(.failedToStart)).opensSettings)
    }
}
