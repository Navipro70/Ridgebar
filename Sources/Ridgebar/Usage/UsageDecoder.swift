import Foundation

/// Decode only quota fields. CLI account profiles, session content and API credits
/// are not part of a usage reading.
enum UsageDecoder {
    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    private static func timestamp(_ text: String?) -> Date? {
        guard let text else { return nil }
        return (try? Date(text, strategy: .iso8601)) ??
               (try? Date(text, strategy: .iso8601.time(includingFractionalSeconds: true)))
    }

    private static func percentage(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(100, max(0, value))
    }

    private struct ClaudeConfig: Decodable {
        struct Cache: Decodable {
            let fetchedAtMs: Double
            let utilization: Quotas
        }

        struct Quotas: Decodable {
            let fiveHour, sevenDay, sevenDayOauthApps: Window?
            let limits: [Window]?
        }

        struct Window: Decodable {
            let kind: String?
            let utilization, percent: Double?
            let resetsAt: String?
        }

        let cachedUsageUtilization: Cache
    }

    static func claude(_ data: Data, plan: String) throws -> UsageReading {
        guard let cache = try? decoder().decode(ClaudeConfig.self, from: data).cachedUsageUtilization,
              cache.fetchedAtMs > 0, cache.fetchedAtMs / 1000 < Date.distantFuture.timeIntervalSince1970
        else { throw UsageError.claudeCache }
        let fetched = Date(timeIntervalSince1970: cache.fetchedAtMs / 1000)
        let envelope = ResetCredits.object(data)["cachedUsageUtilization"] as? ResetCredits.Object
        let usage = envelope?["utilization"] as? ResetCredits.Object ?? [:]
        return try claudeReading(cache.utilization, plan: plan, fetched: fetched,
                                 credits: ResetCredits.claude(usage, now: fetched))
    }

    static func claudeOnline(_ data: Data, plan: String, now: Date) throws -> UsageReading {
        let quotas = try decoder().decode(ClaudeConfig.Quotas.self, from: data)
        return try claudeReading(quotas, plan: plan, fetched: now,
                                 credits: ResetCredits.claude(ResetCredits.object(data), now: now))
    }

    private static func claudeReading(_ quotas: ClaudeConfig.Quotas, plan: String, fetched: Date,
                                      credits: [ResetCredit]) throws -> UsageReading {
        let label = UsageConnections.claudePlans.contains(plan) ? plan : ""
        func limit(_ period: String, kind: String, window: ClaudeConfig.Window?) -> UsageLimit? {
            let aggregate = quotas.limits?.first { $0.kind == kind }
            guard let used = percentage(window?.utilization ?? aggregate?.percent) else { return nil }
            let reset = timestamp(window?.resetsAt ?? aggregate?.resetsAt)
            return UsageLimit(provider: "Claude", plan: label, period: period, used: used, reset: reset)
        }
        let limits = [
            limit("5h", kind: "session", window: quotas.fiveHour),
            limit("7d", kind: "weekly_all", window: quotas.sevenDay ?? quotas.sevenDayOauthApps)
        ].compactMap { $0 }
        guard !limits.isEmpty else { throw UsageError.claudeCache }
        return UsageReading(limits: limits, fetched: fetched, credits: credits)
    }

    // The local log uses window_minutes + resets_at, the usage service
    // limit_window_seconds + reset_at. Either slot can hold the weekly quota.
    private struct CodexWindow: Decodable {
        let usedPercent, resetsAt, resetAt, resetAfterSeconds: Double?
        let windowMinutes, limitWindowSeconds: Int?

        var duration: Int? {
            if let seconds = limitWindowSeconds, seconds > 0 { return seconds }
            guard let minutes = windowMinutes, minutes > 0, minutes <= Int.max / 60 else { return nil }
            return minutes * 60
        }

        var period: String {
            guard let duration else { return "—" }
            for (unit, seconds) in [("d", 86_400), ("h", 3_600), ("m", 60)] where duration % seconds == 0 {
                return "\(duration / seconds)\(unit)"
            }
            return "\(duration)s"
        }

        func reset(at now: Date) -> Date? {
            if let epoch = resetsAt ?? resetAt, epoch > 0, epoch < Date.distantFuture.timeIntervalSince1970 {
                return Date(timeIntervalSince1970: epoch)
            }
            if let delay = resetAfterSeconds, delay >= 0, delay < Date.distantFuture.timeIntervalSince(now) {
                return now.addingTimeInterval(delay)
            }
            return nil
        }
    }

    private struct CodexLimits: Decodable {
        let limitId, planType: String?
        let primary, secondary, primaryWindow, secondaryWindow: CodexWindow?

        func reading(plan: String?, fetched: Date) -> UsageReading? {
            guard limitId == nil || limitId == "codex" else { return nil }
            let windows = [primary ?? primaryWindow, secondary ?? secondaryWindow]
                .compactMap { $0 }
                .sorted { ($0.duration ?? .max) < ($1.duration ?? .max) }
            let label = planName(plan ?? planType)
            let limits = windows.compactMap { window -> UsageLimit? in
                guard let used = percentage(window.usedPercent) else { return nil }
                return UsageLimit(provider: "Codex", plan: label, period: window.period,
                                  used: used, reset: window.reset(at: fetched))
            }
            // Pro and Pro Lite use the weekly view when available. Do not lose
            // the only reading if a rollout contains just a short window.
            if label == "Pro" || label == "Pro Lite", let week = limits.first(where: { $0.period == "7d" }) {
                return UsageReading(limits: [week], fetched: fetched)
            }
            return limits.isEmpty ? nil : UsageReading(limits: limits, fetched: fetched)
        }

        private func planName(_ value: String?) -> String {
            switch value?.lowercased() {
            case "pro_lite", "prolite", "pro-lite": "Pro Lite"
            case "free", "go", "plus", "pro", "team", "business", "enterprise", "edu": value?.capitalized ?? ""
            default: ""
            }
        }
    }

    private struct CodexEvent: Decodable {
        struct Payload: Decodable {
            let type: String
            let rateLimits: CodexLimits
        }
        let timestamp: String
        let type: String
        let payload: Payload
    }

    static func codexSession(_ tail: Data) -> UsageReading? {
        let marker = Data(#""rate_limits""#.utf8)
        let newline = Data([10])
        let json = decoder()
        // A tail can contain thousands of lines. Locate just the candidate events, newest first.
        var end = tail.endIndex
        while !Task.isCancelled,
            let match = tail.range(of: marker, options: .backwards, in: tail.startIndex..<end)
        {
            let start = tail.range(of: newline, options: .backwards, in: tail.startIndex..<match.lowerBound)?
                .upperBound ?? tail.startIndex
            let stop = tail.range(of: newline, in: match.upperBound..<end)?.lowerBound ?? end
            let line = tail[start..<stop]
            end = start
            guard let event = try? json.decode(CodexEvent.self, from: line),
                  event.type == "event_msg", event.payload.type == "token_count",
                  let fetched = timestamp(event.timestamp),
                  let reading = event.payload.rateLimits.reading(plan: nil, fetched: fetched) else { continue }
            return reading
        }
        return nil
    }

    private struct CodexResponse: Decodable {
        let planType: String?
        let rateLimit: CodexLimits
    }

    static func codexOnline(_ data: Data, fetched: Date) throws -> UsageReading {
        guard let result = try? decoder().decode(CodexResponse.self, from: data),
              let reading = result.rateLimit.reading(plan: result.planType, fetched: fetched)
        else { throw UsageError.unavailable }
        return reading
    }
}
