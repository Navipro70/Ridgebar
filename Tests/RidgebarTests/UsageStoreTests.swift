import Foundation
import Testing
@testable import Ridgebar

private actor UsageProbe {
    private(set) var sources: [UsageSource] = []
    private var results: [Result<UsageReading, UsageError>]

    init(_ results: [Result<UsageReading, UsageError>] = []) {
        self.results = results
    }

    nonisolated var read: UsageStore.Reader {
        { source in try await self.next(source) }
    }

    private func next(_ source: UsageSource) throws -> UsageReading {
        sources.append(source)
        guard !results.isEmpty else { throw UsageError.unavailable }
        return try results.removeFirst().get()
    }
}

@MainActor
struct UsageStoreTests {
    private let suite = "RidgebarTests." + UUID().uuidString
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private func settle(_ store: UsageStore) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while store.isRefreshing && ContinuousClock.now < deadline { await Task.yield() }
        #expect(!store.isRefreshing)
    }

    @Test func noReadBeforeConnectionAndNoImplicitOnlineUpgrade() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = UsageProbe()
        let store = UsageStore(demo: false, defaults: defaults, read: probe.read)
        store.start()
        store.refresh()
        await settle(store)
        #expect(await probe.sources.isEmpty)
        #expect(store.limits.isEmpty)

        store.connectCodex(.sessions)
        await settle(store)
        store.stop()
        let restarted = UsageStore(demo: false, defaults: defaults, read: probe.read)
        restarted.start()
        await settle(restarted)
        #expect(await probe.sources == [.codex(.sessions), .codex(.sessions)])
        restarted.disconnect(.codex)
        restarted.refresh()
        await settle(restarted)
        restarted.stop()
        #expect(await probe.sources.count == 2)
        #expect(!UsageStore(demo: false, defaults: defaults, read: probe.read).isConnected(.codex))
    }

    @Test func demoIgnoresLiveConsentAndCannotChangeIt() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = UsageProbe()
        let existing = UsageStore(demo: false, defaults: defaults, read: probe.read)
        existing.connectCodex(.online)
        let store = UsageStore(demo: true, defaults: defaults, read: probe.read)
        store.start()
        store.refresh()
        store.refreshIfStale()
        store.disconnect(.codex)
        store.connectClaude(plan: "Pro")
        #expect(store.limits.map(\.plan) == ["Max", "Max", "Pro", "Google AI", "Google AI"])
        #expect(store.limits.map(\.period) == ["5h", "7d", "7d", "5h", "7d"])
        #expect(store.limits.map(\.used) == [87, 43, 26, 12, 9])
        #expect(await probe.sources.isEmpty)
        let restored = UsageStore(demo: false, defaults: defaults, read: probe.read)
        #expect(restored.connections == UsageConnections(codex: .online))
    }

    @Test func retainsLastSampleOnFailureOnlyUntilReset() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock()
        let reset = clock.date.addingTimeInterval(30)
        let row = UsageLimit(provider: "Claude", plan: "Max", period: "5h", used: 85, reset: reset)
        let sample = UsageReading(limits: [row], fetched: clock.date)
        let probe = UsageProbe([.success(sample), .failure(.claudeCache)])
        let store = UsageStore(demo: false, defaults: defaults, now: { clock.date }, read: probe.read)
        store.start()
        defer { store.stop() }
        store.connectClaude(plan: "Max")
        await settle(store)
        store.refresh()
        await settle(store)
        #expect(store.limits == [row])
        #expect(store.issues[.claude] == .claudeCache)
        clock.date = reset
        store.refreshIfStale()
        #expect(store.limits.isEmpty)
        store.disconnect(.claude)
        #expect(store.readings.isEmpty)
        #expect(store.issues.isEmpty)
    }

    @Test func geminiIsManualAndDoesNotSynthesizeUsage() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock()
        let probe = UsageProbe()
        let store = UsageStore(demo: false, defaults: defaults, now: { clock.date }, read: probe.read)
        store.start()
        defer { store.stop() }
        let plan = GeminiUsage(plan: "Pro", fiveHour: .init(used: 0, reset: clock.date.addingTimeInterval(60)),
                               sevenDay: .init(used: 71, reset: clock.date.addingTimeInterval(3600)))
        store.connectGemini(plan)
        #expect(store.limits.map(\.used) == [0, 71])
        clock.date.addTimeInterval(60)
        store.refresh()
        #expect(store.limits.map(\.period) == ["7d"])
        clock.date.addTimeInterval(3600)
        store.refresh()
        #expect(store.limits == [UsageLimit(provider: "Gemini", plan: "Pro", period: "", used: nil, reset: nil)])
        #expect(await probe.sources.isEmpty)
        store.disconnect(.gemini)
        #expect(store.limits.isEmpty)
    }

    @Test func onlineSourcesRequireExplicitSelection() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = UsageProbe()
        let store = UsageStore(demo:false, defaults:defaults,read:probe.read)
        store.start()
        defer { store.stop() }
        store.connectGemini(GeminiUsage(plan:"Ultra",automatic:true))
        await settle(store)
        store.connectClaude(plan:"Max",online:true)
        await settle(store)
        #expect(await probe.sources == [.antigravity(plan:"Ultra"), .claudeOnline(plan:"Max")])
        store.disconnect(.gemini)
        store.disconnect(.claude)
        store.refresh()
        await settle(store)
        #expect(await probe.sources.count == 2)
        #expect(store.limits.isEmpty)
    }

    @Test func lateRefreshCannotUndoDisconnect() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UsageStore(demo: false, defaults: defaults, read: { _ in
            // Deliberately ignore cancellation, as a file read in progress can.
            await Task.yield()
            let row = UsageLimit(provider: "Codex", plan: "Pro", period: "7d", used: 40, reset: nil)
            return UsageReading(limits: [row], fetched: .now)
        })
        store.start()
        store.connectCodex(.sessions)
        store.disconnect(.codex)
        try? await Task.sleep(for: .milliseconds(10))
        #expect(store.readings.isEmpty)
        #expect(store.limits.isEmpty)
        store.stop()
    }

    @Test func onlineCooldownAppliesToManualRefresh() async {
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = TestClock()
        let probe = UsageProbe([.failure(.rateLimited), .failure(.signIn)])
        let store = UsageStore(demo: false, defaults: defaults, now: { clock.date }, read: probe.read)
        store.start()
        defer { store.stop() }
        store.connectCodex(.online)
        await settle(store)
        clock.date.addTimeInterval(299)
        store.refresh()
        await settle(store)
        #expect(await probe.sources.count == 1)
        clock.date.addTimeInterval(1)
        store.refresh()
        await settle(store)
        #expect(await probe.sources.count == 2)
        #expect(store.issues[.codex] == .signIn)
    }
}

@MainActor private final class TestClock {
    var date = Date(timeIntervalSince1970: 1_798_500_000)
}
