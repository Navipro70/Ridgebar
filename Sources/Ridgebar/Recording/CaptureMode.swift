import ScreenCaptureKit
import SwiftUI

func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }

enum CaptureMode: String, CaseIterable, Identifiable {
    case screen, area, window, audio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .audio: return L("Audio only")
        case .screen: return L("Screen")
        case .area: return L("Area")
        case .window: return L("Window")
        }
    }
}

/// what Start records
enum CaptureTarget {
    case screen(NSScreen)
    case audio(NSScreen)
    /// rect in global AppKit coordinates (bottom-left origin)
    case area(NSScreen, CGRect)
    /// frame in global AppKit coordinates, for the highlight before Start
    case window(CGWindowID, CGRect)

    var mode: CaptureMode {
        switch self {
        case .audio: return .audio
        case .screen: return .screen
        case .area: return .area
        case .window: return .window
        }
    }
}

enum RecordingAudio: String, CaseIterable {
    case silent, system, microphone, both

    var usesMic: Bool { self == .microphone || self == .both }
    var usesSystem: Bool { self == .system || self == .both }

    var title: String {
        switch self {
        case .both: L("System + Mic")
        case .silent: L("No audio")
        case .system: L("System audio")
        case .microphone: L("Microphone")
        }
    }

    var symbol: String {
        switch self {
        case .both: "waveform.badge.mic"
        case .silent: "speaker.slash.fill"
        case .system: "speaker.wave.2.fill"
        case .microphone: "mic.fill"
        }
    }

    func configure(_ configuration: SCStreamConfiguration, deviceID: String? = nil) -> [SCStreamOutputType] {
        configuration.capturesAudio = usesSystem
        configuration.excludesCurrentProcessAudio = true
        configuration.captureMicrophone = usesMic
        configuration.microphoneCaptureDeviceID = usesMic ? deviceID : nil
        var outputs: [SCStreamOutputType] = []
        if usesSystem {
            configuration.sampleRate = 48000
            configuration.channelCount = 2
            outputs.append(.audio)
        }
        if usesMic { outputs.append(.microphone) }
        return outputs
    }
}
