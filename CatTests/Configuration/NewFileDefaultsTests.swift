import Foundation
import SwiftData
import Testing
@testable import Cat

@MainActor
struct NewFileDefaultsTests {
    @Test func firstLaunchAndResetUseTheSameFileTypesInOrder() throws {
        let container = try ModelContainer(
            for: AppEntity.self, ActionEntity.self, NewFileTypeEntity.self,
                 CommonDirEntity.self, BookmarkEntity.self, DataVersion.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = ModelContext(container)
        try SharedDataManager.initializeDefaultData(context: context)
        let config = ConfigService(modelContext: context)
        let initial = try config.load().newFiles
        let suite = "cat-file-defaults-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        try config.save(AppConfigData(newFiles: [NewFile(ext: ".custom", name: "Custom", idx: 0)]))
        let reset = try SettingsManagementService(config: config, defaults: defaults).reset().newFiles
        let reloaded = try ConfigService(modelContext: ModelContext(container)).load().newFiles

        let ids = ["txt", "md", "json", "docx", "pptx", "xlsx", "pages", "key", "numbers"]
        // NewFile equality checks only identity. Compare each persisted field explicitly.
        for files in [NewFile.all, initial, reset, reloaded] {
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
