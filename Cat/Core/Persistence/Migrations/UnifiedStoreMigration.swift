import CoreData
import Darwin
import Foundation
import SQLite3
import SwiftData

/// Only the host owns the database. Finder continues to receive menu snapshots over IPC.
@MainActor
enum UnifiedStoreMigration {
    static let filename = CatPaths.database.lastPathComponent
    static let marker = "unified-settings"
    static let version = 2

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
        // Serialize first launch across signing modes. A second app must inspect
        // the published schema before deciding whether to migrate again.
        let lock = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_EXLOCK | O_CLOEXEC)
        guard lock >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { Darwin.close(lock) }
        let existing = try exists(url)
        if existing {
            // Inspect the model before opening it with SwiftData. A v1 store must
            // stay untouched until its schema and all of its values have upgraded.
            let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
                ofType: NSSQLiteStoreType, at: url, options: [NSReadOnlyPersistentStoreOption: true])
            guard let hashes = metadata[NSStoreModelVersionHashesKey] as? [String: Data] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if hashes["RuntimeState"] != nil { return try container(at: url) }
        }

        let legacy = existing ? Legacy(database: url, app: [:], monitor: [:]) : try source()
        let staging = directory.appending(path: ".migration-\(UUID())", directoryHint: .isDirectory)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        do {
            defer { try? manager.removeItem(at: staging) }
            try autoreleasepool {
                try prepare(legacy, in: staging, destination: url, existing: existing)
            }
        }
        // The staging hard link must be gone before SQLite opens the published file.
        return try container(at: url)
    }

    private static func prepare(_ legacy: Legacy, in staging: URL, destination url: URL, existing: Bool) throws {
        let manager = FileManager.default
        let directory = url.deletingLastPathComponent()
        let working = staging.appending(path: "working.sqlite")
        if let old = legacy.database { try snapshot(old, to: working) }
        if existing {
            let backup = directory.appending(path: "CatDatabase-v1.backup")
            if try !exists(backup) {
                let copy = staging.appending(path: "original.backup")
                try manager.copyItem(at: working, to: copy)
                try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
                try manager.linkItem(at: copy, to: backup)
            }
        }
        let prepared = try container(at: working)
        let context = ModelContext(prepared)
        // Only explicit saves may commit staged data. A failed import can leave
        // pending edits that SwiftData would otherwise autosave after erase().
        context.autosaveEnabled = false
        defer {
            if context.hasChanges { context.rollback() }
            try? prepared.erase()
        }
        try SharedDataManager.initializeDefaultData(context: context, isExistingStore: legacy.database != nil)
        let templates = directory.appending(path: "Templates", directoryHint: .isDirectory)
        for file in try context.fetch(FetchDescriptor<NewFileTypeEntity>()) {
            guard let path = file.templatePath, path.hasPrefix("/") else { continue }
            let relocated = LegacySandboxMigration.relocatedTemplate(path, templates: templates)
            let stored = TemplatePath.stored(URL(fileURLWithPath: relocated), under: templates)
            if stored != path { file.templatePath = stored }
        }
        if existing {
            try migratePreferences(in: context)
        } else {
            let keys = Set(SettingsManagementService.preferenceKeys + ["launchAtLogin"])
            var app = legacy.app.filter { keys.contains($0.key) }
            if let input = app.removeValue(forKey: InputMethodService.storageKey) {
                try importInputMethod(input, in: context)
            }
            try PreferenceScope.app.replace(app, in: context)
            try PreferenceScope.monitor.replace(legacy.monitor, in: context)
        }
        let key = marker
        if let record = try context.fetch(FetchDescriptor<DataVersion>(predicate: #Predicate { $0.key == key })).first {
            record.version = version
            record.updatedAt = Date()
        } else {
            context.insert(DataVersion(key: key, version: version))
        }
        try context.save()

        // The backup API commits to an existing destination in a single SQLite
        // transaction, including when the original has outstanding WAL pages.
        if existing {
            try snapshot(working, to: url)
        } else {
            let ready = staging.appending(path: filename)
            try snapshot(working, to: ready)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ready.path)
            do { try manager.linkItem(at: ready, to: url) }
            catch CocoaError.fileWriteFileExists { /* Another host finished first. */ }
        }
    }

    private static func importInputMethod(_ value: Any, in context: ModelContext) throws {
        guard let data = value as? Data else { throw CocoaError(.fileReadCorruptFile) }
        let input = try JSONDecoder().decode(InputMethodConfiguration.self, from: data)
        try InputMethodStore.replace(input, in: context)
    }

    private static func migratePreferences(in context: ModelContext) throws {
        for row in try context.fetch(FetchDescriptor<PreferenceEntity>()) where row.type == "legacy" {
            let object = try row.stored.decoded()
            if row.scope == "app", row.key == InputMethodService.storageKey {
                try importInputMethod(object, in: context)
                context.delete(row)
            } else if row.scope == "monitor", RuntimeState.contains(row.key) {
                try RuntimeState.set(object, key: row.key, in: context)
                context.delete(row)
            } else {
                let path = row.scope == "app" ? PreferencePath.app(row.key) : .monitor(row.key)
                row.scope = path.scope
                row.key = path.key
                row.stored = try StoredValue(object)
            }
        }
    }

    private static func container(at url: URL) throws -> ModelContainer {
        try SharedDataManager.makeContainer(configuration: ModelConfiguration(url: url, cloudKitDatabase: .none))
    }

    /// Copy a consistent SQLite snapshot, including committed pages in -wal.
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
