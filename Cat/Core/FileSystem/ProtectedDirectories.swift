import Foundation

nonisolated enum ProtectedDirectories {
    private static let home = SharedAppGroup.realHomeDirectory.path
    private static let directories = [
        home + "/Desktop/",
        home + "/Desktop/danger/",
        home + "/Applications/",
        "/Applications/",
        "/System/",
        "/Library/",
        "/Users/",
        "/usr/",
        "/bin/",
        "/sbin/",
        "/var/"
    ]

    static func isProtectedFolder(_ path: String) -> Bool {
        protectedPaths().contains(URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().pathComponents)
    }

    /// Resolve once per batch, never indefinitely cache paths whose symlinks can change.
    static func protectedPaths() -> Set<[String]> {
        Set([["/"]] + directories.map {
            URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().pathComponents
        })
    }
}
