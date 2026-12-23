import Foundation

enum RecordingFiles {
    static func complete(_ partial: URL) throws -> URL {
        let final = partial.deletingLastPathComponent().appending(
            path: String(partial.lastPathComponent.dropFirst()))
        try FileManager.default.moveItem(at: partial, to: final)
        return final
    }

    /// Retention is opt-in. Only consider files our own encoder created, even if
    /// other movies have since been added to the same folder.
    static func register(_ movie: URL, defaults: UserDefaults = .standard) {
        let key = "savedRecordings"
        let folder = movie.deletingLastPathComponent()
        let files = FileManager.default
        var names = defaults.stringArray(forKey: key) ?? []
        names.insert(movie.lastPathComponent, at: 0)
        names = names.filter { name in
            guard
                name.wholeMatch(
                    of:
                        /Screen Recording [0-9]{4}-[0-9]{2}-[0-9]{2} at [0-9]{2}\.[0-9]{2}\.[0-9]{2}-[A-F0-9]{6}\.mp4/
                ) != nil
            else { return false }
            let values = try? folder.appending(path: name).resourceValues(forKeys: [
                .isRegularFileKey, .isSymbolicLinkKey,
            ])
            return values?.isRegularFile == true && values?.isSymbolicLink == false
        }
        if defaults.bool(forKey: "trimRecordings") {
            for name in names.dropFirst(20) {
                do {
                    try files.trashItem(at: folder.appending(path: name), resultingItemURL: nil)
                    names.removeAll { $0 == name }
                } catch { continue }
            }
        }
        defaults.set(names, forKey: key)
    }
}
