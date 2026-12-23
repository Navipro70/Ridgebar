import SwiftUI

struct UsageView: View {
    let store: UsageStore
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("showCountdown") private var countdown = true
    @State private var editing: UsageProvider?
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(spacing: 0) {
            header
            rule.frame(height: 0.5)
            if let editing {
                UsageSetup(store: store, provider: editing) { self.editing = nil }
            } else {
                TimelineView(.everyMinute) { context in overview(now: context.date) }
            }
        }
        .padding(.horizontal, 20)
        .frame(width: 416, height: 538)
        .font(.system(size: 13))
        .foregroundStyle(text)
        .background(base)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: editing)
        .onAppear { store.refreshIfStale() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                if editing != nil { editing = nil } else { close() }
            } label: {
                Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    .frame(width: 29, height: 29).background(.white.opacity(0.08), in: Circle())
            }
            .accessibilityLabel(L("Back"))
            .keyboardShortcut(.cancelAction)
            Text(editing?.rawValue ?? L("AI usage")).font(.system(size: 16, weight: .semibold))
            Spacer()
            if store.demo {
                Text(L("Demo")).foregroundStyle(soft)
            } else if editing == nil
                && (store.isConnected(.claude) || store.isConnected(.codex)
                    || store.connections.gemini?.automatic == true)
            {
                Button(action: store.refresh) {
                    if store.isRefreshing {
                        ProgressView().controlSize(.small).frame(width: 28, height: 28)
                    } else {
                        Image(systemName: "arrow.clockwise").frame(width: 28, height: 28)
                    }
                }
                .disabled(store.isRefreshing)
                .help(L("Refresh")).accessibilityLabel(L("Refresh"))
                .keyboardShortcut("r")
            }
        }
        .buttonStyle(.plain)
        .frame(height: 56)
    }

    private func overview(now: Date) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    if !UsageProvider.allCases.contains(where: store.isConnected) {
                        Text(L("Choose which services to track. You can disconnect each one here."))
                            .foregroundStyle(soft)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 16)
                    } else if store.limits.contains(where: { $0.used != nil }) {
                        HStack(spacing: 0) {
                            Text(L("Period")).frame(maxWidth: .infinity, alignment: .leading)
                            Text(L("Used")).frame(width: 76, alignment: .trailing)
                            Text(countdown ? L("Resets in") : L("Resets at")).frame(
                                width: 202, alignment: .trailing)
                        }
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(soft)
                        .padding(.top, 15)
                    }
                    ForEach(UsageProvider.allCases, id: \.self) { provider in
                        if provider != .claude { rule.frame(height: 0.5) }
                        providerSection(provider, now: now)
                    }
                }
            }
            rule.frame(height: 0.5)
            Label(footer, systemImage: usesNetwork ? "network" : "lock.shield")
                .font(.system(size: 12)).foregroundStyle(soft)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 16)
        }
    }

    private var usesNetwork: Bool {
        store.connections.codex == .online || store.connections.claudeOnline == true
            || store.connections.gemini?.automatic == true
    }

    private var footer: String {
        if store.demo { return L("Sample data. Accounts are disconnected.") }
        if usesNetwork { return L("Online checks enabled for selected sources.") }
        return L("Local sources only. Choose Online to check reset credits.")
    }

    private func providerSection(_ provider: UsageProvider, now: Date) -> some View {
        let rows = store.limits.filter { $0.provider == provider.rawValue }
        let connected = store.isConnected(provider)
        let plan = rows.first?.plan ?? (provider == .gemini ? "Google AI" : "")
        let compact = store.limits.count > 4
        return VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(spacing: 7) {
                ProviderMark(provider: provider).frame(width: 21, height: 21)
                Text(provider.rawValue).font(.system(size: 15, weight: .semibold))
                Text(plan).foregroundStyle(soft).lineLimit(1)
                Spacer()
                if !store.demo {
                    if connected {
                        Link(destination: provider.usageURL) {
                            Image(systemName: "arrow.up.right").frame(width: 25, height: 28)
                        }
                        .accessibilityLabel(L("Open usage")).help(L("Open usage"))
                        .foregroundStyle(soft)
                    }
                    Button {
                        editing = provider
                    } label: {
                        Text(connected ? L("Edit") : L("Connect"))
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 28)
                            .foregroundStyle(connected ? text : ink(0x15191E))
                            .background(connected ? .white.opacity(0.09) : ink(0xFFCA91), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(provider.rawValue)
                }
            }
            if connected {
                ForEach(rows.indices, id: \.self) { index in
                    if let used = rows[index].used {
                        limitRow(rows[index], used: used, provider: provider, now: now)
                    }
                }
                if let issue = store.issues[provider] {
                    Label(issue.message, systemImage: "exclamationmark.circle")
                        .font(.system(size: 12)).foregroundStyle(ink(0xFFCA91))
                }
                ForEach(Array(store.credits(provider, at: now).enumerated()), id: \.offset) { _, credit in
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                        Text(L("Resets ×%d", credit.count))
                        if let scope = credit.scope { Text(scope).foregroundStyle(soft) }
                        if credit.ready < credit.count { Text(L("Ready %d", credit.ready)).foregroundStyle(soft) }
                        Spacer(minLength: 0)
                        if let expiry = credit.expires {
                            Text(
                                L(
                                    "Expires in %@",
                                    ClockLabel.reset(expiry, now: now, countdown: true))
                            ).help(expiry.formatted())
                        }
                    }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(ink(0xFFCA91))
                }
                if !store.demo && store.credits(provider, at: now).isEmpty
                    && ((provider == .claude && store.connections.claudeOnline != true)
                        || (provider == .codex && store.connections.codex == .sessions))
                {
                    Button {
                        editing = provider
                    } label: {
                        Label(L("Set up online reset checks"), systemImage: "arrow.counterclockwise")
                            .font(.system(size: 12)).foregroundStyle(ink(0xFFCA91))
                    }.buttonStyle(.plain)
                }
                if provider == .gemini && store.connections.gemini?.automatic != true {
                    Text(
                        rows.first?.used == nil
                            ? L("Plan only. Limits are optional.") : L("Manually entered limits.")
                    )
                    .foregroundStyle(soft).font(.system(size: 12))
                } else if let reading = store.readings[provider] {
                    let source =
                        provider == .gemini
                        ? "Antigravity"
                        : provider == .claude
                            ? (store.connections.claudeOnline == true ? L("Online") : L("Claude Code"))
                            : store.connections.codex == .online ? L("Online") : L("Local sessions")
                    Text(source + "  ·  " + L("Updated") + " " + displayDate(reading.fetched))
                        .font(.system(size: 12)).foregroundStyle(soft)
                } else if store.issues[provider] == nil {
                    Text(L("Loading…")).foregroundStyle(soft)
                }
            } else {
                Text(explanation(provider)).foregroundStyle(soft).lineSpacing(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, compact ? 12 : 16)
    }

    private func explanation(_ provider: UsageProvider) -> String {
        switch provider {
        case .claude: L("Show the latest limits saved by Claude Code on this Mac.")
        case .codex: L("Use local sessions or check current limits with ChatGPT.")
        case .gemini: L("Read Gemini quotas with Antigravity or enter them manually.")
        }
    }

    private func limitRow(_ row: UsageLimit, used: Double, provider: UsageProvider, now: Date) -> some View {
        let color = provider == .codex ? ink(0x73D5CD) : provider == .gemini ? ink(0xB29FFF) : ink(0xFFCA91)
        let reset = ClockLabel.reset(row.reset, now: now, countdown: countdown)
        return HStack(spacing: 8) {
            Text(L(row.period)).frame(width: 35, alignment: .leading).foregroundStyle(soft)
            UsageMeter(used: used, color: color)
            Text("\(Int(used.rounded()))%").fontWeight(.semibold).frame(width: 40, alignment: .trailing)
            Spacer(minLength: 0)
            Text(reset).foregroundStyle(soft)
                .help(
                    row.reset?.formatted(Date.FormatStyle(date: .complete, time: .standard, locale: locale)) ?? "—"
                )
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("%@ • %d%% used • resets %@", L(row.period), Int(used.rounded()), reset))
    }

    private func displayDate(_ date: Date) -> String {
        date.formatted(.dateTime.locale(locale).month(.abbreviated).day().hour().minute())
    }
}
