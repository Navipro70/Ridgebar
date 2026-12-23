import AVFoundation
import Testing

@testable import Ridgebar

struct AppTests {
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

    @Test func syntheticMovieFinalizesBeforeDiscovery() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: ".Screen Recording 2026-01-01 at 12.30.00-ABC123.mp4")
        let writer = try MovieSink(url: url, width: 128, height: 128, fps: 30)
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
        }
        let done = await withCheckedContinuation { result in
            writer.finish(at: CMTime(value: 30, timescale: 30)) { result.resume(returning: $0) }
        }
        #expect(done)
        let final = try RecordingFiles.complete(url)
        let asset = AVURLAsset(url: final)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0)
        let visible = await history.scan(shots: nil, movies: directory, refresh: true)
        #expect(
            visible.recordings.items.flatMap(\.files).map { $0.resolvingSymlinksInPath() } == [
                final.resolvingSymlinksInPath()
            ])
    }
}
