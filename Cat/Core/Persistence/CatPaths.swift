import Foundation

/// Host-owned files use the same locations in every signing mode.
nonisolated enum CatPaths {
    static let root = URL.applicationSupportDirectory.appending(path: "Cat", directoryHint: .isDirectory)
    static let database = root.appending(path: "CatDatabase.sqlite")
    static let templates = root.appending(path: "Templates", directoryHint: .isDirectory)
    static let keyring = root.appending(path: "OpenPGP", directoryHint: .isDirectory)
}
