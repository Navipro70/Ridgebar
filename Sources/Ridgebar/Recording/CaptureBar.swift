import ScreenCaptureKit
import SwiftUI

/// borderless panels refuse key status by default; the bar needs it for Return and Esc
final class CaptureBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct CaptureBar: View {
    @ObservedObject var recorder: Recorder

    var body: some View {
        Group {
            if recorder.phase == .recording { recording } else { ready.disabled(recorder.phase != .ready) }
        }
        .background(Capsule().fill(Color(white: 0.11).opacity(0.98)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
    }

    var ready: some View {
        HStack(spacing: 2) {
            ForEach(CaptureMode.allCases) { m in
                let on = recorder.target?.mode == m
                Button {
                    recorder.choose(m)
                } label: {
                    HStack(spacing: 5) {
                        ModeGlyph(mode: m, color: on ? .white : Color.white.opacity(0.6))
                        Text(m.title).font(.system(size: 12.5, weight: on ? .semibold : .medium))
                    }
                    .foregroundStyle(on ? Color.white : Color.white.opacity(0.65))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Capsule().fill(on ? Color.white.opacity(0.14) : Color.clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(
                    m == .screen
                        ? L("Record the whole screen")
                        : m == .area ? L("Choose another area") : L("Choose a window"))
            }
            Spacer(minLength: 6)
            Menu {
                Picker(L("Audio"), selection: $recorder.audio) {
                    ForEach(RecordingAudio.allCases, id: \.self) { source in
                        Label(source.title, systemImage: source.symbol).tag(source)
                    }
                }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: recorder.audio.symbol)
                    Text(recorder.audio.title)
                    Image(systemName: "chevron.down").font(.caption2)
                }.font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(.white.opacity(0.09), in: Capsule())
                    .foregroundStyle(recorder.audio == .silent ? Color.white : ink(0xFFCA91))
            }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain)
                .fixedSize().help(L("Audio"))
            Spacer(minLength: 6)
            Button {
                recorder.start()
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(.white).frame(width: 9, height: 9)
                    Text(L("Start")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color.accentColor))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .help(L("Start recording (Return)"))
            Button {
                recorder.cancel()
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(
                    Color.white.opacity(0.7)
                )
                .frame(width: 28, height: 28).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(L("Cancel (Esc)"))
        }
        .padding(.leading, 6).padding(.trailing, 4)
        .frame(width: 606, height: 48)
    }

    var recording: some View {
        HStack(spacing: 10) {
            Image(systemName: recorder.audio.symbol).foregroundStyle(ink(0xFFCA91)).help(recorder.audio.title)
            TimelineView(.periodic(from: .now, by: 1)) { _ in Text(recorder.elapsedText) }.font(
                .system(size: 14, weight: .semibold)
            ).monospacedDigit().foregroundStyle(.white)
                .frame(minWidth: 52, alignment: .leading)
            Spacer(minLength: 0)
            Button(action: { recorder.stop() }) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 10, height: 10)
                    Text(L("Stop")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color.accentColor))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [.command])
            .help(L("Stop recording (clicking the menu bar icon stops it too)"))
        }
        .padding(.leading, 16).padding(.trailing, 6)
        .frame(width: 236, height: 48)
    }
}
struct ModeGlyph: View {
    let mode: CaptureMode
    var color: Color
    var body: some View {
        ZStack(alignment: .top) {
            switch mode {
            case .screen:
                RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.2).frame(width: 14, height: 10)
                RoundedRectangle(cornerRadius: 1).fill(color.opacity(0.55)).frame(width: 10, height: 6).padding(
                    .top, 2)
            case .area:
                Rectangle().stroke(color, style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])).frame(
                    width: 14, height: 10)
            case .window:
                RoundedRectangle(cornerRadius: 2).stroke(color, lineWidth: 1.2).frame(width: 14, height: 10)
                Rectangle().fill(color).frame(width: 14, height: 2.5)
            }
        }
        .frame(width: 14, height: 10)
    }
}
