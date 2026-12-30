import Foundation
import SQLite3
import SwiftData

/// Only the host owns the database. Finder continues to receive menu snapshots over IPC.
@MainActor
enum UnifiedStoreMigration {
    static let filename = CatPaths.database.lastPathComponent
    static let marker = "unified-settings"

    struct Legacy {
        var database: URL?
        var app: [String: Any]
        var monitor: [String: Any]
    }

    static func legacy() throws -> Legacy {
        let local = URL.applicationSupportDirectory.appending(path: "CatLocal/\(filename)")
        let groupID = SharedAppGroup.identifier
#if RC_LOCAL_BUILD
        let groupDirectory: URL? = SharedAppGroup.realHomeDirectory.appending(path: "Library/Group Containers/\(groupID)")
        let preferGroup = false
#else
        let groupDirectory = SharedAppGroup.containerURL
        let preferGroup = true
#endif
        let bundle = Bundle.main.bundleIdentifier ?? SharedAppGroup.hostBundleIdentifier
        let defaults = UserDefaults.standard
        let standard = try LegacySandboxMigration.load(
            standard: defaults.persistentDomain(forName: bundle) ?? [:], identifier: bundle,
            legacyData: LegacySandboxMigration.legacyDataDirectory, support: .applicationSupportDirectory
        )
        return try select(local: local, group: groupDirectory?.appending(path: filename), preferGroup: preferGroup,
                          standard: standard, monitor: defaults.persistentDomain(forName: bundle + ".resource-monitor") ?? [:]) {
            if let shared = UserDefaults(suiteName: groupID)?.persistentDomain(forName: groupID) { return shared }
            guard let plist = groupDirectory?.appending(path: "Library/Preferences/\(groupID).plist"),
                  try exists(plist) else { return nil }
            guard let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
                    as? [String: Any] else { throw CocoaError(.propertyListReadCorrupt) }
            return values
        }
    }

    static func select(local: URL, group: URL?, preferGroup: Bool, standard: [String: Any],
                       monitor: [String: Any], groupValues: () throws -> [String: Any]?) throws -> Legacy {
        let candidates = preferGroup ? [group, local] : [local, group]
        let database = try candidates.compactMap { $0 }.first { try exists($0) }
        let useGroup = database.map { $0 == group } ?? preferGroup
        var app = standard
        if useGroup, let shared = try groupValues() {
            app = MenuLayoutMigration.merged(standard: standard, group: shared)
        }
        // The legacy login request is consumed once by AppDelegate.
        app["launchAtLogin"] = standard["launchAtLogin"]
        return Legacy(database: database, app: app, monitor: monitor)
    }

    private static func exists(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch CocoaError.fileReadNoSuchFile {
            return false
        }
    }

    static func open(at url: URL, legacy source: () throws -> Legacy) throws -> ModelContainer {
        let directory = url.deletingLastPathComponent()
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        if try !exists(url) {
            let legacy = try source()
            let staging = directory.appending(path: ".migration-\(UUID())", directoryHint: .isDirectory)
            try manager.createDirectory(at: staging, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            defer { try? manager.removeItem(at: staging) }
            let working = staging.appending(path: "working.sqlite")
            if let old = legacy.database { try snapshot(old, to: working) }
            let prepared = try container(at: working)
            let context = ModelContext(prepared)
            try SharedDataManager.initializeDefaultData(context: context, isExistingStore: legacy.database != nil)
            if legacy.database != nil {
                for file in try context.fetch(FetchDescriptor<NewFileTypeEntity>()) {
                    guard let path = file.templatePath else { continue }
                    let relocated = LegacySandboxMigration.relocatedTemplate(path)
                    if relocated != path { file.templatePath = relocated }
                }
            }
            let keys = Set(SettingsManagementService.preferenceKeys + ["launchAtLogin"])
            try PreferenceScope.app.replace(legacy.app.filter { keys.contains($0.key) }, in: context)
            try PreferenceScope.monitor.replace(legacy.monitor, in: context)
            context.insert(DataVersion(key: marker, version: 1))
            try context.save()

            // Consolidate WAL while the staging container is still open. Publish
            // atomically, without replacing a concurrent launch's completed file.
            let ready = staging.appending(path: filename)
            try snapshot(working, to: ready)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ready.path)
            do { try manager.linkItem(at: ready, to: url) }
            catch CocoaError.fileWriteFileExists { /* Another host finished first. */ }
        }
        return try container(at: url)
    }

    private static func container(at url: URL) throws -> ModelContainer {
        try SharedDataManager.makeContainer(configuration: ModelConfiguration(url: url, cloudKitDatabase: .none))
    }

    /// Copy a consistent SQLite snapshot, including committed pages in -wal.
    /// Never upgrade the original database in place.
    private static func snapshot(_ source: URL, to destination: URL) throws {
        var input: OpaquePointer?
        var output: OpaquePointer?
        defer {
            sqlite3_close(output)
            sqlite3_close(input)
        }
        guard sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_exec(input, "SELECT 1 FROM Z_METADATA LIMIT 1", nil, nil, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: source.path])
        }
        guard sqlite3_open_v2(destination.path, &output, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let backup = sqlite3_backup_init(output, "main", input, "main") else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        let result = sqlite3_backup_step(backup, -1)
        let finished = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, finished == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
    }
}
