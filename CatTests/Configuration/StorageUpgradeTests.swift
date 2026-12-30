import AppKit
import SwiftData
import Testing
import Kit
@testable import Cat

/// Freeze the original on-disk preference schema so these tests exercise a real
/// lightweight migration, including the old nonoptional binary payload column.
private enum V1 {
    // Include both removed isEnabled columns in the source schema.
    @Model final class AppEntity {
        @Attribute(.unique) var id: String
        var urlString = "/Applications/Custom.app"
        var itemName = "My editor"
        var inheritFromGlobalArguments = true
        var inheritFromGlobalEnvironment = true
        var argumentsData: Data?
        var environmentData: Data?
        var sortOrder = 0
        var isEnabled = true
        var opensNewInstance = true
        var showInToolbar = false
        var showInContextMenu = true
        var opensContainingDir: Bool?
        var createdAt = Date()
        var updatedAt = Date()

        init(id: String) { self.id = id }
    }

    @Model final class CommonDirEntity {
        @Attribute(.unique) var id: String
        var name = "Projects"
        var pathString = "/Users/Shared/Projects"
        var pathEncodingVersion = 1
        var icon = "folder"
        var sortOrder = 0
        var isEnabled = true
        var createdAt = Date()
        var updatedAt = Date()

        init(id: String) { self.id = id }
    }

    @Model nonisolated final class PreferenceEntity {
        #Unique<PreferenceEntity>([\.scope, \.key])
        var scope: String
        var key: String
        var payload: Data

        init(_ scope: String, _ key: String, _ value: Any) throws {
            self.scope = scope
            self.key = key
            payload = try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
    }

    @MainActor static func open(_ url: URL) throws -> ModelContainer {
        try ModelContainer(for: AppEntity.self, ActionEntity.self, NewFileTypeEntity.self, CommonDirEntity.self,
                           BookmarkEntity.self, DataVersion.self, PreferenceEntity.self,
                           configurations: ModelConfiguration(url: url, cloudKitDatabase: .none))
    }
}

@MainActor
struct StorageUpgradeTests {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var url: URL { root.appending(path: "CatDatabase.sqlite") }
    var backup: URL { root.appending(path: "CatDatabase-v1.backup") }
    var templates: URL { root.appending(path: "Templates", directoryHint: .isDirectory) }
    var template: URL { templates.appending(path: "example/文档 %20.txt") }
    let input = InputMethodConfiguration(
        enabled: true, defaultSourceID: "english", remember: true,
        rules: [InputMethodRule(bundleID: "chat", name: "Chat", sourceID: "chinese"),
                InputMethodRule(bundleID: "edit", name: "Editor", sourceID: "japanese")],
        rememberedSources: ["chat": "french", "browser": "english"]
    )

    private func seed(invalid: Bool = false) throws {
        try FileManager.default.createDirectory(at: template.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("template".utf8).write(to: template)
        let old = try V1.open(url)
        let context = ModelContext(old)
        context.insert(DataVersion(key: UnifiedStoreMigration.marker, version: 1))
        context.insert(V1.AppEntity(id: "custom"))
        context.insert(V1.CommonDirEntity(id: "projects"))
        context.insert(NewFileTypeEntity(id: "text", fileExtension: ".txt", name: "Text", templatePath: template.path))
        context.insert(BookmarkEntity(id: "grant", bookmarkData: Data([1, 2]), pathString: "/Users/Shared"))
        let payload = invalid ? Data("broken".utf8) : try JSONEncoder().encode(input)
        for (key, value) in [
            PreferenceKeys.showMenuBarExtra: false, PreferenceKeys.archiveCompressionThreads: 1,
            PreferenceKeys.foldAppsMenu: true, PGPOutputFormat.preferenceKey: "asc",
            InputMethodService.storageKey: payload, "resourceMonitor.CPU.enabled": false,
        ] as [String: Any] {
            context.insert(try V1.PreferenceEntity("app", key, value))
        }
        for (key, value) in [
            "Network_usageTotals": Data([3, 4]), "Network_usageReset_next": 12345,
            "CPU_widget": "bar", "CPU_sampleArray": [10, 20], "Disk_diskUUID": "",
            "sampleData": Data([0, 1, 2]),
        ] as [String: Any] {
            context.insert(try V1.PreferenceEntity("monitor", key, value))
        }
        try context.save()
    }

    private func open() throws -> ModelContainer {
        try UnifiedStoreMigration.open(at: url) {
            Issue.record("An existing database must never reread obsolete defaults.")
            throw CocoaError(.fileReadUnknown)
        }
    }

    @Test func upgradesV1AndReopensWithoutReplayingIt() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try seed()
        let container = try open()
        let context = ModelContext(container)
        let preferences = try AppPreferences(container: container)
        let rows = try context.fetch(FetchDescriptor<PreferenceEntity>())
        #expect(!rows.contains { $0.type == "legacy" || $0.key == InputMethodService.storageKey })
        #expect(rows.contains { $0.scope == "archive" && $0.key == "compressionThreads" && $0.type == "int" && $0.value == "1" })
        #expect(rows.contains { $0.scope == "general" && $0.type == "bool" && $0.value == "false" && $0.data == nil })
        #expect(rows.contains { $0.scope == "monitor.cpu" && $0.key == "enabled" && $0.value == "false" })
        #expect(rows.contains { $0.scope == "monitor.cpu" && $0.type == "json" && $0.value == "[10,20]" })
        #expect(rows.contains { $0.scope == "pgp" && $0.key == "outputFormat" && $0.value == "asc" })
        #expect(rows.contains { $0.scope == "monitor.disk" && $0.value == "" })
        #expect(rows.contains { $0.key == "sampleData" && $0.type == "data" && $0.data == Data([0, 1, 2]) })
        #expect(try context.fetchCount(FetchDescriptor<InputMethodRuleEntity>()) == 4)
        #expect(try context.fetchCount(FetchDescriptor<RuntimeState>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<BookmarkEntity>()) == 1)
        #expect(try context.fetch(FetchDescriptor<NewFileTypeEntity>()).first?.templatePath == "example/文档 %20.txt")
        let config = ConfigService(modelContext: context, templateDirectory: templates)
        let snapshot = try config.load()
        #expect(snapshot.apps.map(\.id) == ["custom"])
        #expect(snapshot.apps.first?.showInToolbar == false)
        #expect(snapshot.apps.first?.opensNewInstance == true)
        #expect(snapshot.commonDirs.first?.url.path == "/Users/Shared/Projects")
        #expect(snapshot.newFiles.first?.template?.path == template.path)
        #expect(preferences.inputMethod == input)
        #expect(preferences.inputMethod?.target(for: "chat") == "chinese")
        let monitor = Kit.Store()
        try SharedDataManager.attachMonitorStore(monitor, to: container)
        #expect(try PreferenceScope.monitor.values(in: context)["CPU_sampleArray"] as? [Int] == [10, 20])
        #expect(monitor.int(key: "Network_usageReset_next", defaultValue: 0) == 12345)
        monitor.resetPreferences()
        #expect(!monitor.exist(key: "CPU_widget"))
        #expect(monitor.data(key: "Network_usageTotals") == Data([3, 4]))
        preferences.set(true, forKey: PreferenceKeys.showMenuBarExtra)
        var edited = input
        edited.rules.removeFirst()
        try preferences.saveInputMethod(edited)
        let reopened = try open()
        let after = try AppPreferences(container: reopened)
        #expect(after.bool(forKey: PreferenceKeys.showMenuBarExtra))
        #expect(after.inputMethod?.target(for: "chat") == "french")
        #expect(after.object(forKey: "resourceMonitor.CPU.enabled") as? Bool == false)
        let original = try V1.open(backup)
        #expect(try ModelContext(original).fetchCount(FetchDescriptor<V1.PreferenceEntity>()) == 12)
    }

    @Test func invalidLegacyConfigurationLeavesOriginalReadable() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try seed(invalid: true)
        #expect(throws: DecodingError.self) { try open() }
        // Trigger SwiftData's autosave after the failed migration has discarded its scratch store.
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        let original = try V1.open(url)
        let context = ModelContext(original)
        #expect(try context.fetchCount(FetchDescriptor<V1.PreferenceEntity>()) == 12)
        #expect(try context.fetch(FetchDescriptor<DataVersion>()).first?.version == 1)
    }

    @Test func managedTemplatesMoveWithRootAndExternalPathsStayAbsolute() throws {
        let container = try SharedDataManager.makeInMemoryContainer()
        let context = ModelContext(container)
        let config = ConfigService(modelContext: context, templateDirectory: templates)
        var file = NewFile(ext: ".txt", name: "Test", idx: 0)
        file.template = template
        try config.save(AppConfigData(newFiles: [file]))
        let row = try #require(context.fetch(FetchDescriptor<NewFileTypeEntity>()).first)
        #expect(row.templatePath == "example/文档 %20.txt")
        let moved = root.appending(path: "Moved")
        let movedService = ConfigService(modelContext: ModelContext(container), templateDirectory: moved)
        #expect(try movedService.load().newFiles.first?.template?.path == moved.appending(path: "example/文档 %20.txt").path)
        file.template = root.appending(path: "Templates-old/external.txt")
        try config.save(AppConfigData(newFiles: [file]))
        #expect(row.templatePath == file.template?.path)
        #expect(throws: CocoaError.self) { try TemplatePath.resolve("../unrelated", under: templates) }
    }

    @Test func rememberedSourceUpdatePreservesUnrelatedRowsAndBackupRoundTrips() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try SharedDataManager.makeContainer(configuration: ModelConfiguration(url: url, cloudKitDatabase: .none))
        let preferences = try AppPreferences(container: container)
        try preferences.saveInputMethod(input)
        let before = try ModelContext(container).fetch(FetchDescriptor<InputMethodRuleEntity>())
        let original = try #require(before.first { $0.bundleID == "chat" && $0.ruleType == "manual" })
        try preferences.rememberSource("spanish", for: "chat")
        let rows = try ModelContext(container).fetch(FetchDescriptor<InputMethodRuleEntity>())
        #expect(rows.count == 4)
        #expect(rows.contains { $0.persistentModelID == original.persistentModelID && $0.updatedAt == original.updatedAt })
        let manager = SettingsManagementService(config: ConfigService(modelContext: ModelContext(container)),
                                                defaults: preferences)
        let file = root.appending(path: "portable.plist")
        try await manager.export(AppConfigData(), to: file)
        let exported = try await SettingsBackupIO.read(file)
        let inputData = try #require(exported.data[InputMethodService.storageKey])
        var expected = input
        expected.rememberedSources["chat"] = "spanish"
        #expect(try JSONDecoder().decode(InputMethodConfiguration.self, from: inputData) == expected)
        _ = try manager.reset()
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<InputMethodRuleEntity>()) == 0)
        _ = try await manager.restore(from: file)
        #expect(try AppPreferences(container: container).inputMethod == expected)
    }
}
