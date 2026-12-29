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

extension UserDefaults {
    static let group: UserDefaults = {
#if RC_LOCAL_BUILD
        // 配置只由主程序持久化，扩展通过 IPC 接收，无需访问受保护的 suite。
        return .standard
#else
        if let suite = UserDefaults(suiteName: SharedAppGroup.identifier) {
            return suite
        }
        return .standard
#endif
    }()
}
