import Foundation

struct WidgetSnapshot: Codable, Sendable {
    struct Quota: Codable, Sendable {
        let name: String
        let period: String
        let percent: Double?
        let reset: Date?
    }
    let timestamp: Date
    let chip: String
    let cpu: Double?
    let gpu: Double?
    let memory: Double?
    let disk: Double?
    let limits: [Quota]
    let recent: [String]
    let cpuProcesses: [String]

    static var file: URL {
        let home = getpwuid(getuid())?.pointee.pw_dir.map { String(cString: $0) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appending(
            path: "Library/Application Support/Ridgebar/Widgets/summary.json")
    }

    func write() throws {
        let folder = Self.file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
    }
}
