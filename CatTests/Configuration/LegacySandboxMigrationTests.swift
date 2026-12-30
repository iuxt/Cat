import Foundation
import Testing
@testable import Cat

struct LegacySandboxMigrationTests {
    @Test func importsActiveContainerOnceAndKeepsOriginalFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let identifier = "cat-migration-\(UUID())"
        let legacy = root.appendingPathComponent("old-container")
        let support = root.appendingPathComponent("support")
        let source = legacy.appendingPathComponent("Library/Preferences/\(identifier).plist")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }
        let values: [String: Any] = ["showCommonDirs": false, "inputRules": Data([1, 2]), "count": 0]
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: source)
        let previous: [String: Any] = ["showCommonDirs": true, "unrelated": "keep"]
        let template = legacy.appendingPathComponent("Library/Application Support/Cat/Templates/sample.txt")
        try FileManager.default.createDirectory(at: template.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("template".utf8).write(to: template)

        let loaded = try LegacySandboxMigration.load(standard: previous, identifier: identifier, legacyData: legacy, support: support)
        #expect(loaded["showCommonDirs"] as? Bool == false)
        #expect(loaded["inputRules"] as? Data == Data([1, 2]))
        #expect(loaded["count"] as? Int == 0)
        #expect(loaded["unrelated"] as? String == "keep")
        #expect(try Data(contentsOf: source) == data)
        #expect(try Data(contentsOf: template) == Data("template".utf8))
        #expect(try Data(contentsOf: support.appendingPathComponent("Cat/Templates/sample.txt")) == Data("template".utf8))
        let templates = support.appending(path: "Cat/Templates")
        #expect(LegacySandboxMigration.relocatedTemplate(template.path, legacyData: legacy, templates: templates)
                == templates.appending(path: "sample.txt").path)
        let external = root.appending(path: "outside/sample.txt").path
        #expect(LegacySandboxMigration.relocatedTemplate(external, legacyData: legacy, templates: templates) == external)
        #expect(previous["showCommonDirs"] as? Bool == true)

        var migrated = previous
        migrated[LegacySandboxMigration.marker] = true
        let current = try LegacySandboxMigration.load(standard: migrated, identifier: identifier, legacyData: legacy, support: support)
        #expect(current["showCommonDirs"] as? Bool == true)
    }

    @Test func cleanInstallDoesNotResetExistingPreferences() throws {
        let absent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let current = try LegacySandboxMigration.load(standard: ["showMenuBarExtra": false], identifier: "test",
                                                      legacyData: absent, support: absent)
        #expect(current["showMenuBarExtra"] as? Bool == false)
        #expect(!FileManager.default.fileExists(atPath: absent.path))
    }
}
