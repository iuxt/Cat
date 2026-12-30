import SwiftUI
import Foundation
import Kit
import SwiftData
import Testing
@testable import Cat

@MainActor
struct UnifiedStoreMigrationTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var destination: URL { root.appending(path: "Cat/CatDatabase.sqlite") }

    @Test func sceneWriteBackSkipsUnchangedValuesAndEnumsPersistAsRawValues() throws {
        let container = try SharedDataManager.makeInMemoryContainer()
        let preferences = try AppPreferences(container: container)
        let visible = CatStorage(wrappedValue: true, PreferenceKeys.showMenuBarExtra, store: preferences)
        visible.projectedValue.wrappedValue = true
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<PreferenceEntity>()) == 0)
        visible.projectedValue.wrappedValue = false
        let format = CatStorage(wrappedValue: PGPOutputFormat.pgp, PGPOutputFormat.preferenceKey, store: preferences)
        format.wrappedValue = .asc
        let level = CatStorage(wrappedValue: ArchiveCompressionLevel.normal, PreferenceKeys.archiveCompressionLevel,
                               store: preferences)
        level.wrappedValue = .fast
        let reloaded = try AppPreferences(container: container)
        #expect(reloaded.object(forKey: PreferenceKeys.showMenuBarExtra) as? Bool == false)
        #expect(reloaded.string(forKey: PGPOutputFormat.preferenceKey) == "asc")
        #expect(reloaded.integer(forKey: PreferenceKeys.archiveCompressionLevel) == ArchiveCompressionLevel.fast.rawValue)
    }

    @Test func buildModeChoosesTheMatchingLegacyStoreAndFallsBackWhenAbsent() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appending(path: "local.sqlite")
        let group = root.appending(path: "group.sqlite")
        func select(_ preferGroup: Bool) throws -> UnifiedStoreMigration.Legacy {
            try UnifiedStoreMigration.select(local: local, group: group, preferGroup: preferGroup,
                                             standard: ["showMenuBarExtra": false], monitor: [:]) {
                ["showMenuBarExtra": true]
            }
        }
        #expect(try select(false).database == nil)
        try Data().write(to: group)
        #expect(try select(false).database == group)
        #expect(try select(false).app["showMenuBarExtra"] as? Bool == true)
        try Data().write(to: local)
        #expect(try select(false).database == local)
        #expect(try select(false).app["showMenuBarExtra"] as? Bool == false)
        #expect(try select(true).database == group)
        try FileManager.default.removeItem(at: group)
        #expect(try select(true).database == local)
        #expect(try select(true).app["showMenuBarExtra"] as? Bool == false)
    }

    @Test func realLegacySchemaAndLiveWALMoveTogether() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "legacy.sqlite")
        let old = try ModelContainer(
            for: AppEntity.self, ActionEntity.self, NewFileTypeEntity.self, CommonDirEntity.self,
                 BookmarkEntity.self, DataVersion.self,
            configurations: ModelConfiguration(url: url, cloudKitDatabase: .none)
        )
        defer { try? old.erase() }
        let context = ModelContext(old)
        context.insert(AppEntity(id: "custom", url: URL(fileURLWithPath: "/Applications/test.app"),
                                 arguments: ["--custom"], environment: ["test": "value"]))
        context.insert(CommonDirEntity(id: "dir", name: "My folder", path: root))
        try context.save()
        #expect(FileManager.default.fileExists(atPath: url.path + "-wal"))
        let key = PreferenceKeys.showMenuBarExtra
        let input = InputMethodConfiguration(enabled: true, remember: true,
                                             rules: [InputMethodRule(bundleID: "editor", name: "Edit", sourceID: "ABC")],
                                             rememberedSources: ["editor": "Pinyin"])
        let rules = try JSONEncoder().encode(input)
        let store = try UnifiedStoreMigration.open(at: destination) {
            .init(database: url, app: [key: false, PreferenceKeys.archiveCompressionThreads: 0,
                                        InputMethodService.storageKey: rules, "unrelated": "ignore"],
                  monitor: [key: true, "sampleArray": [10, 20], "Network_usageTotals": Data([123])])
        }
        let config = try ConfigService(modelContext: ModelContext(store)).load()
        #expect(config.apps.map(\.id) == ["custom"])
        #expect(config.apps.first?.arguments == ["--custom"])
        #expect(config.apps.first?.environment == ["test": "value"])
        #expect(config.commonDirs.map(\.id) == ["dir"])
        #expect(config.newFiles.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<AppEntity>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<DataVersion>()) == 0)
        let preferences = try AppPreferences(container: store)
        #expect(preferences.object(forKey: key) as? Bool == false)
        #expect(preferences.object(forKey: PreferenceKeys.archiveCompressionThreads) as? Int == 0)
        #expect(preferences.inputMethod == input)
        #expect(try ModelContext(store).fetchCount(FetchDescriptor<InputMethodRuleEntity>()) == 2)
        #expect(preferences.object(forKey: "unrelated") == nil)
        let monitor = Kit.Store()
        try SharedDataManager.attachMonitorStore(monitor, to: store)
        #expect(monitor.bool(key: key, defaultValue: false))
        #expect(try PreferenceScope.monitor.values(in: ModelContext(store))["sampleArray"] as? [Int] == [10, 20])
        monitor.set(key: "limit", value: 7)
        preferences.set(true, forKey: key)

        let reopened = try UnifiedStoreMigration.open(at: destination) {
            Issue.record("Legacy settings were read twice")
            throw CocoaError(.fileReadUnknown)
        }
        let second = Kit.Store()
        try SharedDataManager.attachMonitorStore(second, to: reopened)
        #expect(second.int(key: "limit", defaultValue: 0) == 7)
        second.resetPreferences()
        let remaining = try PreferenceScope.monitor.values(in: ModelContext(reopened))
        #expect(remaining.count == 1)
        #expect(remaining["Network_usageTotals"] as? Data == Data([123]))
        #expect(try AppPreferences(container: reopened).bool(forKey: key))
    }

    @Test func failedMigrationIsRetryableAndFreshInstallSeedsDefaults() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appending(path: "bad.sqlite")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("invalid".utf8).write(to: broken)
        #expect(throws: CocoaError.self) {
            try UnifiedStoreMigration.open(at: destination) {
                .init(database: broken, app: [:], monitor: [:])
            }
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(try Data(contentsOf: broken) == Data("invalid".utf8))
        let container = try UnifiedStoreMigration.open(at: destination) {
            .init(database: nil, app: [:], monitor: [:])
        }
        let context = ModelContext(container)
        #expect(try context.fetchCount(FetchDescriptor<ActionEntity>()) == RCAction.all.count)
        let versions = try context.fetch(FetchDescriptor<DataVersion>())
        #expect(versions.contains { $0.key == UnifiedStoreMigration.marker && $0.version == 2 })
    }

    @Test func restoreAndResetPersistInTheSameStore() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try UnifiedStoreMigration.open(at: destination) {
            .init(database: nil, app: [PreferenceKeys.foldAppsMenu: true], monitor: [:])
        }
        let preferences = try AppPreferences(container: container)
        let state = AppState(configService: ConfigService(modelContext: ModelContext(container)), menuDefaults: preferences)
        let backup = root.appending(path: "backup.plist")
        state.addApp(item: OpenWithApp(id: "extra", appURL: URL(fileURLWithPath: "/test.app")))
        try await state.exportSettings(to: backup)
        try state.resetSettings()
        #expect(try AppPreferences(container: container).object(forKey: PreferenceKeys.foldAppsMenu) == nil)
        try await state.restoreSettings(from: backup)
        #expect(try AppPreferences(container: container).bool(forKey: PreferenceKeys.foldAppsMenu))
        let snapshot = try ConfigService(modelContext: ModelContext(container)).load()
        #expect(snapshot.apps.contains { $0.id == "extra" })
    }
}
