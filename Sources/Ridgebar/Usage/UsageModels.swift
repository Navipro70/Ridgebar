import Foundation

enum UsageProvider: String, CaseIterable, Sendable {
    case claude = "Claude", codex = "Codex", gemini = "Gemini"

    var planURL: URL {
        switch self {
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        case .codex: URL(string: "https://chatgpt.com/codex/settings/usage")!
        case .gemini: URL(string: "https://one.google.com/about/google-ai-plans/")!
        }
    }

    var usageURL: URL {
        self == .gemini ? URL(string: "https://gemini.google.com/app")! : planURL
    }
}

struct UsageLimit: Equatable, Sendable {
    var provider: String
    var plan: String
    var period: String
    var used: Double?
    var reset: Date?

    func isCurrent(at date: Date) -> Bool { reset.map { $0 > date } ?? true }
}

struct UsageReading: Equatable, Sendable {
    var limits: [UsageLimit]
    var fetched: Date
}

enum UsageError: Error, Equatable {
    case claudeCache, codexSessions, signIn, unavailable, rateLimited, expired

    var message: String {
        switch self {
        case .claudeCache: L("Run /usage in Claude Code, then refresh.")
        case .codexSessions: L("Complete a turn in Codex, then refresh.")
        case .signIn: L("Sign in to Codex again or use local sessions.")
        case .unavailable: L("Codex usage is unavailable. Try again later.")
        case .rateLimited: L("Codex is busy. Wait a few minutes before refreshing.")
        case .expired: L("These limits have reset. Refresh the source.")
        }
    }
}

/// Only user choices go into defaults. Provider snapshots live in memory.
struct UsageConnections: Codable, Equatable, Sendable {
    enum Codex: String, Codable { case sessions, online }

    static let claudePlans = ["", "Pro", "Max", "Ultra", "Team", "Enterprise"]
    var claude: String?
    var codex: Codex?
    var gemini: GeminiUsage?

    func contains(_ provider: UsageProvider) -> Bool {
        switch provider {
        case .claude: claude != nil
        case .codex: codex != nil
        case .gemini: gemini != nil
        }
    }
}

struct GeminiUsage: Codable, Equatable, Sendable {
    static let plans = ["Google AI", "Plus", "Pro", "Ultra", "Ultra 5×", "Ultra 20×"]

    struct Window: Codable, Equatable, Sendable {
        var used: Int
        var reset: Date
    }

    var plan = "Google AI"
    var fiveHour: Window?
    var sevenDay: Window?

    func limits(at now: Date) -> [UsageLimit] {
        let label = Self.plans.contains(plan) ? plan : "Google AI"
        let windows = [("5h", fiveHour), ("7d", sevenDay)]
        let limits = windows.compactMap { period, window -> UsageLimit? in
            guard let window, window.reset > now, (0...100).contains(window.used) else { return nil }
            return UsageLimit(provider: "Gemini", plan: label, period: period,
                              used: Double(window.used), reset: window.reset)
        }
        if !limits.isEmpty { return limits }
        return [UsageLimit(provider: "Gemini", plan: label, period: "", used: nil, reset: nil)]
    }
}
