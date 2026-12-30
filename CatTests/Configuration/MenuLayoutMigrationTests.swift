import Foundation
import Testing

@testable import Cat

struct MenuLayoutMigrationTests {
    @Test func missingLayoutValuesComeFromStandardWithoutChangingEitherSource() {
        let standard: [String: Any] = ["showCommonDirs": true, "foldAppsMenu": false, "archiveCompressionThreads": 4]
        let group: [String: Any] = ["showCommonDirs": false, "foldCommonDirMenu": true]
        let merged = MenuLayoutMigration.merged(standard: standard, group: group)
        #expect(merged["showCommonDirs"] as? Bool == false)
        #expect(merged["foldAppsMenu"] as? Bool == false)
        #expect(merged["foldCommonDirMenu"] as? Bool == true)
        #expect(merged["foldNewFileMenu"] == nil)
        #expect(merged["archiveCompressionThreads"] == nil)
        #expect(standard["showCommonDirs"] as? Bool == true)
        #expect(group["foldAppsMenu"] == nil)
    }

    @Test func everyDeclaredToggleKeyIsCovered() {
        // A new layout switch added without joining this list would silently keep
        // whatever the old store held.
        #expect(MenuLayoutMigration.keys.contains("showCommonDirs"))
        #expect(MenuLayoutMigration.keys.contains("foldCommonDirMenu"))
        #expect(MenuLayoutMigration.keys.count == 5)
    }
}
