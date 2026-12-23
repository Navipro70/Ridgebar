import SwiftUI

/// A passive overlay per display. No polling, gamma changes or input monitoring.
@Observable @MainActor final class DisplayShade: NSObject {
    private let shortcuts = ShadeShortcuts()
    private(set) var keysEnabled = false
    private(set) var conflict = false
    private let defaults: UserDefaults?
    private var panels: [NSPanel] = []
    private(set) var brightness: Double
    private(set) var enabled: Bool

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        brightness = Self.clamp(defaults?.object(forKey: "shadeBrightness") as? Double ?? 0.65)
        enabled = defaults?.bool(forKey: "shadeEnabled") ?? false
        super.init()
    }

    static func clamp(_ value: Double) -> Double { value.isFinite ? min(1, max(0.1, value)) : 0.65 }

    func start() {
        guard defaults != nil else { return }
        if defaults?.bool(forKey: "shadeKeys") == true { enableKeys(true) }
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuild), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
        rebuild()
    }

    func enableKeys(_ on: Bool) {
        guard defaults != nil else { return }
        if !on { shortcuts.stop() }
        keysEnabled = on && shortcuts.register(self)
        conflict = on && !keysEnabled
        defaults?.set(keysEnabled, forKey: "shadeKeys")
    }

    func stop() {
        shortcuts.stop()
        NotificationCenter.default.removeObserver(self)
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    func enable(_ on: Bool) {
        enabled = on
        defaults?.set(on, forKey: "shadeEnabled")
        rebuild()
    }

    func adjust(_ value: Double) {
        brightness = Self.clamp(value)
        defaults?.set(brightness, forKey: "shadeBrightness")
        if !enabled { enable(true) }
        for panel in panels { panel.alphaValue = 1 - brightness }
    }

    @objc private func rebuild() {
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
        guard enabled, defaults != nil else { return }
        for screen in NSScreen.screens {
            let panel = NSPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            panel.setFrame(screen.frame, display: false)
            panel.isOpaque = false
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.hidesOnDeactivate = false
            panel.ignoresMouseEvents = true
            panel.sharingType = .none
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
            panel.alphaValue = 1 - brightness
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }
}

struct ShadeControls: View {
    let shade: DisplayShade
    let tint: Color
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Toggle(L("Display shade"), isOn: Binding(get: { shade.enabled }, set: { shade.enable($0) }))
                    .toggleStyle(.switch).controlSize(.small).fixedSize()
                Text(shade.brightness, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    .foregroundStyle(tint)
                Spacer()
            }.font(.system(size: 13, weight: .semibold)).padding(.trailing, 46)
            HStack(spacing: 12) {
                Image(systemName: "sun.min")
                Slider(value: Binding(get: { shade.brightness }, set: { shade.adjust($0) }), in: 0.1...1)
                    .accessibilityLabel(L("Brightness"))
                Image(systemName: "sun.max.fill")
            }.font(.system(size: 16)).frame(height: 28)
        }.tint(tint).padding(.horizontal, 22).frame(maxWidth: .infinity, maxHeight: .infinity).background(
            .black.opacity(0.46))
    }
}
