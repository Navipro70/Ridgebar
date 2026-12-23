import Foundation

enum UsageSource: Equatable, Sendable {
    case claude(plan: String)
    case antigravity(plan: String)
    case claudeOnline(plan: String)
    case codex(UsageConnections.Codex)
}

enum UsageReader {
    @concurrent
    static func read(_ source: UsageSource) async throws -> UsageReading {
        try await read(source, home: FileManager.default.homeDirectoryForCurrentUser,
                       environment: ProcessInfo.processInfo.environment)
    }

    @concurrent
    static func read(_ source: UsageSource, home: URL, environment: [String: String]) async throws -> UsageReading {
        try Task.checkCancellation()
        func directory(_ key: String, fallback: URL) -> URL {
            guard let path = environment[key], path.hasPrefix("/") else { return fallback }
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        switch source {
        case .antigravity(let plan): return try await AntigravityUsage.read(plan:plan,home:home)
        case .claudeOnline(let plan): return try await ClaudeUsageService.fetch(plan:plan)
        case .claude(let plan):
            let config = directory("CLAUDE_CONFIG_DIR", fallback: home).appending(path: ".claude.json")
            guard let data = try? readFile(config, maximum: 16 * 1024 * 1024) else { throw UsageError.claudeCache }
            return try UsageDecoder.claude(data, plan: plan)

        case .codex(let mode):
            let root = directory("CODEX_HOME", fallback: home.appending(path: ".codex"))
            switch mode {
            case .sessions:
                return try codexSessions(root: root.appending(path: "sessions"))
            case .online:
                guard let data = try? readFile(root.appending(path: "auth.json"), maximum: 256 * 1024)
                else { throw UsageError.signIn }
                return try await CodexUsageService.fetch(login: data)
            }
        }
    }

    private static func readFile(_ url: URL, maximum: Int, tail: Bool = false) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard tail || size <= maximum else { throw CocoaError(.fileReadTooLarge) }
        try handle.seek(toOffset: size > maximum ? size - UInt64(maximum) : 0)
        return try handle.read(upToCount: maximum) ?? Data()
    }

    static func codexSessions(root: URL) throws -> UsageReading {
        // A resumed session can live in an older date folder. Rank by mtime,
        // then compare actual event timestamps across the bounded file tails.
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { throw UsageError.codexSessions }
        var candidates: [(url: URL, modified: Date)] = []
        for case let url as URL in files {
            try Task.checkCancellation()
            guard url.lastPathComponent.hasPrefix("rollout-"), url.pathExtension == "jsonl",
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  let date = info.contentModificationDate else { continue }
            if candidates.count == 8, let oldest = candidates.last, date <= oldest.modified { continue }
            candidates.append((url, date))
            candidates.sort { $0.modified > $1.modified }
            if candidates.count > 8 { candidates.removeLast() }
        }
        var latest: UsageReading?
        for (url, modified) in candidates {
            try Task.checkCancellation()
            if let latest, latest.fetched > modified { break }
            guard let tail = try? readFile(url, maximum: 1024 * 1024, tail: true),
                  let reading = UsageDecoder.codexSession(tail),
                  reading.fetched > (latest?.fetched ?? .distantPast) else { continue }
            latest = reading
        }
        guard let latest else { throw UsageError.codexSessions }
        return latest
    }
}
