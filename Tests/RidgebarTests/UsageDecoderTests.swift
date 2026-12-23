import Foundation
import Testing
@testable import Ridgebar

struct UsageDecoderTests {
    private let fetched = Date(timeIntervalSince1970: 1_798_500_000)

    @Test(arguments: ["pro", "pro_lite", "ProLite"])
    func weeklyOnlyIsNeverCalledFiveHours(plan: String) throws {
        let response = """
        {"plan_type":"\(plan)","rate_limit":{
          "primary_window":{"used_percent":26,"limit_window_seconds":604800,"reset_at":1798650000},
          "secondary_window":null
        }}
        """
        let result = try UsageDecoder.codexOnline(Data(response.utf8), fetched: fetched)
        #expect(result.limits == [UsageLimit(provider: "Codex", plan: plan == "pro" ? "Pro" : "Pro Lite",
                                            period: "7d", used: 26, reset: Date(timeIntervalSince1970: 1_798_650_000))])
    }

    @Test func windowsAreSortedByDurationAndResetAtWins() throws {
        let response = """
        {"plan_type":"plus","rate_limit":{
          "primary_window":{"used_percent":12,"limit_window_seconds":604800,"reset_at":1798650000,"reset_after_seconds":50},
          "secondary_window":{"used_percent":102.5,"limit_window_seconds":18000,"reset_after_seconds":7600}
        }}
        """
        let result = try UsageDecoder.codexOnline(Data(response.utf8), fetched: fetched)
        #expect(result.limits.map(\.period) == ["5h", "7d"])
        #expect(result.limits.map(\.used) == [100, 12])
        #expect(result.limits.map(\.reset) == [fetched.addingTimeInterval(7600), Date(timeIntervalSince1970: 1_798_650_000)])
    }

    @Test(arguments: ["pro", "pro_lite"])
    func proPrefersReportedWeekButKeepsLoneFiveHourWindow(plan: String) throws {
        let both = Data("""
        {"plan_type":"\(plan)","rate_limit":{
          "primary_window":{"used_percent":70,"limit_window_seconds":18000,"reset_at":1798500100},
          "secondary_window":{"used_percent":15,"limit_window_seconds":604800,"reset_at":1798650000}
        }}
        """.utf8)
        let week = try UsageDecoder.codexOnline(both, fetched: fetched)
        #expect(week.limits.map(\.period) == ["7d"])
        #expect(week.limits.map(\.used) == [15])
        #expect(week.limits.first?.reset == Date(timeIntervalSince1970: 1_798_650_000))

        let short = Data("""
        {"plan_type":"\(plan)","rate_limit":{"primary_window":{"used_percent":70,"limit_window_seconds":18000}}}
        """.utf8)
        let lone = try UsageDecoder.codexOnline(short, fetched: fetched)
        #expect(lone.limits.map(\.period) == ["5h"])
        #expect(lone.limits.first?.reset == nil)
    }

    @Test func absentAndNonstandardDurations() throws {
        let data = Data(#"{"rate_limit":{"primary_window":{"used_percent":8},"secondary_window":{"limit_window_seconds":3600,"used_percent":0}}}"#.utf8)
        let result = try UsageDecoder.codexOnline(data, fetched: fetched)
        #expect(result.limits.map(\.period) == ["1h", "—"])
        #expect(result.limits.allSatisfy { $0.reset == nil })
        #expect(throws: UsageError.unavailable) {
            try UsageDecoder.codexOnline(Data(#"{"rate_limit":{}}"#.utf8), fetched: fetched)
        }
    }

    @Test func corruptResetCannotOverflowTheCountdown() throws {
        let response = Data(#"{"rate_limit":{"primary_window":{"used_percent":7,"reset_at":1e250,"reset_after_seconds":1e250}}}"#.utf8)
        let result = try UsageDecoder.codexOnline(response, fetched: fetched)
        #expect(result.limits.first?.reset == nil)
    }

    private func event(at time: String, used: Int, id: String = "codex") -> String {
        """
        {"type":"event_msg","timestamp":"2026-12-01T\(time)Z","payload":{"type":"token_count","rate_limits":{"limit_id":"\(id)","plan_type":"pro_lite","primary":{"window_minutes":10080,"used_percent":\(used),"resets_at":1796400000}}}}
        """
    }

    @Test func onlyQuotaEventsAndMainLimitAreUsed() throws {
        let tail = [
            event(at: "10:00:00", used: 11),
            event(at: "12:45:00.123", used: 26),
            event(at: "13:45:00", used: 42, id: "codex_other"),
            event(at: "14:00:00", used: 76).replacingOccurrences(of: "token_count", with: "user_message"),
            #"{"rate_limits":{"primary":{"used_percent":75}}}"#,
            #"{"type":"unfinished""#
        ].joined(separator: "\n")
        let reading = try #require(UsageDecoder.codexSession(Data(tail.utf8)))
        #expect(reading.limits.map(\.period) == ["7d"])
        #expect(reading.limits.map(\.used) == [26])
        #expect(reading.limits.first?.reset == Date(timeIntervalSince1970: 1_796_400_000))
        #expect(reading.limits.first?.plan == "Pro Lite")
    }

    @Test func newestQuotaEventAcrossRollouts() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let newest = String(repeating: "x", count: 1_100_000) + "\n" + event(at: "13:00:00", used: 38)
        try Data(newest.utf8).write(to: root.appending(path: "rollout-a.jsonl"))
        try Data(event(at: "12:00:00", used: 22).utf8).write(to: root.appending(path: "rollout-b.jsonl"))
        try Data(event(at: "14:00:00", used: 88).utf8).write(to: root.appending(path: "other.jsonl"))
        #expect(try UsageReader.codexSessions(root: root).limits.first?.used == 38)
    }

    @Test func sessionTailSupportsNonzeroOffsetsAndSkipsIncompleteDuplicateMarkers() throws {
        let valid = event(at: "12:00:00", used: 23)
        let invalid = #"{ "rate_limits":null, "nested":{"rate_limits":"partial""#
        let data = Data(("discard\n" + valid + "\r\n\n" + invalid).utf8)
        let tail = data.dropFirst(8)
        #expect(UsageDecoder.codexSession(tail)?.limits.first?.used == 23)
        #expect(UsageDecoder.codexSession(Data(invalid.utf8)) == nil)
        #expect(UsageDecoder.codexSession(Data()) == nil)
    }

    @Test func readOnlyCustomProfilesAndNoSilentAccountFallback() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        let profile = root.appending(path: "profile")
        let sessions = profile.appending(path: "sessions")
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: sessions, withIntermediateDirectories: true)
        let environment = ["CLAUDE_CONFIG_DIR": profile.path, "CODEX_HOME": profile.path]
        let cache = Data(#"{"cachedUsageUtilization":{"fetchedAtMs":1780000000000,"utilization":{"five_hour":{"utilization":83}}}}"#.utf8)
        let snapshot = profile.appending(path: ".claude.json")
        try cache.write(to: snapshot)
        let rollout = sessions.appending(path: "rollout-example.jsonl")
        let data = Data(event(at: "15:25:00", used: 67).utf8)
        try data.write(to: rollout)
        let claude = try await UsageReader.read(.claude(plan: "Pro"), home: root, environment: environment)
        let codex = try await UsageReader.read(.codex(.sessions), home: root, environment: environment)
        #expect(claude.limits.first?.used == 83)
        #expect(codex.limits.first?.used == 67)
        #expect(try Data(contentsOf: snapshot) == cache)
        #expect(try Data(contentsOf: rollout) == data)
        await #expect(throws: UsageError.signIn) {
            try await UsageReader.read(.codex(.online), home: root, environment: environment)
        }
        await #expect(throws: UsageError.claudeCache) {
            try await UsageReader.read(.claude(plan: ""), home: root, environment: [:])
        }
        try files.createSymbolicLink(at: root.appending(path: ".claude.json"), withDestinationURL: snapshot)
        await #expect(throws: UsageError.claudeCache) {
            try await UsageReader.read(.claude(plan: ""), home: root, environment: [:])
        }
    }

    @Test func claudePercentagesAndPreciseResetDates() throws {
        let data = Data("""
        {"cachedUsageUtilization":{"fetchedAtMs":1798500000000,"utilization":{
          "five_hour":{"utilization":87,"resets_at":"2026-12-29T01:02:03.456789+00:00"},
          "seven_day":null,
          "seven_day_oauth_apps":{"utilization":43,"resets_at":"2026-12-29T00:02:03-01:00"}
        }}}
        """.utf8)
        let result = try UsageDecoder.claude(data, plan: "Max")
        #expect(result.fetched == fetched)
        #expect(result.limits.map(\.period) == ["5h", "7d"])
        #expect(result.limits.map(\.used) == [87, 43])
        let first = try #require(result.limits[0].reset)
        let second = try #require(result.limits[1].reset)
        #expect(abs(first.timeIntervalSince(second) - 0.456789) < 0.001)
        #expect(result.limits.allSatisfy { $0.plan == "Max" })
    }

    @Test func claudeAggregateWindowsIgnoreModelSpecificQuota() throws {
        let data = Data("""
        {"cachedUsageUtilization":{"fetchedAtMs":1798500000000,"utilization":{"limits":[
          {"kind":"weekly_scoped","percent":99},
          {"kind":"weekly_all","percent":17},
          {"kind":"session","percent":33}
        ]}}}
        """.utf8)
        let result = try UsageDecoder.claude(data, plan: "")
        #expect(result.limits.map(\.used) == [33, 17])
        #expect(throws: UsageError.claudeCache) { try UsageDecoder.claude(Data(), plan: "") }
    }

    @Test func privateUsageRequestConstruction() throws {
        let config = CodexUsageService.configuration()
        #expect(config.urlCache == nil)
        #expect(config.urlCredentialStorage == nil)
        #expect(config.httpCookieStorage == nil)
        #expect(config.httpShouldSetCookies == false)
        let id = UUID().uuidString
        let data = Data(#"{"tokens":{"access_token":"\#(UUID().uuidString)","account_id":"\#(id)"}}"#.utf8)
        let request = try CodexUsageService.request(login: data)
        #expect(request.url?.absoluteString == "https://chatgpt.com/backend-api/wham/usage")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "ChatGPT-Account-Id") == id)
        let invalid = Data(#"{"tokens":{"access_token":"\r\n"}}"#.utf8)
        #expect(throws: UsageError.signIn) { try CodexUsageService.request(login: invalid) }
    }

    @Test func rejectsHTTPRedirectWithoutSendingARequest() async throws {
        let session = URLSession(configuration: CodexUsageService.configuration())
        defer { session.invalidateAndCancel() }
        let url = UsageProvider.codex.planURL
        let task = session.dataTask(with: url) // Suspended. No network access.
        let redirected = try #require(URL(string: "https://example.invalid"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                                                   headerFields: ["Location": redirected.absoluteString]))
        let rejected = await withCheckedContinuation { continuation in
            CodexUsageService.NoRedirect().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                      newRequest: URLRequest(url: redirected)) { request in
                continuation.resume(returning: request == nil)
            }
        }
        #expect(rejected)
    }
}
