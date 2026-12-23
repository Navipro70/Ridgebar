import SwiftUI

struct UsageSetup: View {
    let store: UsageStore
    let provider: UsageProvider
    let close: () -> Void

    @State private var automatic: Bool
    @State private var claudeOnline: Bool
    @State private var plan: String
    @State private var codex: UsageConnections.Codex
    @State private var short: ManualWindow
    @State private var week: ManualWindow

    init(store: UsageStore, provider: UsageProvider, close: @escaping () -> Void) {
        self.store = store
        self.provider = provider
        self.close = close
        let current = store.connections
        let google = current.gemini ?? GeminiUsage()
        _automatic = State(initialValue: current.gemini == nil || google.automatic == true)
        _claudeOnline = State(initialValue: current.claudeOnline == true)
        _plan = State(initialValue: provider == .gemini ? google.plan : current.claude ?? "")
        _codex = State(initialValue: current.codex ?? .sessions)
        _short = State(initialValue: ManualWindow(hours: 5, previous: google.fiveHour))
        _week = State(initialValue: ManualWindow(hours: 168, previous: google.sevenDay))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch provider {
                    case .claude: claude
                    case .codex: codexOptions
                    case .gemini: gemini
                    }
                    links
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 16)
            }
            rule.frame(height: 0.5)
            actions
        }
    }

    @ViewBuilder private var claude: some View {
        Picker(L("Usage source"), selection: $claudeOnline) {
            Text(L("Local cache")).tag(false)
            Text(L("Online")).tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        if claudeOnline {
            Text(
                L(
                    "Check usage and reset credits with Anthropic. Ridgebar reads the Claude Code login from Keychain and sends its access token only to api.anthropic.com."
                )
            ).foregroundStyle(soft)
        } else {
            Text(
                L(
                    "Ridgebar reads the latest limits saved in ~/.claude.json. No Keychain access or network connection is needed."
                )
            )
            .foregroundStyle(soft)
            Text(L("Open Claude Code and run /usage to update the snapshot. Then refresh Ridgebar."))
                .foregroundStyle(soft)
        }
        Picker(L("Plan label"), selection: $plan) {
            ForEach(UsageConnections.claudePlans, id: \.self) { value in
                Text(value.isEmpty ? L("None") : value).tag(value)
            }
        }
    }

    @ViewBuilder private var codexOptions: some View {
        Text(L("Usage source")).fontWeight(.semibold)
        Picker(L("Usage source"), selection: $codex) {
            Text(L("Local sessions")).tag(UsageConnections.Codex.sessions)
            Text(L("Online")).tag(UsageConnections.Codex.online)
        }
        .pickerStyle(.segmented).labelsHidden()
        if codex == .sessions {
            Text(
                L(
                    "Ridgebar looks for usage events at the ends of recent Codex session files in ~/.codex/sessions. Session files can contain conversations. Nothing is uploaded."
                )
            )
            .foregroundStyle(soft)
            Text(L("The limits update after a turn in Codex. No login file is needed.")).foregroundStyle(soft)
        } else {
            Label(L("Allow online usage checks"), systemImage: "network").fontWeight(.semibold)
                .foregroundStyle(ink(0xFFCA91))
            Text(
                L(
                    "Ridgebar reads the Codex access token and account ID from ~/.codex/auth.json and sends them only to chatgpt.com to check your limits."
                )
            )
            .foregroundStyle(soft)
            Text(
                L(
                    "Checks run every five minutes, when you reopen the panel after a minute, and on refresh. Ridgebar doesn’t save or renew the token."
                )
            )
            .foregroundStyle(soft)
        }
    }

    @ViewBuilder private var gemini: some View {
        Picker(L("Usage source"), selection: $automatic) {
            Text("Antigravity").tag(true)
            Text(L("Manual")).tag(false)
        }.pickerStyle(.segmented).labelsHidden()
        Picker(L("Google AI plan"), selection: $plan) {
            ForEach(GeminiUsage.plans, id: \.self) { Text($0).tag($0) }
        }
        if automatic {
            Text(
                L(
                    "Runs agy usage --json with your Antigravity login. Shows Gemini model quotas in Antigravity. Gemini Apps limits can differ. The plan label is yours to choose."
                )
            ).foregroundStyle(soft)
        } else {
            Text(
                L(
                    "Optional • In Gemini, open Settings → Usage Limits. Enter the percentage used and the next reset in local time. No Google account access is needed."
                )
            )
            .foregroundStyle(soft)
            manualWindow(L("5 hours"), entry: $short)
            manualWindow(L("7 days"), entry: $week)
            if !valid {
                Text(L("Enter 0–100% and a future reset within the selected period."))
                    .font(.system(size: 12)).foregroundStyle(ink(0xFFCA91))
            }
        }
    }

    private func manualWindow(_ name: String, entry: Binding<ManualWindow>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(name, isOn: entry.enabled).toggleStyle(.checkbox).fontWeight(.medium)
            if entry.wrappedValue.enabled {
                HStack(spacing: 5) {
                    TextField(L("Used"), text: entry.percent).frame(width: 57)
                        .accessibilityLabel(L("Used"))
                    Text("%").foregroundStyle(soft)
                    Spacer(minLength: 4)
                    DatePicker(
                        L("Resets at"), selection: entry.reset, displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.field).controlSize(.small)
                }
            }
        }
    }

    private var links: some View {
        HStack(spacing: 18) {
            Link(destination: provider.usageURL) {
                Label(provider == .gemini ? L("Open Gemini") : L("Open usage"), systemImage: "arrow.up.right")
            }
            if provider == .gemini {
                Link(destination: provider.planURL) {
                    Label(L("View plan"), systemImage: "arrow.up.right")
                }
            }
        }
        .foregroundStyle(ink(0xFFCA91))
    }

    private var valid: Bool { provider != .gemini || automatic || (short.isValid && week.isValid) }

    private var actions: some View {
        HStack {
            if store.isConnected(provider) {
                Button(L("Disconnect")) {
                    store.disconnect(provider)
                    close()
                }
                .foregroundStyle(ink(0xFF9D8F))
            }
            Spacer()
            Button(action: save) {
                Text(store.isConnected(provider) ? L("Save") : L("Connect"))
                    .fontWeight(.semibold).foregroundStyle(ink(0x15191E))
                    .padding(.horizontal, 18).frame(height: 32)
                    .background(ink(0xFFCA91), in: Capsule())
            }
            .disabled(!valid).opacity(valid ? 1 : 0.45)
            .keyboardShortcut(.defaultAction)
        }
        .buttonStyle(.plain)
        .frame(height: 68)
    }

    private func save() {
        guard valid else { return }
        switch provider {
        case .claude: store.connectClaude(plan: plan, online: claudeOnline)
        case .codex: store.connectCodex(codex)
        case .gemini:
            store.connectGemini(
                GeminiUsage(
                    plan: plan, automatic: automatic, fiveHour: automatic ? nil : short.value,
                    sevenDay: automatic ? nil : week.value))
        }
        close()
    }
}

private struct ManualWindow {
    let duration: TimeInterval
    var enabled: Bool
    var percent: String
    var reset: Date

    init(hours: Int, previous: GeminiUsage.Window?) {
        duration = TimeInterval(hours * 3600)
        let existing = previous.flatMap { $0.reset > .now ? $0 : nil }
        enabled = existing != nil
        percent = existing.map { String($0.used) } ?? ""
        let next = Date.now.addingTimeInterval(duration)
        reset = existing?.reset ?? Calendar.current.dateInterval(of: .minute, for: next)?.start ?? next
    }

    var isValid: Bool { !enabled || value != nil }
    var value: GeminiUsage.Window? {
        let remaining = reset.timeIntervalSinceNow
        guard enabled, let used = Int(percent), (0...100).contains(used),
            remaining > 0, remaining <= duration
        else { return nil }
        return GeminiUsage.Window(used: used, reset: reset)
    }
}
