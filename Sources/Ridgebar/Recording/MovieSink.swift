@preconcurrency import AVFoundation
import ScreenCaptureKit
import SwiftUI

/// H.264 MP4 or audio-only AAC M4A. Used only on the recorder's queue.
final class MovieSink {
    private let writer: AVAssetWriter
    private var input: AVAssetWriterInput?
    private let mixer: AudioMixer?
    private(set) var audioError = false
    private let source: RecordingAudio
    private var receivedMic = false
    private var receivedSystem = false
    private var audio: AVAssetWriterInput?
    private var firstTime = CMTime.invalid
    private var lastAudio = CMTime.invalid
    private var started = false
    private var lastTime = CMTime.invalid

    init(url: URL, width: Int, height: Int, fps: Int32, source: RecordingAudio = .silent, audioOnly: Bool = false)
        throws
    {
        self.source = source
        guard !audioOnly || source != .silent else { throw CocoaError(.fileWriteUnknown) }
        writer = try AVAssetWriter(outputURL: url, fileType: audioOnly ? .m4a : .mp4)
        mixer = source == .both ? AudioMixer() : nil
        if !audioOnly {

            writer.shouldOptimizeForNetworkUse = true  // moov atom first: previews and uploads start right away
            // ≈0.07 bit per pixel per frame: 1920×1200 at 30 fps ≈ 5 Mbit/s ≈ 37 MB a minute; text stays crisp
            let bitrate = min(5_000_000, max(1_200_000, Double(width * height) * Double(fps) * 0.07))
            let input = AVAssetWriterInput(
                mediaType: .video,
                outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                    AVVideoColorPropertiesKey: [
                        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                    ],
                    AVVideoCompressionPropertiesKey: [
                        AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: fps,
                        AVVideoMaxKeyFrameIntervalKey: Int(fps) * 4,
                        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    ],
                ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                throw NSError(
                    domain: "Ridgebar", code: 3,
                    userInfo: [NSLocalizedDescriptionKey: L("Could not start recording")])
            }
            writer.add(input)
            self.input = input
        }
        if source != .silent {
            let sound = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                    AVNumberOfChannelsKey: source.usesSystem ? 2 : 1,
                    AVEncoderBitRateKey: source.usesSystem ? 256000 : 160000,
                ])
            sound.expectsMediaDataInRealTime = true
            guard writer.canAdd(sound) else { throw CocoaError(.fileWriteUnknown) }
            writer.add(sound)
            audio = sound
        }
        guard writer.startWriting() else { throw writer.error ?? NSError(domain: "Ridgebar", code: 4) }
    }

    func append(_ sb: CMSampleBuffer) {
        guard let input, writer.status == .writing else { return }
        let t = sb.presentationTimeStamp
        if !started {
            firstTime = t
            writer.startSession(atSourceTime: t)
            started = true
        }
        guard input.isReadyForMoreMediaData, !(lastTime.isValid && t <= lastTime) else { return }
        if input.append(sb) { lastTime = t }
    }

    func appendAudio(_ sample: CMSampleBuffer, microphone: Bool = false) {
        let t = sample.presentationTimeStamp
        guard t.isNumeric, t >= .zero, audio != nil, writer.status == .writing else { return }
        if microphone { receivedMic = true } else { receivedSystem = true }
        if let mixer {
            do { try mixer.push(sample, microphone: microphone, write: writeAudio) } catch { audioError = true }
        } else {
            writeAudio(sample)
        }
    }

    private func writeAudio(_ sample: CMSampleBuffer) {
        let t = sample.presentationTimeStamp
        if input == nil && !started {
            firstTime = t
            writer.startSession(atSourceTime: t)
            started = true
        }
        guard started, t.isNumeric, t >= firstTime, !lastAudio.isValid || t > lastAudio, writer.status == .writing,
            let audio
        else { return }
        if audio.isReadyForMoreMediaData && audio.append(sample) { lastAudio = t } else { audioError = true }
    }

    func finish(at end: CMTime, done: @escaping @Sendable (Bool) -> Void) {
        finish(at: end, report: { saved, _ in done(saved) })
    }

    func finish(at end: CMTime, report: @escaping @Sendable (Bool, Bool) -> Void) {
        do { try mixer?.flush(write: writeAudio) } catch { audioError = true }
        guard started, writer.status == .writing, input != nil || lastAudio.isValid else {
            cancel()
            report(false, audioError)
            return
        }
        if (source.usesMic && !receivedMic) || (source.usesSystem && !receivedSystem)
            || (source != .silent && !lastAudio.isValid)
        {
            audioError = true
        }
        input?.markAsFinished()
        audio?.markAsFinished()
        if input != nil && end > lastTime { writer.endSession(atSourceTime: end) }
        nonisolated(unsafe) let completedWriter = writer
        let incomplete = audioError
        writer.finishWriting { report(completedWriter.status == .completed, incomplete) }
    }

    func cancel() { if writer.status == .writing { writer.cancelWriting() } }
}
