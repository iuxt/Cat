import Foundation

/// Import preferences and templates from the sandbox for the current bundle ID.
nonisolated enum LegacySandboxMigration {
    static let templatesPath = "Cat/Templates"
    static let marker = "Cat.didLeaveAppSandbox.v1"
    static var legacyDataDirectory: URL {
        guard let identifier = Bundle.main.bundleIdentifier else { return SharedAppGroup.realHomeDirectory }
        return SharedAppGroup.realHomeDirectory
            .appendingPathComponent("Library/Containers/\(identifier)/Data", isDirectory: true)
    }

    /// Only redirect a sandbox template after its copy is present. User paths
    /// outside the old template root must keep their original meaning.
    static func relocatedTemplate(_ path: String, legacyData: URL = legacyDataDirectory,
                                  templates: URL = CatPaths.templates) -> String {
        let root = legacyData.appending(path: "Library/Application Support/\(templatesPath)").standardizedFileURL
        let file = URL(fileURLWithPath: path).standardizedFileURL
        guard file.pathComponents.starts(with: root.pathComponents),
              file.pathComponents.count > root.pathComponents.count else { return path }
        let target = file.pathComponents.dropFirst(root.pathComponents.count)
            .reduce(templates) { $0.appending(component: $1) }
        return FileManager.default.fileExists(atPath: target.path) ? target.path : path
    }

    /// Collect the active sandbox preferences without changing either legacy domain.
    static func load(standard: [String: Any], identifier: String, legacyData: URL, support: URL) throws -> [String: Any] {
        guard standard[marker] as? Bool != true else { return standard }
        let manager = FileManager.default
        let source = legacyData.appendingPathComponent("Library/Preferences/\(identifier).plist")
        var values: [String: Any] = [:]
        if manager.fileExists(atPath: source.path) {
            let data = try Data(contentsOf: source)
            guard let dictionary = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            values = dictionary
        }

        let old = legacyData.appendingPathComponent("Library/Application Support/\(templatesPath)", isDirectory: true)
        let new = support.appendingPathComponent(templatesPath, isDirectory: true)
        if manager.fileExists(atPath: old.path), !manager.fileExists(atPath: new.path) {
            try manager.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            do { try manager.copyItem(at: old, to: new) }
            catch {
                // copyItem can leave a partial destination on failure.
                try? manager.removeItem(at: new)
                throw error
            }
        }

        return standard.merging(values) { _, sandbox in sandbox }
    }
}
