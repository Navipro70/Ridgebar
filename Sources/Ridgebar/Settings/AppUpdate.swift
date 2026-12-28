import AppKit
import CryptoKit

/// Only user-initiated checks. The build pointer is a hint, never a trust anchor.
enum ReleaseArchive {
    static let base = "https://github.com/Navipro70/Ridgebar/releases"
    static let key = Data(base64Encoded: "bwyvvgSwZj1TnELxC7RzENe5r5/ZFm3yBcnuboSuBbo=")!

    static func fetch(_ path: String, limit: Int) async throws -> Data {
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= limit
        else { throw URLError(.badServerResponse) }
        return try Data(contentsOf: file)
    }

    static func latest() async throws -> Int {
        let data = try await fetch("/latest/download/build.txt", limit: 32)
        guard
            let build = Int(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
            build > 0
        else { throw URLError(.cannotParseResponse) }
        return build
    }

    static func verify(_ data: Data, signature: Data, publicKey: Data = key) throws {
        let signingKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
        guard signingKey.isValidSignature(signature, for: data) else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func run(_ path: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = args
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }

    @concurrent static func stage(
        build: Int, current: Int, in directory: URL, signing: UpdateSigning
    ) async throws -> URL {
        guard build > current else { throw CocoaError(.fileReadCorruptFile) }
        let path = "/download/build-\(build)/Ridgebar.zip"
        let signature = try await fetch(path + ".sig", limit: 64)
        let data = try await fetch(path, limit: 64 << 20)
        try verify(data, signature: signature)
        let archive = directory.appending(path: "Ridgebar.zip")
        try data.write(to: archive, options: .withoutOverwriting)
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, directory.path])
        let app = directory.appending(path: "Ridgebar.app")
        try prepare(app, build: build, installed: Bundle.main.bundleURL, signing: signing)
        return app
    }

    /// Only run after authenticating the entire archive and confirming installation.
    static func prepare(_ app: URL, build: Int, installed: URL, signing: UpdateSigning) throws {
        let widget = app.appending(path: "Contents/PlugIns/RidgebarWidget.appex")
        let root = app.deletingLastPathComponent().resolvingSymlinksInPath()
        guard let info = Bundle(url: app), info.bundleIdentifier == "com.navipro70.Ridgebar",
            info.infoDictionary?["CFBundleVersion"] as? String == String(build),
            let ext = Bundle(url: widget), ext.bundleIdentifier == "com.navipro70.Ridgebar.widget",
            ext.infoDictionary?["CFBundleVersion"] as? String == String(build),
            app.resolvingSymlinksInPath().path == root.appending(path: "Ridgebar.app").path,
            widget.resolvingSymlinksInPath().path == root.appending(
                path: "Ridgebar.app/Contents/PlugIns/RidgebarWidget.appex").path,
            let executable = info.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
        else { throw CocoaError(.fileReadCorruptFile) }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        do {
            if case .development(let signer) = signing, try UpdateSigning.read(app) == .adHoc {
                let args = ["--force", "--sign", try signer.resolve()]
                try run("/usr/bin/codesign", args + ["--preserve-metadata=entitlements", widget.path])
                try run("/usr/bin/codesign", args + [app.path])
                try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
            }
            try signing.verifyContinuity(from: installed, to: app)
        } catch {
            throw NSError(domain: "Ridgebar.Update", code: 1, userInfo: [
                NSLocalizedDescriptionKey: L("The update could not keep your signing identity. Ridgebar is unchanged. Check your signing certificate.")
            ])
        }
    }

    static func swap(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}

@Observable @MainActor final class AppUpdate {
    private(set) var busy = false
    private(set) var installing = false

    func check(recorder: Recorder, shade: DisplayShade) {
        guard !busy, recorder.phase == .idle else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                #if arch(arm64)
                    let current = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
                    let latest = try await ReleaseArchive.latest()
                    guard recorder.phase == .idle else { return }
                    guard latest > current else {
                        _ = alert(L("Ridgebar is up to date."))
                        return
                    }
                    let signing = try await UpdateSigning.installed()
                    var message = L("Install build %d and restart Ridgebar?", latest)
                    if case .development = signing {
                        message += "\n\n" + L("Ridgebar will use your Apple Development certificate to sign the verified ad hoc update locally and keep recording access.")
                    }
                    guard recorder.phase == .idle, alert(message, confirm: true) else { return }
                    let destination = Bundle.main.bundleURL
                    let folder = destination.deletingLastPathComponent().appending(
                        path: ".ridgebar-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(
                        at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                    var cleanup = true
                    defer { if cleanup { try? FileManager.default.removeItem(at: folder) } }
                    let app = try await ReleaseArchive.stage(build: latest, current: current, in: folder, signing: signing)
                    guard recorder.phase == .idle else { return }
                    installing = true
                    defer { installing = false }
                    try ReleaseArchive.swap(app, destination)
                    shade.stop()
                    do {
                        let config = NSWorkspace.OpenConfiguration()
                        config.createsNewApplicationInstance = true
                        _ = try await NSWorkspace.shared.openApplication(at: destination, configuration: config)
                    } catch {
                        shade.start()
                        do { try ReleaseArchive.swap(app, destination) } catch {
                            cleanup = false
                            throw error
                        }
                        throw error
                    }
                    try? FileManager.default.removeItem(at: folder)
                    cleanup = false
                    installing = false
                    NSApp.terminate(nil)
                #else
                    _ = alert(L("Updates require Apple silicon."))
                #endif
            } catch { _ = alert(L("Update failed") + "\n" + error.localizedDescription) }
        }
    }

    private func alert(_ message: String, confirm: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Ridgebar"
        alert.informativeText = message
        if confirm {
            alert.addButton(withTitle: L("Install and restart"))
            alert.addButton(withTitle: L("Cancel"))
        }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
