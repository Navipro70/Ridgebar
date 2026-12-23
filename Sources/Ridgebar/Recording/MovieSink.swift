@preconcurrency import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// H.264 .mp4 writer fed with ScreenCaptureKit frames. Used only on the recorder's queue.
final class MovieSink {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private var audio: AVAssetWriterInput?
    private var firstTime = CMTime.invalid
    private var lastAudio = CMTime.invalid
    private var started = false
    private var lastTime = CMTime.invalid

    init(url: URL, width: Int, height: Int, fps: Int32, source: RecordingAudio = .silent) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true  // moov atom first: previews and uploads start right away
        // ≈0.07 bit per pixel per frame: 1920×1200 at 30 fps ≈ 5 Mbit/s ≈ 37 MB a minute; text stays crisp
        let bitrate = min(5_000_000, max(1_200_000, Double(width * height) * Double(fps) * 0.07))
        input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoExpectedSourceFrameRateKey: fps,
                    AVVideoMaxKeyFrameIntervalKey: Int(fps) * 4,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ])
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else {
            throw NSError(
                domain: "Ridgebar", code: 3, userInfo: [NSLocalizedDescriptionKey: L("Could not start recording")])
        }
        writer.add(input)
        if source != .silent {
            let sound = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: source == .system ? 2 : 1,
                    AVEncoderBitRateKey: source == .system ? 160000 : 96000,
                ])
            sound.expectsMediaDataInRealTime = true
            guard writer.canAdd(sound) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(sound)
            audio = sound
        }
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "Ridgebar", code: 4) }
    }

    func append(_ sb: CMSampleBuffer) {
        guard writer.status == .writing else { return }
        let t = sb.presentationTimeStamp
        if !started {
            firstTime = t
            writer.startSession(atSourceTime: t)
            started = true
        }
        guard input.isReadyForMoreMediaData, !(lastTime.isValid && t <= lastTime) else { return }
        if input.append(sb) { lastTime = t }
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        let t = sample.presentationTimeStamp
        guard started, t.isNumeric, t >= firstTime, !lastAudio.isValid || t > lastAudio,
            writer.status == .writing, let audio, audio.isReadyForMoreMediaData
        else { return }
        if audio.append(sample) { lastAudio = t }
    }

    func finish(at end: CMTime, done: @escaping @Sendable (Bool) -> Void) {
        guard started, writer.status == .writing else {
            cancel()
            done(false)
            return
        }
        input.markAsFinished()
        audio?.markAsFinished()
        if end > lastTime { writer.endSession(atSourceTime: end) }
        nonisolated(unsafe) let completedWriter = writer
        writer.finishWriting { done(completedWriter.status == .completed) }
    }

    func cancel() { if writer.status == .writing { writer.cancelWriting() } }
}
