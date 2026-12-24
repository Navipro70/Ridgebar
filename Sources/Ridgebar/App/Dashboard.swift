import SwiftUI

enum Destination: Hashable {
    case home, usage, resources, history, search, settings
    case connect(UsageProvider)
}

@Observable @MainActor final class Dashboard {
    let resources: ResourceStore
    let history: HistoryStore
    let usage: UsageStore
    let recorder = Recorder()
    let updater = AppUpdate()
    let shade: DisplayShade
    var shadeOpen = false
    let icons = HiddenItemsController()
    let demo: Bool
    let device: String
    var desktop = false
    var floating = false
    var destination: Destination = .home {
        didSet {
            // Delayed disappearance callbacks from a previous host must not stop a newly opened page.
            shadeOpen = false
            guard destination != oldValue else { return }
            if oldValue == .resources || destination == .resources {
                resources.detailed = destination == .resources
            }
            if oldValue == .settings || destination == .settings { icons.arranging = destination == .settings }
        }
    }
    var showDesktop: (() -> Void)?
    var updateLevel: (() -> Void)?
    var hide: (() -> Void)?
    var previewSky: Landscape?

    init(demo: Bool) {
        self.demo = demo
        shade = DisplayShade(defaults: demo ? nil : .standard)
        resources = ResourceStore(demo: demo)
        history = HistoryStore(demo: demo)
        usage = UsageStore(demo: demo)
        device = demo ? "MacBook Pro" : (Host.current().localizedName ?? "Mac")
        history.openHistory = { [weak self] in self?.destination = .history }
        recorder.onSaved = { [weak self] url in self?.history.addRecording(url) }
    }

    func record(_ mode: CaptureMode) {
        guard !demo, !updater.busy,
            let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? .main
        else { return }
        hide?()
        recorder.prepare(mode, screen: screen)
    }

    func recordings(_ folder: URL) {
        guard !demo else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folder)
        } catch { NSAlert(error: error).runModal() }
    }
}

struct DashboardView: View {
    let model: Dashboard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func back() { model.destination = .home }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        ZStack {
            Group {
                switch model.destination {
                case .home: Overview(model: model)
                case .history, .search:
                    HistoryView(store: model.history, search: model.destination == .search, close: back)
                case .resources: ResourceView(store: model.resources, close: back)
                case .connect(let provider): UsageSetupPage(store: model.usage, provider: provider, close: back)
                case .usage: UsageView(store: model.usage, close: back)
                case .settings: Preferences(model: model, icons: model.icons, close: back)
                }
            }.id(model.destination).transition(
                reduceMotion
                    ? .identity : .opacity.combined(with: .offset(x: model.destination == .home ? -14 : 22)))
        }.animation(reduceMotion ? nil : .smooth(duration: 0.23), value: model.destination).frame(
            width: DashboardPanel.dashboardSize.width, height: DashboardPanel.dashboardSize.height
        ).background(base).foregroundStyle(text).clipShape(shape).overlay(
            shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.7)
        ).environment(\.colorScheme, .dark)
    }
}

struct Overview: View {
    let model: Dashboard
    @AppStorage("showCountdown") private var countdown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var landscape: Landscape { model.previewSky ?? .current }

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                header.frame(height: 116)
                Button {
                    model.destination = .resources
                } label: {
                    Metrics(store: model.resources, tint: landscape.accent)
                }.frame(height: 64).help(L("Resources"))
                LimitsTable(store: model.usage, now: context.date, tint: landscape.accent, countdown: $countdown) {
                    provider in
                    if let provider, !model.demo,
                        !model.usage.isConnected(provider)
                            || (provider == .gemini && model.usage.connections.gemini?.automatic != true
                                && !model.usage.limits.contains {
                                    $0.provider == provider.rawValue && $0.used != nil
                                })
                    {
                        model.destination = .connect(provider)
                    } else {
                        model.destination = .usage
                    }
                }.frame(height: 148)
                toolbar.frame(height: 52)
                RecentRows(store: model.history).frame(height: 138)
                Spacer(minLength: 0)
            }.font(.system(size: 13)).buttonStyle(DashboardButtonStyle())
        }
    }

    private var header: some View {
        ZStack(alignment: .topLeading) {
            ZStack { Horizon(landscape: landscape).id(landscape).transition(.opacity) }.animation(
                reduceMotion ? nil : .easeInOut(duration: 1.2), value: landscape)
            if model.shadeOpen {
                ShadeControls(shade: model.shade, tint: landscape.accent)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("System uptime")).fontWeight(.medium)
                    Text(ClockLabel.duration(model.demo ? 44460 : ProcessInfo.processInfo.systemUptime)).font(
                        .system(size: 36, weight: .semibold, design: .rounded)
                    ).monospacedDigit()
                    HStack(spacing: 6) {
                        Text(model.device).truncationMode(.middle)
                        Text("·  " + model.resources.chip).layoutPriority(1)
                    }.fontWeight(.medium).frame(maxWidth: 224, alignment: .leading)
                }.lineLimit(1).padding(.leading, 20).padding(.top, 16)
            }
            HStack(spacing: 8) {
                Spacer()
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { model.shadeOpen.toggle() }
                } label: {
                    Image(systemName: model.shadeOpen ? "xmark" : model.shade.enabled ? "sun.max.fill" : "sun.max")
                        .font(.system(size: 15, weight: .medium)).frame(width: 30, height: 30).foregroundStyle(
                            model.shade.enabled ? landscape.accent : .white
                        ).background(.black.opacity(0.23), in: Circle()).overlay(
                            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
                }.help(model.shadeOpen ? L("Back") : L("Display shade"))
                if !model.shadeOpen {
                    Menu {
                        Button(L("Settings…"), systemImage: "gearshape") { model.destination = .settings }
                        Button(L("AI usage"), systemImage: "chart.bar") { model.destination = .usage }
                        Button(L("Resources"), systemImage: "cpu") { model.destination = .resources }
                        Divider()
                        if let shot = model.history.items.first(where: { $0.category == .screenshots }) {
                            Button(L("Copy latest screenshot"), systemImage: "photo") { model.history.copy(shot) }
                        }
                        if let clip = model.history.items.first(where: { item in
                            guard case .clip(let entry) = item.content, case .text = entry.payload else {
                                return false
                            }
                            return true
                        }) {
                            Button(L("Copy latest text"), systemImage: "doc.on.doc") { model.history.copy(clip) }
                        }
                        Button(
                            model.desktop ? L("Hide desktop panel") : L("Show desktop panel"),
                            systemImage: "macwindow"
                        ) { model.showDesktop?() }
                        Divider()
                        Button(L("Check for updates…"), systemImage: "arrow.triangle.2.circlepath") {
                            model.updater.check(recorder: model.recorder, shade: model.shade)
                        }.disabled(model.demo || model.updater.busy)
                        Button(L("About Ridgebar")) { NSApp.orderFrontStandardAboutPanel(nil) }
                        Button(L("Quit Ridgebar")) { NSApp.terminate(nil) }.keyboardShortcut("q")
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).frame(
                            width: 30, height: 30
                        ).background(.black.opacity(0.23), in: Circle()).overlay(
                            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
                    }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain).fixedSize().help(
                        L("Settings…"))
                }
            }.padding(.top, 14).padding(.trailing, 15)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Button {
                model.destination = .history
            } label: {
                HStack(spacing: 6) {
                    Text(L("Recents")).font(.system(size: 16, weight: .semibold))
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(soft)
                }
            }
            Spacer()
            Button {
                model.destination = .search
            } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium))
            }.help(L("Search history")).keyboardShortcut("f")
            Menu {
                Button(L("Screen recordings"), systemImage: "video") { model.recordings(Recorder.folder) }
                Button(L("Audio recordings"), systemImage: "waveform") { model.recordings(Recorder.audioFolder) }
            } label: {
                Image(systemName: "folder").font(.system(size: 15, weight: .medium))
            }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain).fixedSize().help(L("Open recordings"))
            Menu {
                ForEach(CaptureMode.allCases) { mode in Button(mode.title) { model.record(mode) } }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "record.circle").font(.system(size: 15, weight: .semibold))
                    Text(L("Record")).font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).padding(.leading, 2)
                }.padding(.horizontal, 13).frame(height: 31).background(landscape.accent, in: Capsule())
                    .foregroundStyle(ink(0x12161B))
            }.menuIndicator(.hidden).menuStyle(.button).buttonStyle(.plain).fixedSize().disabled(
                model.updater.busy)
        }.padding(.horizontal, 19)
    }
}

extension Landscape {
    var accent: Color { [ink(0xFFCA91), ink(0xA6D4FF), ink(0x8DE4D6), ink(0xADDFFF)][rawValue] }
}

private struct DashboardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1).scaleEffect(
            configuration.isPressed && !reduceMotion ? 0.98 : 1
        ).animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
    }
}
