import ScreenCaptureKit
import SwiftUI

func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }

enum CaptureMode: String, CaseIterable, Identifiable {
    case screen, area, window
    var id: String { rawValue }
    var title: String {
        switch self {
        case .screen: return L("Screen")
        case .area: return L("Area")
        case .window: return L("Window")
        }
    }
}

/// what Start records
enum CaptureTarget {
    case screen(NSScreen)
    /// rect in global AppKit coordinates (bottom-left origin)
    case area(NSScreen, CGRect)
    /// frame in global AppKit coordinates, for the highlight before Start
    case window(CGWindowID, CGRect)

    var mode: CaptureMode {
        switch self {
        case .screen: return .screen
        case .area: return .area
        case .window: return .window
        }
    }
}

enum RecordingAudio: String, CaseIterable {
    case silent, system, microphone

    var title: String {
        switch self {
        case .silent: L("No audio")
        case .system: L("System audio")
        case .microphone: L("Microphone")
        }
    }

    var symbol: String {
        switch self {
        case .silent: "speaker.slash.fill"
        case .system: "speaker.wave.2.fill"
        case .microphone: "mic.fill"
        }
    }

    func configure(_ configuration: SCStreamConfiguration) -> SCStreamOutputType? {
        configuration.capturesAudio = self == .system
        configuration.excludesCurrentProcessAudio = true
        configuration.captureMicrophone = self == .microphone
        switch self {
        case .silent: return nil
        case .system:
            configuration.sampleRate = 48000
            configuration.channelCount = 2
            return .audio
        case .microphone: return .microphone
        }
    }
}
