/// Menu configuration shared by the running app, SwiftData and settings backups.
struct AppConfigData: Codable {
    var apps: [OpenWithApp] = []
    var actions: [RCAction] = []
    var newFiles: [NewFile] = []
    var commonDirs: [CommonDir] = []

    /// Resolve installed applications and home folders when creating the defaults.
    static var defaults: Self {
        Self(apps: OpenWithApp.defaultApps, actions: RCAction.all,
             newFiles: NewFile.all, commonDirs: CommonDir.defaults())
    }

    /// Array order is authoritative after an edit. Leave unrelated lists shared.
    mutating func reindexMenuItems() {
        for index in actions.indices where actions[index].idx != index {
            actions[index].idx = index
        }
        for index in newFiles.indices where newFiles[index].idx != index {
            newFiles[index].idx = index
        }
    }
}
