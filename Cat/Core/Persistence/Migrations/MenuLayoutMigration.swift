import Foundation

/// These five switches predate the App Group. Preserve explicit false values
/// and leave absent keys alone so the current defaults still apply.
nonisolated enum MenuLayoutMigration {
    static let keys = [
        PreferenceKeys.foldAppsMenu, PreferenceKeys.foldActionsMenu, PreferenceKeys.foldNewFileMenu,
        PreferenceKeys.foldCommonDirMenu, PreferenceKeys.showCommonDirs,
    ]

    static func merged(standard: [String: Any], group: [String: Any]) -> [String: Any] {
        var result = group
        for key in keys where result[key] == nil { result[key] = standard[key] }
        return result
    }
}
