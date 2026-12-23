import Foundation
import Security

/// Explicit online mode only. No shell, token persistence, renewal or redemption.
enum ClaudeUsageService {
    private struct Login: Decodable {
        struct OAuth: Decodable { let accessToken: String }
        let claudeAiOauth: OAuth
    }

    private static func authorization() throws -> String {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "Claude Code-credentials",
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data,
            let token = try? JSONDecoder().decode(Login.self, from: data).claudeAiOauth.accessToken,
            !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw UsageError.claudeAccess }
        return "Bearer " + token
    }

    @concurrent static func fetch(plan: String) async throws -> UsageReading {
        var request = URLRequest(
            url: URL(string: "https://api.anthropic.com/api/oauth/usage?cedar_ember=1&skip_spend=1")!)
        request.setValue(try authorization(), forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        try Task.checkCancellation()
        let session = URLSession(
            configuration: CodexUsageService.configuration(), delegate: CodexUsageService.NoRedirect(),
            delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try UsageDecoder.claudeOnline(data, plan: plan, now: .now)
        case 401, 403: throw UsageError.claudeAccess
        case 429: throw UsageError.rateLimited
        default: throw UsageError.unavailable
        }
    }
}
