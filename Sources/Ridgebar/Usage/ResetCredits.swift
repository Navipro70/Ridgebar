import Foundation

/// A banked credit is independent of the automatic renewal of a quota window.
struct ResetCredit: Equatable, Sendable {
    let count: Int
    let ready: Int
    let expires: Date?
    var scope: String? = nil

    func active(at date: Date) -> Bool { count > 0 && (expires ?? .distantFuture) > date }
}

enum ResetCredits {
    static func date(_ string: String?) -> Date? {
        guard let string else { return nil }
        return (try? Date(string, strategy: .iso8601))
            ?? (try? Date(string, strategy: .iso8601.time(includingFractionalSeconds: true)))
    }

    typealias Object = [String: Any]
    static func object(_ data: Data) -> Object {
        (try? JSONSerialization.jsonObject(with: data) as? Object) ?? [:]
    }

    static func claude(_ usage: Object, now: Date) -> [ResetCredit] {
        guard let info = usage["cedar_ember"] as? Object, info["eligible"] as? Bool == true,
            let grants = info["grants"] as? [Object]
        else { return [] }
        let cooling = (date(info["cooldown_until"] as? String) ?? .distantPast) > now
        return grants.compactMap { grant in
            guard grant["paused"] as? Bool != true,
                (date(grant["starts_at"] as? String) ?? .distantPast) <= now
            else { return nil }
            let usable = grant["usable_now"] as? Bool == true
            let count = max(usable ? 1 : 0, grant["resets_left"] as? Int ?? 0)
            let scope = ["weekly": "7d", "session": "5h", "full": "5h + 7d"][grant["type"] as? String ?? ""]
            let credit = ResetCredit(
                count: min(count, 999), ready: usable && !cooling ? min(count, 999) : 0,
                expires: date(grant["ends_at"] as? String), scope: scope)
            return credit.active(at: now) ? credit : nil
        }
    }

    static func codex(_ usage: Data, details: Data?, now: Date) -> [ResetCredit] {
        let summary = object(usage)["rate_limit_reset_credits"] as? Object
        let applicable = summary?["applicable_available_count"] as? Int
        let body = details.map(object)
        if let credits = body?["credits"] as? [Object] {
            var slots = max(0, applicable ?? credits.count)
            return credits.compactMap { item -> ResetCredit? in
                guard (item["status"] as? String ?? "available").lowercased() == "available",
                    item["is_supported_by_plan"] as? Bool != false
                else { return nil }
                let expires = date(item["expires_at"] as? String)
                guard expires ?? .distantFuture > now else { return nil }
                return ResetCredit(count: 1, ready: 0, expires: expires)
            }.sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
                .map { item in
                    defer { slots -= 1 }
                    return ResetCredit(count: 1, ready: slots > 0 ? 1 : 0, expires: item.expires)
                }
        }
        let count = min(
            999, body?["available_count"] as? Int ?? summary?["available_count"] as? Int ?? applicable ?? 0)
        return count > 0 ? [.init(count: count, ready: max(0, min(count, applicable ?? count)), expires: nil)] : []
    }

    static func gemini(_ value: Any?, now: Date) -> [ResetCredit] {
        if let items = value as? [Object] {
            return items.compactMap { item in
                let buckets = (item["bucket_ids"] ?? item["bucketIds"]) as? [String] ?? []
                guard buckets.isEmpty || buckets.contains(where: { $0.hasPrefix("gemini-") }) else { return nil }
                let count = min(999, (item["remaining_count"] ?? item["remainingCount"]) as? Int ?? 1)
                let end = date((item["expire_time"] ?? item["expireTime"]) as? String)
                let credit = ResetCredit(
                    count: count, ready: item["claimable"] as? Bool == true ? count : 0, expires: end)
                return credit.active(at: now) ? credit : nil
            }
        }
        guard let info = value as? Object, let total = info["total_remaining"] as? Int, total > 0 else {
            return []
        }
        let count = min(999, total)
        return [.init(count: count, ready: max(0, min(count, info["claimable_count"] as? Int ?? 0)), expires: nil)]
    }
}
