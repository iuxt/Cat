import Foundation

nonisolated enum PreferenceKeys {
    static let showMenuBarExtra = "showMenuBarExtra"
    static let globalApplicationArgumentsString = "GLOBAL_APPLICATION_ARGUMENTS_STRING"
    static let globalApplicationEnvironmentString = "GLOBAL_APPLICATION_ENVIRONMENT_STRING"

    static let foldAppsMenu = "foldAppsMenu"
    static let foldActionsMenu = "foldActionsMenu"
    static let foldArchivesMenu = "foldArchivesMenu"
    static let foldNewFileMenu = "foldNewFileMenu"
    static let foldCommonDirMenu = "foldCommonDirMenu"
    static let showCommonDirs = "showCommonDirs"
    static let appIconStyle = "appIconStyle"

    static let archiveCompressionFormat = "archiveCompressionFormat"
    static let archiveCompressionLevel = "archiveCompressionLevel"
    static let archiveCompressionThreads = "archiveCompressionThreads"
    static let archiveExcludeFiles = "archiveExcludeFiles"
    static let archiveExclusionList = "archiveExclusionList"
}

extension AppPreferences {
    func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    func integer(forKey key: String) -> Int { object(forKey: key) as? Int ?? 0 }
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
}
