import Foundation

/// Host-owned files use the same locations in every signing mode.
nonisolated enum CatPaths {
    static let root = URL.applicationSupportDirectory.appending(path: "Cat", directoryHint: .isDirectory)
    static let database = root.appending(path: "CatDatabase.sqlite")
    static let templates = root.appending(path: "Templates", directoryHint: .isDirectory)
    static let keyring = root.appending(path: "OpenPGP", directoryHint: .isDirectory)
}

/// Managed files move with the templates directory. Keep external references absolute.
nonisolated enum TemplatePath {
    static func stored(_ file: URL, under root: URL) -> String {
        let base = root.standardizedFileURL.pathComponents
        let path = file.standardizedFileURL.pathComponents
        guard path.count > base.count, path.starts(with: base) else { return file.path }
        return path.dropFirst(base.count).joined(separator: "/")
    }

    static func resolve(_ path: String, under root: URL) throws -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, !path.contains("\0"), !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return root.appending(path: path)
    }
}
