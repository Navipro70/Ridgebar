import Foundation

/// Selected separately from the local sessions reader. The CLI keeps ownership
/// of its login. Only the access token and optional account header are used.
enum CodexUsageService {
    private struct Login: Decodable {
        struct Tokens: Decodable {
            let accessToken: String
            let accountId: String?
        }
        let tokens: Tokens
    }

    final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        return config
    }

    static func request(login: Data) throws -> URLRequest {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        func valid(_ value: String) -> Bool {
            !value.isEmpty && value.utf8.allSatisfy { (33...126).contains($0) }
        }
        guard let tokens = try? decoder.decode(Login.self, from: login).tokens,
              valid(tokens.accessToken) else { throw UsageError.signIn }
        var request = URLRequest(url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!)
        request.setValue("Bearer " + tokens.accessToken, forHTTPHeaderField: "Authorization")
        if let account = tokens.accountId, !account.isEmpty {
            guard valid(account) else { throw UsageError.signIn }
            request.setValue(account, forHTTPHeaderField: "ChatGPT-Account-Id")
        }
        return request
    }

    static func fetch(login: Data) async throws -> UsageReading {
        let request = try request(login: login)
        try Task.checkCancellation()
        let session = URLSession(configuration: configuration(), delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200:
            var result = try UsageDecoder.codexOnline(data, fetched: .now)
            try Task.checkCancellation()
            var creditRequest = request
            creditRequest.url = URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")
            let details = try? await session.data(for: creditRequest)
            let success = (details?.1 as? HTTPURLResponse)?.statusCode == 200
            result.credits = ResetCredits.codex(data,details:success ? details?.0 : nil,now:result.fetched)
            return result
        case 401, 403: throw UsageError.signIn
        case 429: throw UsageError.rateLimited
        default: throw UsageError.unavailable
        }
    }
}
