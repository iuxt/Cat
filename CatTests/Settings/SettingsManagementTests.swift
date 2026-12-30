import Foundation
import SwiftData
import Testing
@testable import Cat

@MainActor
struct SettingsManagementTests {
    private func withFixture(_ work: (URL, ConfigService, AppPreferences, SettingsManagementService) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cat-settings-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let configuration = ModelConfiguration(url: root.appendingPathComponent("store.sqlite"), cloudKitDatabase: .none)
        let container = try SharedDataManager.makeContainer(configuration: configuration)
        defer { try? container.erase() }
        let config = ConfigService(modelContext: ModelContext(container), templateDirectory: root.appendingPathComponent("templates"))
        let defaults = try AppPreferences(container: container)
        let service = SettingsManagementService(config: config, defaults: defaults)
        try await work(root, config, defaults, service)
    }

    @Test func sameNamedDestinationsUseDistinctParentPathsWithoutChangingIDs() async throws {
        try await withFixture { root, config, defaults, _ in
            let state = AppState(configService: config, menuDefaults: defaults)
            for path in ["A/shared/data", "B/shared/data", "C/notes"] {
                let url = root.appendingPathComponent(path)
                state.addCommonDirectory(CommonDir(id: path, name: url.lastPathComponent, url: url, icon: "folder"))
            }
            #expect(state.folderMenuItems.isEmpty)
            state.showCommonDirs = true
            let items = MenuService().buildConfig(from: state).commonDirs
            #expect(items.map(\.name) == ["data — A/shared", "data — B/shared", "notes"])
            #expect(items.map(\.id) == state.cdirs.map(\.id))
            #expect(items.map(\.url) == state.cdirs.map { $0.url.path })
        }
    }

    @Test func settingsEditsPersistAndPublishOnceWithoutViewCallbacks() async throws {
        try await withFixture { root, config, defaults, _ in
            let state = AppState(configService: config, menuDefaults: defaults)
            let menu = MenuService()
            var updates: [MenuConfigPayload] = []
            state.onMenuChange = { [weak state] in
                if let state { updates.append(menu.buildConfig(from: state)) }
            }

            state.showCommonDirs = true
            state.foldAppsMenu = true
            state.foldActionsMenu = true
            state.foldArchivesMenu = true
            state.foldNewFileMenu = false
            state.foldCommonDirMenu = false
            state.appIconStyle = 2
            #expect(updates.count == 7)
            #expect(updates.last?.iconStyle == 2)

            let a = CommonDir(id: "a", name: "A", url: root.appendingPathComponent("a"), icon: "folder")
            let b = CommonDir(id: "b", name: "B", url: root.appendingPathComponent("b"), icon: "folder")
            state.addCommonDirectory(a)
            state.addCommonDirectory(b)
            state.addCommonDirectory(CommonDir(id: "c", name: "C", url: a.url, icon: "folder"))
            #expect(updates.count == 9)
            state.moveCommonDirectories(from: IndexSet(integer: 1), to: 0)
            let removedAt = try #require(state.removeCommonDirectory(id: "b"))
            #expect(removedAt == 0)
            state.addCommonDirectory(b, at: removedAt)
            #expect(updates.count == 12)
            #expect(updates.last?.commonDirs.map(\.id) == ["b", "a"])
            #expect(try config.load().commonDirs.map(\.id) == ["b", "a"])

            let file = NewFile(ext: "abc", name: "ABC", idx: 0)
            state.addNewFile(file)
            state.setNewFileEnabled(id: file.id, enabled: false)
            #expect(updates.count == 14)
            #expect(updates.last?.newFiles.isEmpty == true)
            #expect(try config.load().newFiles.first?.enabled == false)
            let data = try await state.settingsBackup()
            let document = try PropertyListDecoder().decode(SettingsBackup.self, from: data)
            let snapshot = try JSONDecoder().decode(AppConfigData.self, from: document.configuration)
            #expect(snapshot.commonDirs.map(\.id) == ["b", "a"])
            #expect(snapshot.newFiles.first?.enabled == false)
            let backup = root.appendingPathComponent("settings.plist")
            try await state.exportSettings(to: backup)
            try state.resetSettings()
            try await state.restoreSettings(from: backup)
            #expect(updates.count == 16)
            #expect(updates.last?.commonDirs.map(\.id) == ["b", "a"])
        }
    }

    @Test(arguments: [0, 1, 2], [true, false])
    func newFileMenuOmitsEmptySubmenus(enabled: Int, folded: Bool) async throws {
        try await withFixture { _, config, defaults, _ in
            let state = AppState(configService: config, menuDefaults: defaults)
            state.foldNewFileMenu = folded
            var files = Array(NewFile.all.prefix(3))
            for index in files.indices { files[index].enabled = index < enabled }
            state.applyConfiguration(AppConfigData(newFiles: files))
            let menu = MenuService().buildConfig(from: state)
            #expect(menu.newFiles.map(\.id) == state.newFiles.prefix(enabled).map(\.id))
            #expect(menu.showsNewFileSubmenu == (folded && enabled > 0))
        }
    }

    @Test func menuPreferencesReflectRestoreAndResetWithoutRelaunch() async throws {
        try await withFixture { root, config, defaults, manager in
            let state = AppState(configService: config, menuDefaults: defaults)
            let menu = MenuService()
            let backup = root.appendingPathComponent("preferences.plist")
            let initial = try manager.reset()
            state.applyConfiguration(initial)
            state.foldAppsMenu = true
            state.foldActionsMenu = true
            state.foldArchivesMenu = false
            state.foldNewFileMenu = false
            state.foldCommonDirMenu = false
            state.showCommonDirs = true
            state.appIconStyle = 2
            try await manager.export(initial, to: backup)
            state.applyConfiguration(try manager.reset())
            let reset = menu.buildConfig(from: state)
            #expect(!reset.appsCollapsed && !reset.actionsCollapsed && reset.archivesCollapsed)
            #expect(reset.newFilesCollapsed && reset.commonDirsCollapsed)
            #expect(reset.commonDirs.isEmpty)
            #expect(reset.iconStyle == RCAppIconStyle.simple.rawValue)
            #expect(defaults.object(forKey: "foldNewFileMenu") == nil)
            state.applyConfiguration(try await manager.restore(from: backup))
            let restored = menu.buildConfig(from: state)
            #expect(restored.appsCollapsed && restored.actionsCollapsed && !restored.archivesCollapsed)
            #expect(!restored.newFilesCollapsed && !restored.commonDirsCollapsed)
            #expect(restored.commonDirs.count == initial.commonDirs.count)
            #expect(restored.iconStyle == 2)
        }
    }

    @Test func monitorBackupRestoresModuleVisibility() async throws {
        try await withFixture { root, _, defaults, manager in
            let backup = root.appendingPathComponent("monitor.plist")
            let monitors = ResourceMonitorService(defaults: defaults, center: NotificationCenter()) { _ in MonitorSpy() }
            monitors.setEnabled(false, for: .memory)
            monitors.setEnabled(true, for: .gpu)
            monitors.setEnabled(true, for: .sensors)
            try await manager.export(AppConfigData(), to: backup)

            _ = try manager.reset()
            monitors.resetConfiguration {}
            #expect(monitors.isEnabled(.memory))
            #expect(!monitors.isEnabled(.gpu))
            #expect(!monitors.isEnabled(.sensors))
            _ = try await manager.restore(from: backup)
            monitors.reloadConfiguration()
            let restored = ResourceMonitorService(defaults: defaults, center: NotificationCenter())
            for service in [monitors, restored] {
                #expect(!service.isEnabled(.memory))
                #expect(service.isEnabled(.gpu))
                #expect(service.isEnabled(.sensors))
            }
        }
    }

    @Test func oldBackupMigratesBeforeTheFirstMenuAndNewActionsCanBeDisabled() async throws {
        try await withFixture { root, config, defaults, manager in
            let file = root.appendingPathComponent("legacy.plist")
            var legacy = RCAction.all.filter { $0.id != RCAction.pgpEncryptID }
            legacy[0].enabled = false
            for i in legacy.indices { legacy[i].idx = i }
            try await manager.export(AppConfigData(actions: legacy), to: file)
            let state = AppState(configService: config, menuDefaults: defaults)
            state.applyConfiguration(try await manager.restore(from: file))
            #expect(state.actions.map(\.id) == legacy.map(\.id) + [RCAction.pgpEncryptID])
            #expect(state.actions.first?.enabled == false)
            #expect(state.getActionItem(rid: RCAction.pgpEncryptID)?.enabled == true)
            state.setActionItemEnabled(rid: RCAction.pgpEncryptID, enabled: false)
            let reloaded = try config.load()
            #expect(reloaded.actions.map(\.id) == state.actions.map(\.id))
            #expect(reloaded.actions.last?.enabled == false)
        }
    }

    @Test func backupRoundTripIncludesTemplatesAppOptionsAndInputMethodRules() async throws {
        try await withFixture { root, config, defaults, service in
            let template = root.appendingPathComponent("template.txt")
            try Data("original template".utf8).write(to: template)
            let package = root.appendingPathComponent("template.pages")
            try FileManager.default.createDirectory(at: package.appendingPathComponent("empty"), withIntermediateDirectories: true)
            try Data("package contents".utf8).write(to: package.appendingPathComponent("index"))
            var app = OpenWithApp(id: "editor", appURL: URL(fileURLWithPath: "/Applications/Editor.app"))
            app.arguments = ["--new-window", "space value"]
            app.environment = ["KEY": "value=with=equals"]
            app.opensNewInstance = true
            app.showInToolbar = false
            var file = NewFile(ext: ".txt", name: "Custom", idx: 0, id: "custom")
            file.template = template
            var packageFile = NewFile(ext: ".pages", name: "Package", idx: 1, id: "package")
            packageFile.template = package
            var action = RCAction.copyPath; action.enabled = false
            let snapshot = AppConfigData(apps: [app], actions: [action], newFiles: [file, packageFile], commonDirs: [
                CommonDir(id: "z", name: "Z", url: root, icon: "folder"),
                CommonDir(id: "a", name: "A", url: root.appendingPathComponent("other"), icon: "folder")
            ])
            defaults.set(true, forKey: "foldArchivesMenu")
            defaults.set(9, forKey: "archiveCompressionLevel")
            defaults.set(PGPOutputFormat.asc.rawValue, forKey: PGPOutputFormat.preferenceKey)
            defaults.set(false, forKey: PGPOutputFormat.separateFilesKey)
            var input = InputMethodConfiguration()
            input.enabled = true
            input.rules = [InputMethodRule(bundleID: "editor", name: "Editor", sourceID: "test-source")]
            try defaults.saveInputMethod(input)
            defaults.set("keep me", forKey: "unrelated-cache")
            let backup = root.appendingPathComponent("backup.plist")
            try await service.export(snapshot, to: backup)
            try Data("changed later".utf8).write(to: template)
            defaults.set(false, forKey: "foldArchivesMenu")
            defaults.set(true, forKey: "archiveExcludeFiles")
            defaults.set(true, forKey: PGPOutputFormat.separateFilesKey)
            let restored = try await service.restore(from: backup)
            #expect(restored.apps.first?.arguments == app.arguments)
            #expect(restored.apps.first?.environment == app.environment)
            #expect(restored.apps.first?.opensNewInstance == true)
            #expect(restored.apps.first?.showInToolbar == false)
            let restoredTemplate = try #require(restored.newFiles.first?.template)
            #expect(restoredTemplate != template)
            #expect(try String(contentsOf: restoredTemplate, encoding: .utf8) == "original template")
            let restoredPackage = try #require(restored.newFiles.last?.template)
            #expect(try String(contentsOf: restoredPackage.appendingPathComponent("index"), encoding: .utf8) == "package contents")
            #expect(FileManager.default.fileExists(atPath: restoredPackage.appendingPathComponent("empty").path))
            let persisted = try config.load()
            #expect(persisted.newFiles.first?.template == restoredTemplate)
            #expect(persisted.commonDirs.map(\.id) == ["z", "a"])
            #expect(persisted.actions.first?.enabled == false)
            #expect(defaults.bool(forKey: "foldArchivesMenu"))
            #expect(defaults.integer(forKey: "archiveCompressionLevel") == 9)
            #expect(defaults.object(forKey: "archiveExcludeFiles") == nil)
            #expect(defaults.string(forKey: PGPOutputFormat.preferenceKey) == PGPOutputFormat.asc.rawValue)
            #expect(!defaults.bool(forKey: PGPOutputFormat.separateFilesKey))
            #expect(defaults.inputMethod == input)
            #expect(defaults.string(forKey: "unrelated-cache") == "keep me")

            let sibling = restoredPackage.deletingLastPathComponent().appendingPathComponent("unrelated")
            try Data("keep sibling".utf8).write(to: sibling)
            let state = AppState(configService: config, menuDefaults: defaults)
            state.applyConfiguration(persisted)
            state.resetFiletypeItems()
            #expect(!FileManager.default.fileExists(atPath: restoredPackage.path))
            #expect(!FileManager.default.fileExists(atPath: restoredTemplate.path))
            #expect(try String(contentsOf: sibling, encoding: .utf8) == "keep sibling")
            #expect(try String(contentsOf: package.appendingPathComponent("index"), encoding: .utf8) == "package contents")
        }
    }

    @Test func templatePermissionsSurviveBackupAndCreation() async throws {
        try await withFixture { root, _, _, service in
            let fm = FileManager.default
            let script = root.appendingPathComponent("Tool.command")
            let package = root.appendingPathComponent("Document.package")
            let helper = package.appendingPathComponent("Contents/helper")
            try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
            for (url, mode) in [(script, 0o755), (helper, 0o700)] {
                try Data("#!/bin/sh\n".utf8).write(to: url)
                try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            }
            var plain = NewFile(ext: ".command", name: "Tool", idx: 0)
            plain.template = script
            var packaged = NewFile(ext: ".package", name: "Document", idx: 1)
            packaged.template = package
            let backup = root.appendingPathComponent("templates.plist")
            try await service.export(AppConfigData(newFiles: [plain, packaged]), to: backup)
            let restored = try await service.restore(from: backup)
            for file in restored.newFiles {
                let template = try #require(file.template)
                let created = try await FileActionWorker.create(in: root, extension: file.ext, template: template, baseName: "New")
                let isScript = file.id == plain.id
                let executable = isScript ? created : created.appendingPathComponent("Contents/helper")
                let attributes = try fm.attributesOfItem(atPath: executable.path)
                #expect(attributes[.posixPermissions] as? Int == (isScript ? 0o755 : 0o700))
            }
            #expect(restored.newFiles.count == 2)
        }
    }

    @Test func resourceForksSurviveBackupForFilesAndPackages() async throws {
        try await withFixture { root, _, _, _ in
            let package = root.appendingPathComponent("Template.pages")
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
            let file = package.appendingPathComponent("contents")
            let bytes = Data("resource only".utf8)
            func fork(_ url: URL) -> URL { url.appendingPathComponent("..namedfork/rsrc") }
            try Data().write(to: file)
            try bytes.write(to: fork(file))
            let url = root.appendingPathComponent("backup.plist")
            try await SettingsBackupIO.write(.init(configuration: Data()), templates: [("single", file), ("package", package)], to: url)
            var backup = try await SettingsBackupIO.read(url)
            let restored = try await SettingsBackupIO.restoreTemplates(backup.templates, in: root.appendingPathComponent("out"))
            let single = try #require(restored["single"])
            let nested = try #require(restored["package"]).appendingPathComponent("contents")
            for copy in [single, nested] {
                #expect(try Data(contentsOf: copy).isEmpty)
                #expect(try Data(contentsOf: fork(copy)) == bytes)
            }
            backup.templates["single"]?.resourceForks = ["other": bytes]
            try PropertyListEncoder().encode(backup).write(to: url)
            await #expect(throws: SettingsBackupError.self) { try await SettingsBackupIO.read(url) }
        }
    }

    @Test func manualTemplateCopiesAreRetiredOnlyAfterTheirFinalReference() async throws {
        try await withFixture { root, config, _, service in
            let fm = FileManager.default
            let source = root.appendingPathComponent("example.pages")
            try fm.createDirectory(at: source, withIntermediateDirectories: false)
            try Data("data".utf8).write(to: source.appendingPathComponent("contents"))
            let copy = try await FileActionWorker.importTemplate(from: source, into: config.templateDirectory)
            let old = config.templateDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("old.txt")
            try fm.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: false)
            try Data().write(to: old)
            var a = NewFile.txt, b = NewFile.md
            a.template = copy
            b.template = copy
            try config.save(AppConfigData(newFiles: [a, b]))
            a.template = old
            try config.save(AppConfigData(newFiles: [a, b]))
            #expect(fm.fileExists(atPath: copy.path))
            try config.save(AppConfigData(newFiles: [a]))
            #expect(!fm.fileExists(atPath: copy.deletingLastPathComponent().path))
            _ = try service.reset()
            #expect(!fm.fileExists(atPath: old.deletingLastPathComponent().path))
            #expect(fm.fileExists(atPath: source.appendingPathComponent("contents").path))
        }
    }

    @Test func legacyTemplatePermissionsAreOptionalAndSpecialModesAreRejected() async throws {
        try await withFixture { root, _, _, _ in
            let file = root.appendingPathComponent("legacy.plist")
            var backup = SettingsBackup(configuration: Data())
            let bytes = Data("ordinary file".utf8)
            backup.templates["old"] = .init(isDirectory: false, directories: [], files: ["": bytes])
            try PropertyListEncoder().encode(backup).write(to: file)
            let legacy = try await SettingsBackupIO.read(file)
            let restored = try await SettingsBackupIO.restoreTemplates(legacy.templates, in: root.appendingPathComponent("staging"))
            let url = try #require(restored["old"])
            #expect(try Data(contentsOf: url) == bytes)
            #expect(!FileManager.default.isExecutableFile(atPath: url.path))

            backup.templates["old"]?.permissions = ["": 0o4755]
            try PropertyListEncoder().encode(backup).write(to: file)
            await #expect(throws: SettingsBackupError.self) { try await SettingsBackupIO.read(file) }
        }
    }

    @Test func repeatedRestoreAndResetReclaimOnlyUnreferencedTemplateCopies() async throws {
        try await withFixture { root, config, defaults, service in
            let fm = FileManager.default
            let original = root.appendingPathComponent("original.txt")
            try Data("keep".utf8).write(to: original)
            var a = NewFile.txt, b = NewFile.md
            a.template = original
            b.template = original
            let snapshot = AppConfigData(newFiles: [a, b])
            try config.save(snapshot)
            let backup = root.appendingPathComponent("templates.plist")
            try await service.export(snapshot, to: backup)
            let first = try await service.restore(from: backup)
            let firstBatch = try #require(first.newFiles.first?.template).deletingLastPathComponent()
            _ = try config.load() // Exercise reconciliation without a cached snapshot.
            let second = try await service.restore(from: backup)
            #expect(!fm.fileExists(atPath: firstBatch.path))
            let shared = try #require(second.newFiles.first?.template)
            let other = try #require(second.newFiles.last?.template)
            let batch = shared.deletingLastPathComponent()
            #expect(try String(contentsOf: shared, encoding: .utf8) == "keep")
            #expect(fm.fileExists(atPath: other.path))

            let state = AppState(configService: config, menuDefaults: defaults)
            state.applyConfiguration(second)
            var updated = state.newFiles[1]
            updated.template = shared
            updated.enabled = false
            state.updateNewFile(updated)
            #expect(!fm.fileExists(atPath: other.path))
            state.deleteNewFile(id: a.id)
            #expect(fm.fileExists(atPath: shared.path))
            state.deleteNewFile(id: b.id)
            #expect(!fm.fileExists(atPath: batch.path))

            let last = try await service.restore(from: backup)
            let lastBatch = try #require(last.newFiles.first?.template).deletingLastPathComponent()
            _ = try service.reset()
            #expect(!fm.fileExists(atPath: lastBatch.path))
            #expect(try String(contentsOf: original, encoding: .utf8) == "keep")
        }
    }

    @Test func failedRestoreDiscardsStagingAndKeepsCommittedTemplates() async throws {
        final class FailedRead: ConfigFetching {
            func fetch<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) throws -> [T] {
                throw CocoaError(.fileReadUnknown)
            }
        }
        try await withFixture { root, config, defaults, service in
            let original = root.appendingPathComponent("original.txt")
            try Data("keep".utf8).write(to: original)
            var file = NewFile.txt
            file.template = original
            let backup = root.appendingPathComponent("settings.plist")
            try await service.export(AppConfigData(newFiles: [file]), to: backup)
            let first = try await service.restore(from: backup)
            let current = try #require(first.newFiles.first?.template)
            let blocked = ConfigService(modelContext: config.modelContext, reader: FailedRead(),
                                        templateDirectory: config.templateDirectory)
            #expect(throws: CocoaError.self) { try blocked.load() }
            let manager = SettingsManagementService(config: blocked, defaults: defaults)
            await #expect(throws: CocoaError.self) { try await manager.restore(from: backup) }
            #expect(try config.load().newFiles.first?.template == current)
            #expect(try String(contentsOf: current, encoding: .utf8) == "keep")
            let batches = try FileManager.default.contentsOfDirectory(atPath: config.templateDirectory.path)
            #expect(batches == [current.deletingLastPathComponent().lastPathComponent])
        }
    }

    @Test func templateCleanupSkipsForeignPathsAndSymlinkedBatches() async throws {
        try await withFixture { root, config, _, _ in
            let fm = FileManager.default
            let external = root.appendingPathComponent("import-\(UUID())")
            let linked = config.templateDirectory.appendingPathComponent("import-\(UUID())")
            let unmanaged = config.templateDirectory.appendingPathComponent("import-manual")
            try fm.createDirectory(at: external, withIntermediateDirectories: true)
            try fm.createDirectory(at: unmanaged, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: linked, withDestinationURL: external)
            let filename = UUID().uuidString
            let paths = [external, linked, unmanaged].map { $0.appendingPathComponent(filename) }
            for path in [paths[0], paths[2]] { try Data("keep".utf8).write(to: path) }
            let files = zip(NewFile.all, paths).map { file, url in
                var file = file
                file.template = url
                return file
            }
            try config.save(AppConfigData(newFiles: files))
            try config.save(AppConfigData())
            for path in paths { #expect(try String(contentsOf: path, encoding: .utf8) == "keep") }
        }
    }

    @Test func invalidBackupsLeaveTheCurrentSettingsUntouched() async throws {
        try await withFixture { root, config, defaults, service in
            let current = AppConfigData(apps: [OpenWithApp(id: "keep", appURL: URL(fileURLWithPath: "/Applications/Keep.app"))])
            try config.save(current)
            defaults.set(true, forKey: "foldAppsMenu")
            let url = root.appendingPathComponent("bad.plist")
            var backup = SettingsBackup(configuration: try JSONEncoder().encode(AppConfigData()))
            backup.version = 99
            try PropertyListEncoder().encode(backup).write(to: url)
            await #expect(throws: SettingsBackupError.self) { try await service.restore(from: url) }
            backup.version = 1
            backup.booleans["unrecognized-setting"] = true
            try PropertyListEncoder().encode(backup).write(to: url)
            await #expect(throws: SettingsBackupError.self) { try await service.restore(from: url) }
            backup.booleans = [:]
            backup.templates["evil"] = SettingsBackup.Template(isDirectory: true, directories: [], files: ["../escape": Data()])
            try PropertyListEncoder().encode(backup).write(to: url)
            await #expect(throws: SettingsBackupError.self) { try await service.restore(from: url) }
            #expect(try config.load().apps.map(\.id) == ["keep"])
            #expect(defaults.bool(forKey: "foldAppsMenu"))
            #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("escape").path))
        }
    }

    @Test func backupDirectoryLimitIsSharedAcrossTemplates() async throws {
        try await withFixture { root, _, _, _ in
            let fm = FileManager.default
            let templates = try [("a", 5_000), ("b", 5_001)].map { id, count in
                let folder = root.appendingPathComponent(id, isDirectory: true)
                try fm.createDirectory(at: folder, withIntermediateDirectories: false)
                for index in 0..<count {
                    try fm.createDirectory(at: folder.appendingPathComponent(String(index)), withIntermediateDirectories: false)
                }
                return (id, folder)
            }
            let destination = root.appendingPathComponent("backup.plist")
            let snapshot = SettingsBackup(configuration: Data())
            await #expect(throws: SettingsBackupError.tooLarge) {
                try await SettingsBackupIO.write(snapshot, templates: templates, to: destination)
            }
            #expect(!fm.fileExists(atPath: destination.path))
            try fm.removeItem(at: templates[1].1.appendingPathComponent("5000"))
            try await SettingsBackupIO.write(snapshot, templates: templates, to: destination)
            #expect(try await SettingsBackupIO.read(destination).templates.values.flatMap(\.directories).count == 10_000)
        }
    }

    @Test func resetRestoresDefaultsAndRetainsFolderGrantsAndUnrelatedPreferences() async throws {
        try await withFixture { _, config, defaults, service in
            try config.save(AppConfigData(apps: [OpenWithApp(id: "custom", appURL: URL(fileURLWithPath: "/tmp/Custom.app"))]))
            config.modelContext.insert(BookmarkEntity(bookmarkData: Data("grant".utf8), pathString: "/tmp/granted"))
            try config.modelContext.save()
            defaults.set(true, forKey: "foldAppsMenu")
            defaults.set("keep", forKey: "unrelated-cache")
            let reset = try service.reset()
            #expect(reset.actions.map(\.id) == RCAction.all.map(\.id))
            #expect(reset.newFiles.map(\.id) == NewFile.all.map(\.id))
            #expect(try !config.load().apps.contains { $0.id == "custom" })
            #expect(defaults.object(forKey: "foldAppsMenu") == nil)
            #expect(defaults.string(forKey: "unrelated-cache") == "keep")
            #expect(try config.modelContext.fetch(FetchDescriptor<BookmarkEntity>()).count == 1)
        }
    }
}
