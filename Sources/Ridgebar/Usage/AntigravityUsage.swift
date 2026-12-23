import Foundation

enum AntigravityUsage {
    static func read(plan: String, home: URL) async throws -> UsageReading {
        let paths = ["/opt/homebrew/bin/agy", "/usr/local/bin/agy", home.appending(path: ".local/bin/agy").path]
        guard let path = paths.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw UsageError.agyMissing
        }
        let bytes = try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Data, Error>) in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(filePath: path)
                process.currentDirectoryURL = home
                process.arguments = ["usage", "--json"]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch {
                    reply.resume(throwing: UsageError.agyMissing)
                    return
                }
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timeout)
                defer { timeout.cancel() }
                var bytes = Data()
                while true {
                    let chunk = pipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    guard bytes.count + chunk.count <= 1024 * 1024 else {
                        if process.isRunning { process.terminate() }
                        reply.resume(throwing: UsageError.agyFailed)
                        return
                    }
                    bytes.append(chunk)
                }
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    reply.resume(throwing: UsageError.agyFailed)
                    return
                }
                reply.resume(returning: bytes)
            }
        }
        try Task.checkCancellation()
        return try decode(bytes, plan: plan, now: .now)
    }

    static func decode(_ data: Data, plan: String, now: Date) throws -> UsageReading {
        typealias Object = ResetCredits.Object
        let root = ResetCredits.object(data)
        guard root["status"] as? String == "SUCCESS",
            let command = root["command"] as? Object, command["name"] as? String == "usage",
            let body = command["data"] as? Object, let groups = body["groups"] as? [Object]
        else {
            throw UsageError.agyFailed
        }
        let buckets = groups.flatMap { $0["buckets"] as? [Object] ?? [] }
        let limits = ["5h", "weekly"].compactMap { window -> UsageLimit? in
            guard let bucket = buckets.first(where: { $0["id"] as? String == "gemini-" + window }),
                let remaining = bucket["remaining_fraction"] as? Double, (0...1).contains(remaining)
            else { return nil }
            let reset = ResetCredits.date(bucket["reset_time"] as? String)
            return UsageLimit(
                provider: "Gemini", plan: plan, period: window == "weekly" ? "7d" : "5h",
                used: (1 - remaining) * 100, reset: reset?.timeIntervalSince1970 == 0 ? nil : reset)
        }
        guard !limits.isEmpty else { throw UsageError.agyFailed }
        return UsageReading(
            limits: limits, fetched: now, credits: ResetCredits.gemini(body["banked_resets"], now: now))
    }
}
