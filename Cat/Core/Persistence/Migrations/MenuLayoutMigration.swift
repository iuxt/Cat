import Foundation

/// These five switches predate the App Group. Preserve explicit false values
/// and leave absent keys alone so the current defaults still apply.
nonisolated enum MenuLayoutMigration {
    static let keys = [
        PreferenceKeys.foldAppsMenu, PreferenceKeys.foldActionsMenu, PreferenceKeys.foldNewFileMenu,
        PreferenceKeys.foldCommonDirMenu, PreferenceKeys.showCommonDirs,
    ]

    static func migrate(from old: UserDefaults, to new: UserDefaults) {
        for key in keys {
            guard new.object(forKey: key) == nil, let existing = old.object(forKey: key) else { continue }
            new.set(existing, forKey: key)
            old.removeObject(forKey: key)
        }
    }
}
