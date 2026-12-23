@preconcurrency import AVFoundation

/// Both ScreenCaptureKit outputs use host time, but the microphone uses its native PCM format.
/// Hold 250 ms for out-of-order callbacks. Memory stays bounded even if one source goes silent.
final class AudioMixer {
    static let rate: CMTimeScale = 48_000
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private let mic = PCMConverter()
    private let system = PCMConverter()
    private static let capacity = 24_000
    private var left = [Float](repeating: 0, count: capacity)
    private var right = [Float](repeating: 0, count: capacity)
    private var cursor: Int64?
    private var emitted = false
    private var latest: Int64 = 0

    func push(_ sample: CMSampleBuffer, microphone: Bool, write: (CMSampleBuffer) -> Void) throws {
        let start = sample.presentationTimeStamp.convertScale(Self.rate, method: .default).value
        let converter = microphone ? mic : system
        let pcm = try converter.convert(sample, to: format)
        guard let channels = pcm.floatChannelData, pcm.frameLength > 0 else { return }
        if !emitted, latest - start < Self.capacity { cursor = min(cursor ?? start, start) }
        let end = start + Int64(pcm.frameLength)
        // Skip large discontinuities (e.g. sleep) instead of encoding minutes of zeroes.
        if end - (cursor ?? start) > Self.capacity {
            try flush(write: write)
            cursor = max(cursor ?? start, start)
        }
        let first = max(0, Int((cursor ?? start) - start))
        guard first < pcm.frameLength else { return }
        for i in first..<Int(pcm.frameLength) {
            let slot = (Int(start) + i) % Self.capacity
            left[slot] += channels[0][i] * 0.5
            right[slot] += channels[1][i] * 0.5
        }
        latest = max(latest, end)
        try drain(until: latest - 12_000, write: write)
    }

    func flush(write: (CMSampleBuffer) -> Void) throws { try drain(until: latest, write: write) }

    private func drain(until limit: Int64, write: (CMSampleBuffer) -> Void) throws {
        while let start = cursor, start < limit {
            let count = min(1024, Int(limit - start))
            guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                let channels = pcm.floatChannelData
            else { throw CocoaError(.fileWriteUnknown) }
            pcm.frameLength = pcm.frameCapacity
            for i in 0..<count {
                let slot = (Int(start) + i) % Self.capacity
                channels[0][i] = left[slot]
                channels[1][i] = right[slot]
                left[slot] = 0
                right[slot] = 0
            }
            emitted = true
            cursor = start + Int64(count)
            var timing = CMSampleTimingInfo(
                duration: CMTime(value: 1, timescale: Self.rate),
                presentationTimeStamp: CMTime(value: start, timescale: Self.rate), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard
                CMSampleBufferCreate(
                    allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                    formatDescription: format.formatDescription, sampleCount: count, sampleTimingEntryCount: 1,
                    sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
                    sampleBufferOut: &sample) == noErr, let sample,
                CMSampleBufferSetDataBufferFromAudioBufferList(
                    sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                    bufferList: pcm.audioBufferList) == noErr, CMSampleBufferSetDataReady(sample) == noErr
            else { throw CocoaError(.fileWriteUnknown) }
            write(sample)
        }
    }
}

private final class PCMConverter {
    private var converter: AVAudioConverter?

    func convert(_ sample: CMSampleBuffer, to output: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard let description = sample.formatDescription, sample.numSamples > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let count = AVAudioFrameCount(sample.numSamples)
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        input.frameLength = count
        guard
            CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(count), into: input.mutableAudioBufferList) == noErr
        else { throw CocoaError(.fileReadCorruptFile) }
        if format == output { return input }
        if converter?.inputFormat != format {
            converter = AVAudioConverter(from: format, to: output)
            converter?.primeMethod = .none
            if format.channelCount == 1 { converter?.channelMap = [0, 0] }
        }
        let capacity = AVAudioFrameCount(ceil(Double(count) * output.sampleRate / format.sampleRate)) + 64
        guard let converter, let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var error: NSError?
        nonisolated(unsafe) var supplied = false
        let status = converter.convert(to: result, error: &error) { _, flag in
            if supplied {
                flag.pointee = .noDataNow
                return nil
            }
            supplied = true
            flag.pointee = .haveData
            return input
        }
        if status == .error { throw error ?? CocoaError(.fileReadCorruptFile) as NSError }
        return result
    }
}
