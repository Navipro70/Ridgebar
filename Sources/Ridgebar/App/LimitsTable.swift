import SwiftUI

struct ProviderMark: View {
    let provider: UsageProvider

    @MainActor private static let installed: [UsageProvider: NSImage] = {
        var result: [UsageProvider: NSImage] = [:]
        for (provider, id) in [
            (UsageProvider.claude, "com.anthropic.claudefordesktop"), (.codex, "com.openai.codex"),
        ] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                result[provider] = NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return result
    }()

    var body: some View {
        Group {
            if let icon = Self.installed[provider] {
                Image(nsImage: icon).resizable().scaledToFit()
            } else if provider == .gemini {
                Image(systemName: "sparkle").resizable().scaledToFit()
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.cyan, .blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .padding(2)
            } else {
                Image(systemName: provider == .claude ? "sun.max.fill" : "terminal.fill")
                    .resizable().scaledToFit().padding(2).foregroundStyle(
                        provider == .claude ? ink(0xFFB387) : text)
            }
        }.accessibilityHidden(true)
    }
}

struct UsageMeter: View {
    let used: Double
    let color: Color
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<17, id: \.self) { i in
                Capsule().fill(Double(i) < (used * 0.17).rounded() ? color : .white.opacity(0.13)).frame(
                    width: 3, height: 11)
            }
        }.accessibilityHidden(true)
    }
}

struct LimitsTable: View {
    let store: UsageStore
    let now: Date
    let tint: Color
    @Binding var countdown: Bool
    let open: (UsageProvider?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var count: Int {
        UsageProvider.allCases.reduce(0) { result, provider in
            result + max(1, store.limits.filter { $0.provider == provider.rawValue }.count)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    open(nil)
                } label: {
                    Text(L("AI usage")).font(.system(size: 14, weight: .semibold))
                }
                Spacer()
                Text(L("Used")).foregroundStyle(soft)
                Button {
                    countdown.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(countdown ? L("Resets in") : L("Resets at"))
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }.frame(width: 84, alignment: .trailing).foregroundStyle(soft)
                }.help(L("Switch between time and countdown"))
            }.font(.system(size: 11.5, weight: .medium)).frame(height: count >= 5 ? 30 : 36)
            ForEach(UsageProvider.allCases, id: \.self) { provider in
                let limits = store.limits.filter { $0.provider == provider.rawValue }
                if limits.isEmpty {
                    line(provider, nil, first: true)
                } else {
                    ForEach(limits.indices, id: \.self) { i in line(provider, limits[i], first: i == 0) }
                }
            }
            Spacer(minLength: 0)
        }.lineLimit(1).minimumScaleFactor(0.78)
            .overlay(alignment: .bottom) { rule.frame(height: 0.5) }.padding(.horizontal, 20)
    }

    private func line(_ provider: UsageProvider, _ limit: UsageLimit?, first: Bool) -> some View {
        let credits = store.credits(provider, at: now)
        let total = credits.reduce(0) { $0 + $1.count }
        let hasTwo = store.limits.filter { $0.provider == provider.rawValue }.count > 1
        return Button {
            open(provider)
        } label: {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if first {
                        ProviderMark(provider: provider).frame(width: 21, height: 21)
                        Text(provider.rawValue).fontWeight(.medium)
                        if total == 0 || hasTwo {
                            Text(limit?.plan ?? (provider == .gemini ? "Google AI" : ""))
                                .font(.system(size: 12)).foregroundStyle(soft)
                        }
                    }
                    if total > 0 && (hasTwo ? !first : first) {
                        Label(
                            first ? String(total) : L("Resets ×%d", total), systemImage: "arrow.counterclockwise"
                        )
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(credits.contains { $0.ready > 0 } ? tint : soft)
                        .padding(.leading, first ? 0 : 27)
                        .help(L("Banked resets"))
                    }
                }.padding(.trailing, 7).frame(width: limit?.used == nil ? 185 : 136, alignment: .leading)
                if let limit, let used = limit.used {
                    Text(L(limit.period)).foregroundStyle(soft).frame(width: 29, alignment: .leading)
                    UsageMeter(
                        used: used,
                        color: provider == .codex ? ink(0x73D5CD) : provider == .gemini ? ink(0xB29FFF) : tint)
                    Spacer(minLength: 1)
                    Text("\(Int(used.rounded()))%").fontWeight(.medium)
                    Text(ClockLabel.reset(limit.reset, now: now, countdown: countdown))
                        .contentTransition(.numericText(countsDown: true))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: countdown)
                        .foregroundStyle(soft).frame(width: 92, alignment: .trailing)
                        .help(limit.reset?.formatted() ?? "—")
                } else {
                    Spacer()
                    Text(
                        store.isConnected(provider)
                            ? (provider == .gemini && store.connections.gemini?.automatic != true
                                ? L("View plan") : store.isRefreshing ? L("Loading…") : L("Check source"))
                            : L("Connect")
                    )
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(tint)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(tint)
                        .padding(.leading, 6)
                }
            }.monospacedDigit().font(.system(size: 12.5))
                .frame(height: min(33, CGFloat(count >= 5 ? 111 : 104) / CGFloat(count))).contentShape(Rectangle())
        }.help(L("AI usage"))
    }
}

struct UsageSetupPage: View {
    let store: UsageStore
    let provider: UsageProvider
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: close) {
                    Image(systemName: "chevron.left").frame(width: 30, height: 30).background(
                        .white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain).help(L("Back")).keyboardShortcut(.cancelAction)
                Text(provider.rawValue).font(.system(size: 16, weight: .semibold))
                Spacer()
            }.frame(height: 56)
            rule.frame(height: 0.5)
            UsageSetup(store: store, provider: provider, close: close)
        }.padding(.horizontal, 20)
    }
}
