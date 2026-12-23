import ServiceManagement
import SwiftUI

struct Preferences: View {
    let model: Dashboard
    @ObservedObject var icons: HiddenItemsController
    let close: () -> Void
    @State private var login = SMAppService.mainApp.status
    @AppStorage("showCountdown") private var countdown = true
    @AppStorage("showCPU") private var showCPU = true
    @AppStorage("trimRecordings") private var trimRecordings = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) { Image(systemName: "chevron.left").frame(width: 26, height: 28) }
                    .buttonStyle(.plain).help(L("Back"))
                Text(L("Settings")).font(.headline)
                Spacer()
                Text("Ridgebar").foregroundStyle(soft)
            }.padding(.horizontal, 16).frame(height: 54)
            Form {
                Section {
                    Toggle(
                        L("Launch at login"),
                        isOn: Binding(
                            get: { login == .enabled || login == .requiresApproval }, set: { setLogin($0) }))
                    if login == .requiresApproval {
                        Button(L("Open Login Items")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Toggle(L("CPU in menu bar"), isOn: $showCPU)
                    Toggle(L("Count down to resets"), isOn: $countdown)
                    Toggle(
                        L("Desktop panel"),
                        isOn: Binding(get: { model.desktop }, set: { _ in model.showDesktop?() }))
                    if model.desktop {
                        Toggle(
                            L("Keep above other windows"),
                            isOn: Binding(
                                get: { model.floating },
                                set: {
                                    model.floating = $0
                                    model.updateLevel?()
                                }))
                    }
                }
                Section {
                    link("AI usage", .usage)
                    link("Screenshots & clipboard", .history)
                    Toggle(L("Move videos beyond the latest 20 to Trash"), isOn: $trimRecordings)
                }
                Section {
                    Toggle(L("Shade shortcuts"), isOn: Binding(
                        get: { model.shade.keysEnabled }, set: { model.shade.enableKeys($0) }))
                    Text(model.shade.conflict ? L("Shortcut already in use.") : L("⌃⌥⌘S toggles shade. ⌃⌥⌘↑ / ↓ adjusts brightness."))
                        .font(.caption).foregroundStyle(model.shade.conflict ? .orange : soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    Toggle(L("Hide menu bar icons"), isOn: $icons.enabled)
                    if icons.enabled {
                        if !icons.conflict.isEmpty {
                            Text(L("Paused while running") + " " + icons.conflict.joined(separator: ", "))
                        } else {
                            Text(
                                L(
                                    "⌘-drag icons to the left of the arrow. Keep Ridgebar on its right. Option-click Ridgebar to toggle."
                                )
                            )
                            .font(.caption).foregroundStyle(soft).fixedSize(horizontal: false, vertical: true)
                            if icons.wrongOrder { Text(L("Move the arrow to the left of Ridgebar.")) }
                            Picker(L("Hide again"), selection: $icons.delay) {
                                ForEach(HiddenItemsController.delays, id: \.self) { delay in
                                    Text(delay == 0 ? L("Never") : L("%d seconds", delay)).tag(delay)
                                }
                            }
                            Button(L("Check arrangement")) { icons.recheckOrder() }
                        }
                    }
                }
                Section {
                    Button(model.updater.busy ? L("Checking for updates…") : L("Check for updates…")) {
                        model.updater.check(recorder: model.recorder, shade: model.shade)
                    }.disabled(model.updater.busy)
                    Link("Ridgebar · GitHub", destination: URL(string: "https://github.com/Navipro70/Ridgebar")!)
                    Button(L("Quit Ridgebar")) { NSApp.terminate(nil) }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden).toggleStyle(.switch).controlSize(.small)
                .disabled(model.demo)
        }
    }

    private func link(_ title: String, _ page: Destination) -> some View {
        Button {
            model.destination = page
        } label: {
            HStack {
                Text(L(title))
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(soft)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { NSAlert(error: error).runModal() }
        login = SMAppService.mainApp.status
    }
}
