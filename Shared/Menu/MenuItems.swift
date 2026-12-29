import Foundation

/// Menu item for opening files with external applications
struct AppMenuItem: Codable {
    let id: String
    let name: String
    let icon: String
    let tag: Int
    let appURL: String?  // 应用路径，用于获取应用图标
    /// 是否以新实例打开（浏览器类 app 新开窗口而非新 tab）。
    /// 扩展端快链路直接打开 App 时需要这个字段。
    let opensNewInstance: Bool
    /// 是否在 Finder 自定义工具栏菜单中显示
    let showInToolbar: Bool
    /// 是否在右键菜单中显示
    let showInContextMenu: Bool
    /// 「选中文件时打开所在目录」显式开关；nil = 未手动设置（跟随预设终端分类）
    let opensContainingDir: Bool?

    init(id: String, name: String, icon: String, tag: Int, appURL: String? = nil, opensNewInstance: Bool = false,
         showInToolbar: Bool = true, showInContextMenu: Bool = true, opensContainingDir: Bool? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.tag = tag
        self.appURL = appURL
        self.opensNewInstance = opensNewInstance
        self.showInToolbar = showInToolbar
        self.showInContextMenu = showInContextMenu
        self.opensContainingDir = opensContainingDir
    }

    func isVisible(for trigger: MenuTrigger) -> Bool {
        trigger == .toolbar ? showInToolbar : showInContextMenu
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, tag, appURL, opensNewInstance
        case showInToolbar, showInContextMenu, opensContainingDir
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        icon = try values.decode(String.self, forKey: .icon)
        tag = try values.decode(Int.self, forKey: .tag)
        appURL = try values.decodeIfPresent(String.self, forKey: .appURL)
        opensNewInstance = try values.decodeIfPresent(Bool.self, forKey: .opensNewInstance) ?? false
        showInToolbar = try values.decodeIfPresent(Bool.self, forKey: .showInToolbar) ?? true
        showInContextMenu = try values.decodeIfPresent(Bool.self, forKey: .showInContextMenu) ?? true
        opensContainingDir = try values.decodeIfPresent(Bool.self, forKey: .opensContainingDir)
    }

}

/// Menu item for custom actions (copy path, delete, etc.)
struct ActionMenuItem: Codable {
    let id: String
    let name: String
    let icon: String
    let tag: Int

    init(id: String, name: String, icon: String, tag: Int) {
        self.id = id
        self.name = name
        self.icon = icon
        self.tag = tag
    }
}

/// Menu item for creating new files
struct NewFileMenuItem: Codable {
    static let customFileId = "__cat_custom_new_file"

    let id: String
    let name: String
    let ext: String
    let icon: String
    let appURL: String?

    init(id: String, name: String, ext: String, icon: String, appURL: String? = nil) {
        self.id = id
        self.name = name
        self.ext = ext
        self.icon = icon
        self.appURL = appURL
    }
}

/// Menu item for common directories
struct CommonDirMenuItem: Codable {
    let id: String
    let name: String
    let icon: String
    let url: String?  // 文件夹路径，用于获取文件夹图标

    init(id: String, name: String, icon: String, url: String? = nil) {
        self.id = id
        self.name = name
        self.icon = icon
        self.url = url
    }
}
