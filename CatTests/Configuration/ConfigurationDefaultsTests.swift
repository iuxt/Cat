import Foundation
import SwiftData
import Testing
@testable import Cat

@MainActor
struct ConfigurationDefaultsTests {
    @Test func firstLaunchResetAndReloadUseTheSameMenuDefaults() throws {
        let container = try SharedDataManager.makeInMemoryContainer()
        let context = ModelContext(container)
        try SharedDataManager.initializeDefaultData(context: context)
        let config = ConfigService(modelContext: context)
        let initial = try config.load()
        let suite = "cat-menu-defaults-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        try config.save(AppConfigData(newFiles: [NewFile(ext: ".custom", name: "Custom", idx: 0)]))
        let reset = try SettingsManagementService(config: config, defaults: defaults).reset()
        let reloaded = try ConfigService(modelContext: ModelContext(container)).load()

        let expected = AppConfigData.defaults
        for snapshot in [initial, reset, reloaded] {
            // Installed apps may receive fresh IDs when rediscovered.
            #expect(snapshot.apps.map(\.url.path) == expected.apps.map(\.url.path))
            #expect(snapshot.apps.map(\.itemName) == expected.apps.map(\.itemName))
            #expect(snapshot.actions.map(\.id) == RCAction.all.map(\.id))
            #expect(snapshot.actions.map(\.idx) == Array(RCAction.all.indices))
            #expect(snapshot.actions.map(\.enabled) == RCAction.all.map(\.enabled))
            #expect(snapshot.actions.map(\.icon) == RCAction.all.map(\.icon))
            #expect(snapshot.commonDirs.map(\.id) == ["desktop", "documents", "downloads", "applications", "home"])
            #expect(snapshot.commonDirs.map(\.url.path) == expected.commonDirs.map(\.url.path))
            #expect(snapshot.commonDirs.map(\.icon) == expected.commonDirs.map(\.icon))
        }

        let ids = ["txt", "md", "json", "docx", "pptx", "xlsx", "pages", "key", "numbers"]
        // NewFile equality checks only identity. Compare each persisted field explicitly.
        for files in [NewFile.all, initial.newFiles, reset.newFiles, reloaded.newFiles] {
            #expect(files.map(\.id) == ids)
            #expect(files.map(\.idx) == Array(ids.indices))
            #expect(files.map(\.ext) == ids.map { "." + $0 })
            #expect(files.map(\.enabled) == ids.map { $0 != "json" })
            #expect(files.map(\.name) == NewFile.all.map(\.name))
            #expect(files.map(\.icon) == NewFile.all.map(\.icon))
            #expect(files.allSatisfy { $0.openApp == nil && $0.template == nil })
        }
    }
}
