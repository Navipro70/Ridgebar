import Foundation
import Observation

@MainActor @Observable
final class UsageStore {
    typealias Reader = @Sendable (UsageSource) async throws -> UsageReading
    typealias Clock = @MainActor () -> Date
    private static let key = "usage.connections.v1"

    let demo: Bool
    private(set) var limits: [UsageLimit] = []
    private(set) var connections = UsageConnections()
    private(set) var readings: [UsageProvider: UsageReading] = [:]
    private(set) var issues: [UsageProvider: UsageError] = [:]
    private var requests: [UsageProvider: Task<Void, Never>] = [:]
    private let defaults: UserDefaults
    private let now: Clock
    private let read: Reader
    @ObservationIgnored private var wakeup: Task<Void, Never>?
    @ObservationIgnored private var lastAttempt: [UsageProvider: Date] = [:]
    @ObservationIgnored private var running = false

    init(
        demo: Bool, defaults: UserDefaults = .standard, now: @escaping Clock = Date.init,
        read: @escaping Reader = UsageReader.read
    ) {
        self.demo = demo
        self.defaults = defaults
        self.now = now
        self.read = read
        if demo {
            let date = now()
            connections = UsageConnections(claude: "Max", codex: .sessions, gemini: GeminiUsage(automatic: true))
            readings[.claude] = UsageReading(
                limits: [
                    UsageLimit(
                        provider: "Claude", plan: "Max", period: "5h", used: 87,
                        reset: date.addingTimeInterval(42 * 60)),
                    UsageLimit(
                        provider: "Claude", plan: "Max", period: "7d", used: 43,
                        reset: date.addingTimeInterval(80 * 3600)),
                ], fetched: date)
            readings[.claude]?.credits = [.init(count: 1, ready: 1, expires: date + 2 * 86400, scope: "5h + 7d")]
            readings[.gemini] = UsageReading(
                limits: [
                    UsageLimit(provider: "Gemini", plan: "Google AI", period: "5h", used: 12, reset: date + 8600),
                    UsageLimit(provider: "Gemini", plan: "Google AI", period: "7d", used: 9, reset: date + 457500),
                ], fetched: date)
            readings[.codex] = UsageReading(
                limits: [
                    UsageLimit(
                        provider: "Codex", plan: "Pro", period: "7d", used: 26,
                        reset: date.addingTimeInterval(122 * 3600))
                ], fetched: date)
        } else if let data = defaults.data(forKey: Self.key),
            let saved = try? JSONDecoder().decode(UsageConnections.self, from: data)
        {
            connections = saved
        }
        publish()
    }

    var isRefreshing: Bool { !requests.isEmpty }
    func isConnected(_ provider: UsageProvider) -> Bool { connections.contains(provider) }

    func credits(_ provider: UsageProvider, at date: Date) -> [ResetCredit] {
        readings[provider]?.credits.filter { $0.active(at: date) } ?? []
    }

    func start() {
        guard !demo, !running else { return }
        running = true
        refresh()
    }

    func stop() {
        running = false
        wakeup?.cancel()
        wakeup = nil
        requests.values.forEach { $0.cancel() }
        requests.removeAll()
    }

    func connectClaude(plan: String, online: Bool = false) {
        guard !demo, UsageConnections.claudePlans.contains(plan) else { return }
        connections.claude = plan
        connections.claudeOnline = online ? true : nil
        changed(.claude)
    }

    func connectCodex(_ mode: UsageConnections.Codex) {
        guard !demo else { return }
        connections.codex = mode
        changed(.codex)
    }

    func connectGemini(_ usage: GeminiUsage) {
        guard !demo, GeminiUsage.plans.contains(usage.plan) else { return }
        connections.gemini = usage
        changed(.gemini)
    }

    func disconnect(_ provider: UsageProvider) {
        guard !demo else { return }
        switch provider {
        case .claude:
            connections.claude = nil
            connections.claudeOnline = nil
        case .codex: connections.codex = nil
        case .gemini: connections.gemini = nil
        }
        changed(provider)
    }

    private func changed(_ provider: UsageProvider) {
        requests.removeValue(forKey: provider)?.cancel()
        readings[provider] = nil
        issues[provider] = nil
        lastAttempt[provider] = nil
        defaults.set(try? JSONEncoder().encode(connections), forKey: Self.key)
        if running { request(provider) }
        publish()
    }

    func refresh() { refresh(olderThan: 0) }
    func refreshIfStale() { refresh(olderThan: 60) }

    private func refresh(olderThan age: TimeInterval) {
        guard running else { return }
        let date = now()
        for provider in UsageProvider.allCases {
            let interval = date.timeIntervalSince(lastAttempt[provider] ?? .distantPast)
            if issues[provider] == .rateLimited, interval < 300 { continue }
            // Only a deliberate refresh should repeat a denied Keychain request.
            if issues[provider] == .claudeAccess, age > 0 { continue }
            if interval >= age { request(provider) }
        }
        publish()
    }

    private func request(_ provider: UsageProvider) {
        guard requests[provider] == nil else { return }
        let source: UsageSource
        switch provider {
        case .claude:
            guard let plan = connections.claude else { return }
            source = connections.claudeOnline == true ? .claudeOnline(plan: plan) : .claude(plan: plan)
        case .codex:
            guard let mode = connections.codex else { return }
            source = .codex(mode)
        case .gemini:
            guard let gemini = connections.gemini, gemini.automatic == true else { return }
            source = .antigravity(plan: gemini.plan)
        }
        lastAttempt[provider] = now()
        requests[provider] = Task(priority: .utility) { [weak self, read] in
            do {
                let reading = try await read(source)
                guard let self, !Task.isCancelled else { return }
                readings[provider] = reading
                issues[provider] = nil
            } catch {
                guard let self, !Task.isCancelled else { return }
                let issue = error as? UsageError ?? .unavailable
                issues[provider] = issue
                // A failed refresh must not advertise potentially spent credits.
                readings[provider]?.credits = []
                if issue == .signIn || issue == .claudeAccess { readings[provider] = nil }
            }
            self?.requests[provider] = nil
            self?.publish()
        }
    }

    /// Drop expired windows even if the source is offline. Never replace them
    /// with guessed zeroes, and never poll just to keep a countdown moving.
    private func publish() {
        let date = now()
        var rows: [UsageLimit] = []
        for provider in UsageProvider.allCases {
            guard let reading = readings[provider] else { continue }
            let current = reading.limits.filter { $0.isCurrent(at: date) }
            if current.isEmpty, issues[provider] == nil { issues[provider] = .expired }
            rows.append(contentsOf: current)
        }
        if let gemini = connections.gemini, gemini.automatic != true {
            rows.append(contentsOf: gemini.limits(at: date))
        }
        if rows != limits { limits = rows }
        guard running else { return }
        wakeup?.cancel()
        let nextPoll = lastAttempt.filter { issues[$0.key] != .claudeAccess }.values.min()?.addingTimeInterval(300)
        let nextReset = rows.compactMap(\.reset).min()
        guard let next = [nextPoll, nextReset].compactMap({ $0 }).min() else { return }
        let delay = max(1, next.timeIntervalSince(date))
        wakeup = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.refresh(olderThan: 300)
        }
    }
}
