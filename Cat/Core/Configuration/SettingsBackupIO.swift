import Darwin
import Foundation

nonisolated struct SettingsBackup: Codable, Sendable {
    var version = 1
    let configuration: Data
    var booleans: [String: Bool] = [:]
    var integers: [String: Int] = [:]
    var strings: [String: String] = [:]
    var data: [String: Data] = [:]
    var templates: [String: Template] = [:]

    struct Template: Codable, Sendable {
        let isDirectory: Bool
        let directories: [String]
        let files: [String: Data]
        // Older version 1 backups contain only the file contents.
        var permissions: [String: Int]?
        var resourceForks: [String: Data]?
    }
}

nonisolated enum SettingsBackupError: LocalizedError {
    case invalidBackup, tooLarge
    var errorDescription: String? {
        switch self {
        case .invalidBackup: AppLocalization.localized("This is not a supported Cat settings backup.")
        case .tooLarge: AppLocalization.localized("Settings backups are limited to 64 MiB of template data and 10,000 files and folders.")
        }
    }
}

nonisolated enum SettingsBackupIO {
    static let dataLimit = 64 * 1_024 * 1_024
    private static let entryLimit = 10_000

    private struct TemplateUsage {
        private(set) var bytes = 0
        private var entries = 0

        mutating func add(bytes: Int = 0, entries: Int = 1) throws {
            guard bytes <= dataLimit - self.bytes, entries <= entryLimit - self.entries else {
                throw SettingsBackupError.tooLarge
            }
            self.bytes += bytes
            self.entries += entries
        }
    }

    @concurrent
    static func write(_ snapshot: SettingsBackup, templates: [(String, URL)], to url: URL) async throws {
        let data = try await encode(snapshot, templates: templates)
        try data.write(to: url, options: .atomic)
    }

    @concurrent
    static func encode(_ snapshot: SettingsBackup, templates: [(String, URL)]) async throws -> Data {
        var backup = snapshot
        var usage = TemplateUsage()
        for (id, source) in templates {
            let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw SettingsBackupError.invalidBackup }
            var files: [String: Data] = [:]
            var permissions: [String: Int] = [:]
            var resourceForks: [String: Data] = [:]
            var directories: [String] = []
            func readFile(_ file: URL, path: String) throws {
                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      let mode = attributes[.posixPermissions] as? Int else { throw SettingsBackupError.invalidBackup }
                guard (attributes[.size] as? Int ?? 0) <= dataLimit - usage.bytes else { throw SettingsBackupError.tooLarge }
                let data = try Data(contentsOf: file)
                try usage.add(bytes: data.count)
                files[path] = data
                permissions[path] = mode & 0o777
                let length = getxattr(file.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW)
                if length == 0 || (length < 0 && (errno == ENOATTR || errno == ENOTSUP)) { return }
                guard length > 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                try usage.add(bytes: length, entries: 0)
                var fork = Data(count: length)
                let count = fork.withUnsafeMutableBytes {
                    getxattr(file.path, "com.apple.ResourceFork", $0.baseAddress, length, 0, XATTR_NOFOLLOW)
                }
                guard count == length else { throw CocoaError(.fileReadUnknown) }
                resourceForks[path] = fork
            }
            if values.isDirectory == true {
                let canonicalSource = source.resolvingSymlinksInPath()
                var enumerationError: Error?
                guard let enumerator = FileManager.default.enumerator(
                    at: canonicalSource, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    errorHandler: { _, error in enumerationError = error; return false }
                ) else {
                    throw SettingsBackupError.invalidBackup
                }
                while let child = enumerator.nextObject() as? URL {
                    let info = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard info.isSymbolicLink != true else { throw SettingsBackupError.invalidBackup }
                    let childPath = child.resolvingSymlinksInPath().path
                    let prefix = canonicalSource.path + "/"
                    guard childPath.hasPrefix(prefix) else { throw SettingsBackupError.invalidBackup }
                    let path = String(childPath.dropFirst(prefix.count))
                    guard safePath(path) else { throw SettingsBackupError.invalidBackup }
                    if info.isDirectory == true {
                        try usage.add()
                        directories.append(path)
                    } else { try readFile(child, path: path) }
                }
                if let enumerationError { throw enumerationError }
            } else { try readFile(source, path: "") }
            backup.templates[id] = SettingsBackup.Template(isDirectory: values.isDirectory == true, directories: directories,
                                                          files: files, permissions: permissions,
                                                          resourceForks: resourceForks.isEmpty ? nil : resourceForks)
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(backup)
        guard data.count <= dataLimit * 2 else { throw SettingsBackupError.tooLarge }
        return data
    }

    @concurrent
    static func read(_ url: URL) async throws -> SettingsBackup {
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= dataLimit * 2 else { throw SettingsBackupError.tooLarge }
        let data = try Data(contentsOf: url)
        guard data.count <= dataLimit * 2 else { throw SettingsBackupError.tooLarge }
        let backup = try PropertyListDecoder().decode(SettingsBackup.self, from: data)
        guard backup.version == 1 else { throw SettingsBackupError.invalidBackup }
        var usage = TemplateUsage()
        for template in backup.templates.values {
            try usage.add(bytes: template.files.values.reduce(0) { $0 + $1.count },
                          entries: template.files.count + template.directories.count)
            if let forks = template.resourceForks {
                for (path, fork) in forks {
                    guard template.files[path] != nil, !fork.isEmpty else { throw SettingsBackupError.invalidBackup }
                    try usage.add(bytes: fork.count, entries: 0)
                }
            }
            if let permissions = template.permissions {
                guard permissions.allSatisfy({ template.files[$0.key] != nil && (0...0o777).contains($0.value) }) else {
                    throw SettingsBackupError.invalidBackup
                }
            }
            if template.isDirectory {
                guard (Array(template.files.keys) + template.directories).allSatisfy(safePath) else { throw SettingsBackupError.invalidBackup }
            } else {
                guard template.directories.isEmpty, Set(template.files.keys) == [""] else { throw SettingsBackupError.invalidBackup }
            }
        }
        return backup
    }

    private static func safePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.contains("\\") && !path.contains("\0")
            && path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    @concurrent
    static func restoreTemplates(_ templates: [String: SettingsBackup.Template], in root: URL) async throws -> [String: URL] {
        guard !templates.isEmpty else { return [:] }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var restored: [String: URL] = [:]
        for (id, template) in templates {
            let destination = root.appendingPathComponent(UUID().uuidString)
            func write(_ data: Data, path: String, to file: URL) throws {
                try data.write(to: file, options: .withoutOverwriting)
                if let fork = template.resourceForks?[path] {
                    let result = fork.withUnsafeBytes {
                        setxattr(file.path, "com.apple.ResourceFork", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
                    }
                    guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                }
                if let mode = template.permissions?[path] {
                    try FileManager.default.setAttributes([.posixPermissions: mode & 0o777], ofItemAtPath: file.path)
                }
            }
            if template.isDirectory {
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                for path in template.directories {
                    try FileManager.default.createDirectory(at: destination.appendingPathComponent(path), withIntermediateDirectories: true)
                }
                for (path, data) in template.files {
                    let file = destination.appendingPathComponent(path)
                    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try write(data, path: path, to: file)
                }
            } else {
                guard let data = template.files[""] else { throw SettingsBackupError.invalidBackup }
                try write(data, path: "", to: destination)
            }
            restored[id] = destination
        }
        return restored
    }

    @concurrent
    static func remove(_ url: URL) async { try? FileManager.default.removeItem(at: url) }
}
