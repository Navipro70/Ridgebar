import Foundation
import Testing

@testable import Ridgebar

struct ProviderResetTests {
    private let now = Date(timeIntervalSince1970: 1_798_500_000)

    @Test func geminiSeparatesModelPoolsAndUsesRemainingFraction() throws {
        let data = Data(
            #"""
            {"status":"SUCCESS","command":{"name":"usage","data":{
              "groups":[{"buckets":[{"id":"3p-weekly","remaining_fraction":0.15}]},
                {"buckets":[{"id":"gemini-weekly","remaining_fraction":0.75,"reset_time":"2030-01-03T03:04:05.123Z"},
                  {"id":"gemini-5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]}],
              "banked_resets":[{"remaining_count":2,"claimable":true,"bucket_ids":["gemini-5h"]},
                 {"remaining_count":1,"bucket_ids":["3p-weekly"]},{"expireTime":"2000-01-01T00:00:00Z"}]
            }}}
            """#.utf8)
        let result = try AntigravityUsage.decode(data, plan: "Pro", now: now)
        #expect(result.limits.map(\.period) == ["5h", "7d"])
        #expect(result.limits.map(\.used) == [0, 25])
        #expect(result.limits[0].reset == nil)
        #expect(result.limits[1].reset != nil)
        #expect(result.credits == [.init(count: 2, ready: 2, expires: nil)])
        #expect(throws: UsageError.agyFailed) { try AntigravityUsage.decode(Data(), plan: "Pro", now: now) }
    }

    @Test func summaryAndLegacyConsent() throws {
        let values = ResetCredits.gemini(["total_remaining": 3, "claimable_count": 1], now: now)
        #expect(values == [.init(count: 3, ready: 1, expires: nil)])
        let legacy = Data(#"{"claude":"Max","gemini":{"plan":"Pro"}}"#.utf8)
        let connections = try JSONDecoder().decode(UsageConnections.self, from: legacy)
        #expect(connections.claudeOnline == nil && connections.gemini?.automatic == nil)
    }

    @Test func claudeIgnoresInvalidGrantsAndHonorsCooldown() throws {
        let data = Data(
            #"""
            {"five_hour":{"utilization":24},"cedar_ember":{"eligible":true,"cooldown_until":"2029-01-03T03:04:05Z",
            "grants":[{"resets_left":2,"usable_now":true,"type":"full","ends_at":"2030-01-03T03:04:05Z"},
            {"resets_left":1,"paused":true},{"resets_left":1,"ends_at":"2020-01-01T00:00:00Z"}]}}
            """#.utf8)
        let reading = try UsageDecoder.claudeOnline(data, plan: "Max", now: now)
        #expect(reading.credits.count == 1)
        let credit = try #require(reading.credits.first)
        #expect(credit.count == 2 && credit.ready == 0)
        #expect(!credit.active(at: .distantFuture))
        #expect(reading.limits.first?.used == 24)
    }

    @Test func codexReadsOnlyApplicableAndUnexpiredCredits() {
        let usage = Data(
            #"{"rate_limit_reset_credits":{"available_count":2,"applicable_available_count":1}}"#.utf8)
        let details = Data(
            #"""
            {"credits":[{"status":"used"},{"status":"available"},{"is_supported_by_plan":false},
            {"expires_at":"2030-03-01T00:00:00Z"},{"expires_at":"2021-01-01T00:00:00Z"}]}
            """#.utf8)
        let credits = ResetCredits.codex(usage, details: details, now: now)
        #expect(credits.map(\.ready) == [1, 0])
        #expect(credits.first?.expires != nil)
        #expect(ResetCredits.codex(usage, details: nil, now: now) == [.init(count: 2, ready: 1, expires: nil)])
    }
}
