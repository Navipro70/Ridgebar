import SwiftUI

@main
@MainActor
enum Ridgebar {
    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.appearance = NSAppearance(named: .darkAqua)
        let args = CommandLine.arguments
        if let position = args.firstIndex(of: "--snapshots"), args.indices.contains(position + 1) {
            try Previews.export(to: URL(fileURLWithPath: args[position + 1]))
            return
        }
        let delegate = AppController(demo: args.contains("--demo"))
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class DashboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    static let dashboardSize = NSSize(width: 416, height: 538)
    var escape: (() -> Void)?

    // A detached panel can return with an empty frame. SwiftUI sizing is disabled,
    // so restore the borderless window before positioning or reusing its host.
    func restoreDashboardSize() {
        if frame.size != Self.dashboardSize { setContentSize(Self.dashboardSize) }
    }

    func attachDashboard(_ model: Dashboard) {
        restoreDashboardSize()
        guard !(contentView is NSHostingView<DashboardView>) else { return }
        let host = NSHostingView(rootView: DashboardView(model: model))
        // The panel has a fixed size. Don't remeasure its size constraints on every metric change.
        host.sizingOptions = []
        contentView = host
    }

    func dismissDashboard() {
        orderOut(nil)
        // orderOut alone leaves timelines and animated metric updates running off screen.
        contentView = nil
    }

    override func cancelOperation(_ sender: Any?) { escape?() }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            let selectors = ["x": "cut:", "c": "copy:", "v": "paste:", "a": "selectAll:", "z": "undo:"]
            if let key = event.charactersIgnoringModifiers, let action = selectors[key] {
                return NSApp.sendAction(NSSelectorFromString(action), to: nil, from: self)
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model: Dashboard
    private let panel = DashboardPanel(
        contentRect: NSRect(origin: .zero, size: DashboardPanel.dashboardSize),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var updates: Task<Void, Never>?
    private var showingStopIcon = false
    private var pendingQuit = false
    private var showing = false
    private var pendingRoute: URL?
    private var ready = false

    init(demo: Bool) { model = Dashboard(demo: demo) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.escape = { [weak self] in
            guard let self else { return }
            if model.shadeOpen { model.shadeOpen = false } else if case .home = model.destination { hide() } else { model.destination = .home }
        }
        model.hide = { [weak self] in self?.hide() }
        model.showDesktop = { [weak self] in self?.setDesktop(!(self?.model.desktop ?? true)) }
        model.updateLevel = { [weak self] in self?.updateLevel() }
        model.recorder.onChange = { [weak self] in self?.recorderChanged() }
        model.icons.showSettings = { [weak self] in self?.present(.settings) }
        if !model.demo {
            model.icons.attach(main: item) { [weak self] in
                self?.panel.isVisible == true && self?.model.desktop == false
            }
        }
        model.shade.start()
        model.resources.start()
        model.usage.start()
        model.history.start()
        model.floating = UserDefaults.standard.bool(forKey: "floating")
        model.desktop = !model.demo && UserDefaults.standard.bool(forKey: "desktop")
        updateLevel()
        updates = Task { [weak self] in
            var tick = 0
            var published: [UsageLimit] = []
            while !Task.isCancelled, self != nil {
                self?.updateStatus()
                if let model = self?.model, tick % 300 == 5 || published != model.usage.limits {
                    published = model.usage.limits
                    model.publishWidgets()
                }
                tick += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
        ready = true
        if let pendingRoute { route(pendingRoute) } else if model.demo || model.desktop { present(.home) }
    }

    private func updateStatus() {
        let recording = model.recorder.phase == .recording
        guard let button = item.button else { return }
        if showingStopIcon != recording || button.image == nil {
            let image = recording ? "stop.circle.fill" : "mountain.2.fill"
            button.image = NSImage(systemSymbolName: image, accessibilityDescription: "Ridgebar")
            showingStopIcon = recording
        }
        let title: String
        if recording {
            title = " " + model.recorder.elapsedText
        } else if UserDefaults.standard.object(forKey: "showCPU") as? Bool != false,
            let cpu = model.resources.summary.cpu
        {
            title = " \(Int(cpu.total.rounded()))%"
        } else {
            title = ""
        }
        if button.title != title { button.title = title }
    }

    private func recorderChanged() {
        updateStatus()
        if model.recorder.phase == .idle {
            if pendingQuit {
                NSApp.reply(toApplicationShouldTerminate: true)
            } else if model.desktop {
                panel.attachDashboard(model)
                panel.orderFrontRegardless()
            }
        }
    }

    @objc private func clicked() {
        if model.recorder.phase == .recording {
            model.recorder.stop()
            return
        }
        guard model.recorder.phase == .idle else { return }
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true && model.icons.active {
            model.icons.toggle()
            return
        }
        if NSApp.currentEvent?.type == .rightMouseUp {
            present(.settings)
            return
        }
        if panel.isVisible && !panel.frame.isEmpty && !model.desktop { hide() } else { present(.home) }
    }

    private func updateLevel() {
        if !model.demo { UserDefaults.standard.set(model.floating, forKey: "floating") }
        panel.level = model.desktop ? (model.floating ? .floating : .normal) : .popUpMenu
        panel.isMovableByWindowBackground = model.desktop
    }

    private func setDesktop(_ enabled: Bool) {
        model.desktop = enabled
        if !model.demo { UserDefaults.standard.set(enabled, forKey: "desktop") }
        updateLevel()
        present(.home)
    }

    private func present(_ destination: Destination) {
        guard model.recorder.phase == .idle else { return }
        showing = true
        defer { showing = false }
        model.destination = destination
        panel.attachDashboard(model)
        model.icons.expand()
        model.usage.refreshIfStale()
        model.history.refresh()
        if let button = item.button?.window,
            let bounds = button.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        {
            let x = min(
                max(bounds.minX + 6, button.frame.midX - panel.frame.width / 2),
                bounds.maxX - panel.frame.width - 6)
            let y = max(bounds.minY, bounds.maxY - panel.frame.height - 5)
            if model.desktop && panel.setFrameUsingName("RidgebarDesktop") {
                panel.restoreDashboardSize()
            } else {
                panel.setFrameOrigin(NSPoint(x: x, y: y))
            }
        } else {
            panel.center()
        }
        let fadeIn = !panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = fadeIn ? 0.25 : 1
        panel.makeKeyAndOrderFront(nil)
        if fadeIn {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    func windowDidMove(_ notification: Notification) {
        if model.desktop && !showing { panel.saveFrame(usingName: "RidgebarDesktop") }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !showing, !model.desktop, panel.attachedSheet == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !panel.isKeyWindow, NSApp.modalWindow == nil,
                panel.attachedSheet == nil, !model.desktop, NSApp.keyWindow == nil
            else { return }
            if let frame = item.button?.window?.frame, frame.contains(NSEvent.mouseLocation) { return }
            hide()
        }
    }

    private func hide() {
        panel.dismissDashboard()
        model.destination = .home
        model.icons.touch()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first, url.scheme == "ridgebar" else { return }
        if ready { route(url) } else { pendingRoute = url }
    }

    private func route(_ url: URL) {
        switch url.host {
        case "icons":
            switch url.query {
            case "show": model.icons.expand()
            case "hide": model.icons.collapse()
            case "toggle": model.icons.toggle()
            default: present(.settings)
            }
        case "resources": present(.resources)
        case "limits": present(.usage)
        case "history": present(.history)
        case "settings": present(.settings)
        default: present(.home)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.updater.installing { return .terminateCancel }
        switch model.recorder.phase {
        case .recording, .stopping:
            pendingQuit = true
            model.recorder.stop()
            return .terminateLater
        case .starting: return .terminateCancel
        default: return .terminateNow
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        updates?.cancel()
        model.shade.stop()
        model.icons.stop()
        model.resources.stop()
        model.history.stop()
        model.usage.stop()
    }
}
