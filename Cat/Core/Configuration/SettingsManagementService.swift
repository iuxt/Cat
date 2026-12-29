import Foundation

/// An explicit preference list avoids exporting caches, migration markers or IPC state.
@MainActor
final class SettingsManagementService {
    static let booleanKeys = [
        PreferenceKeys.foldAppsMenu, PreferenceKeys.foldActionsMenu, PreferenceKeys.foldArchivesMenu,
        PreferenceKeys.foldNewFileMenu, PreferenceKeys.foldCommonDirMenu, PreferenceKeys.showCommonDirs,
        PreferenceKeys.showMenuBarExtra, PreferenceKeys.archiveExcludeFiles, PGPOutputFormat.separateFilesKey,
    ] + ResourceMonitorService.backupKeys
    static let integerKeys = [
        PreferenceKeys.appIconStyle, PreferenceKeys.archiveCompressionLevel, PreferenceKeys.archiveCompressionThreads,
    ]
    static let stringKeys = [
        PreferenceKeys.archiveCompressionFormat, PreferenceKeys.archiveExclusionList,
        PreferenceKeys.globalApplicationArgumentsString, PreferenceKeys.globalApplicationEnvironmentString,
        PGPOutputFormat.preferenceKey,
    ]
    static let dataKeys = [InputMethodService.storageKey]

    private let config: ConfigService
    private let defaults: UserDefaults

    init(config: ConfigService, defaults: UserDefaults = .group) {
        self.config = config
        self.defaults = defaults
    }

    func export(_ snapshot: AppConfigData, to url: URL) async throws {
        let (backup, templates) = try makeBackup(snapshot)
        try await SettingsBackupIO.write(backup, templates: templates, to: url)
    }

    func backupData(_ snapshot: AppConfigData) async throws -> Data {
        let (backup, templates) = try makeBackup(snapshot)
        return try await SettingsBackupIO.encode(backup, templates: templates)
    }

    private func makeBackup(_ snapshot: AppConfigData) throws -> (SettingsBackup, [(String, URL)]) {
        var backup = SettingsBackup(configuration: try JSONEncoder().encode(snapshot))
        for key in Self.booleanKeys where defaults.object(forKey: key) != nil { backup.booleans[key] = defaults.bool(forKey: key) }
        for key in Self.integerKeys where defaults.object(forKey: key) != nil { backup.integers[key] = defaults.integer(forKey: key) }
        for key in Self.stringKeys { backup.strings[key] = defaults.string(forKey: key) }
        for key in Self.dataKeys { backup.data[key] = defaults.data(forKey: key) }
        let templates = snapshot.newFiles.compactMap { file in file.template.map { (file.id, $0) } }
        return (backup, templates)
    }

    func restore(from url: URL) async throws -> AppConfigData {
        let backup = try await SettingsBackupIO.read(url)
        var snapshot = try JSONDecoder().decode(AppConfigData.self, from: backup.configuration)
        try validate(snapshot, backup: backup)
        snapshot.actions = RCAction.migrated(snapshot.actions)
        let staging = config.templateDirectory.appendingPathComponent("import-\(UUID())", isDirectory: true)
        do {
            let restored = try await SettingsBackupIO.restoreTemplates(backup.templates, in: staging)
            for index in snapshot.newFiles.indices { snapshot.newFiles[index].template = restored[snapshot.newFiles[index].id] }
            try config.save(snapshot)
        } catch {
            await SettingsBackupIO.remove(staging)
            throw error
        }
        // Publish preferences only after the database write has succeeded.
        clearPreferences()
        for (key, value) in backup.booleans { defaults.set(value, forKey: key) }
        for (key, value) in backup.integers { defaults.set(value, forKey: key) }
        for (key, value) in backup.strings { defaults.set(value, forKey: key) }
        for (key, value) in backup.data { defaults.set(value, forKey: key) }
        return snapshot
    }

    func reset() throws -> AppConfigData {
        let snapshot = AppConfigData.defaults
        try config.save(snapshot)
        clearPreferences()
        return snapshot
    }

    private func clearPreferences() {
        for key in Self.booleanKeys + Self.integerKeys + Self.stringKeys + Self.dataKeys { defaults.removeObject(forKey: key) }
    }

    private func validate(_ snapshot: AppConfigData, backup: SettingsBackup) throws {
        let groups = [snapshot.apps.map(\.id), snapshot.actions.map(\.id), snapshot.newFiles.map(\.id), snapshot.commonDirs.map(\.id)]
        guard groups.allSatisfy({ $0.count <= 10_000 && Set($0).count == $0.count && !$0.contains("") }),
              snapshot.apps.allSatisfy({ $0.url.isFileURL }), snapshot.commonDirs.allSatisfy({ $0.url.isFileURL }),
              snapshot.newFiles.allSatisfy({ !$0.ext.contains("/") && !$0.ext.contains("\\") && !$0.ext.contains("\0") }),
              Set(backup.templates.keys) == Set(snapshot.newFiles.filter { $0.template != nil }.map(\.id)),
              Set(backup.booleans.keys).isSubset(of: Set(Self.booleanKeys)),
              Set(backup.integers.keys).isSubset(of: Set(Self.integerKeys)),
              Set(backup.strings.keys).isSubset(of: Set(Self.stringKeys)),
              Set(backup.data.keys).isSubset(of: Set(Self.dataKeys)) else { throw SettingsBackupError.invalidBackup }
        if let data = backup.data[InputMethodService.storageKey] {
            _ = try JSONDecoder().decode(InputMethodConfiguration.self, from: data)
        }
        if let value = backup.integers[PreferenceKeys.appIconStyle], RCAppIconStyle(rawValue: value) == nil { throw SettingsBackupError.invalidBackup }
        if let value = backup.integers[PreferenceKeys.archiveCompressionLevel],
           !ArchiveCompressionLevel.defaultCases.contains(where: { $0.rawValue == value }) {
            throw SettingsBackupError.invalidBackup
        }
        if let value = backup.integers[PreferenceKeys.archiveCompressionThreads], value < 0 { throw SettingsBackupError.invalidBackup }
        if let value = backup.strings[PreferenceKeys.archiveCompressionFormat], ArchiveCompressionFormat(rawValue: value) == nil { throw SettingsBackupError.invalidBackup }
        if let value = backup.strings[PGPOutputFormat.preferenceKey], PGPOutputFormat(rawValue: value) == nil {
            throw SettingsBackupError.invalidBackup
        }
    }
}
