import Foundation

// MARK: - 消息类型枚举

/// 主程序发送给 Extension 的消息类型
enum MainToExtensionAction: String, Codable {
    /// 发送完整菜单配置
    case menuConfig = "menu-config"
    case menuTooLarge = "menu-too-large"
    /// 主程序启动通知
    case running = "running"
    /// 主程序退出通知
    case quit = "quit"
    /// 确认已收到点击事件（用于扩展判断主程序是否可通信）
    case actionAck = "action-ack"
}

/// Extension 发送给主程序的消息类型
enum ExtensionToMainAction: String, Codable {
    /// 菜单点击事件
    case click = "click"
    /// 心跳消息
    case heartbeat = "heartbeat"
    /// 请求菜单配置
    case requestConfig = "request-config"
}

// MARK: - 消息载荷

/// 菜单配置消息载荷
struct MenuConfigPayload: Codable {
    /// 菜单版本号，用于防重复和防乱序
    let version: Int
    /// 动作菜单项列表
    let actions: [ActionMenuItem]
    /// 应用菜单项列表
    let apps: [AppMenuItem]
    /// 新建文件菜单项列表
    let newFiles: [NewFileMenuItem]
    /// 常用目录菜单项列表
    let commonDirs: [CommonDirMenuItem]
    /// 是否折叠动作菜单（默认 false）
    let actionsCollapsed: Bool
    let archivesCollapsed: Bool
    /// 是否折叠应用菜单（默认 false）
    let appsCollapsed: Bool
    /// 是否折叠新建文件菜单（默认 true）
    let newFilesCollapsed: Bool
    var showsNewFileSubmenu: Bool { newFilesCollapsed && !newFiles.isEmpty }
    /// 是否折叠常用目录菜单（默认 true）
    let commonDirsCollapsed: Bool
    /// 应用图标样式：0=无图标 1=简单图标（单色 template） 2=原始图标（默认）
    let iconStyle: Int

    init(
        version: Int = 1,
        actions: [ActionMenuItem] = [],
        apps: [AppMenuItem] = [],
        newFiles: [NewFileMenuItem] = [],
        commonDirs: [CommonDirMenuItem] = [],
        actionsCollapsed: Bool = false,
        archivesCollapsed: Bool = false,
        appsCollapsed: Bool = false,
        newFilesCollapsed: Bool = true,
        commonDirsCollapsed: Bool = true,
        iconStyle: Int = RCAppIconStyle.simple.rawValue
    ) {
        self.version = version
        self.actions = actions
        self.apps = apps
        self.newFiles = newFiles
        self.commonDirs = commonDirs
        self.actionsCollapsed = actionsCollapsed
        self.archivesCollapsed = archivesCollapsed
        self.appsCollapsed = appsCollapsed
        self.newFilesCollapsed = newFilesCollapsed
        self.commonDirsCollapsed = commonDirsCollapsed
        self.iconStyle = iconStyle
    }

    private enum CodingKeys: String, CodingKey {
        case version, actions, apps, newFiles, commonDirs
        case actionsCollapsed, archivesCollapsed, appsCollapsed, newFilesCollapsed, commonDirsCollapsed
        case iconStyle
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        actions = try values.decode([ActionMenuItem].self, forKey: .actions)
        apps = try values.decode([AppMenuItem].self, forKey: .apps)
        newFiles = try values.decode([NewFileMenuItem].self, forKey: .newFiles)
        commonDirs = try values.decode([CommonDirMenuItem].self, forKey: .commonDirs)
        actionsCollapsed = try values.decode(Bool.self, forKey: .actionsCollapsed)
        archivesCollapsed = try values.decodeIfPresent(Bool.self, forKey: .archivesCollapsed) ?? false
        appsCollapsed = try values.decode(Bool.self, forKey: .appsCollapsed)
        newFilesCollapsed = try values.decode(Bool.self, forKey: .newFilesCollapsed)
        commonDirsCollapsed = try values.decode(Bool.self, forKey: .commonDirsCollapsed)
        // Payloads produced before icon styles existed used original app icons.
        iconStyle = try values.decodeIfPresent(Int.self, forKey: .iconStyle) ?? RCAppIconStyle.original.rawValue
    }

}

/// 点击事件消息载荷
struct ClickEventPayload: Codable {
    /// 点击的菜单项 ID
    let itemId: String
    /// 菜单项类型
    let itemType: MenuItemType
    /// Native file/directory paths from URL.path, never URL-encoded strings.
    let target: [String]
    /// 触发来源
    let trigger: MenuTrigger
    /// 点击时是否按住 Option。「直接删除」据此跳过确认
    let optionKeyPressed: Bool?
    let destinationID: String?

    init(
        itemId: String,
        itemType: MenuItemType,
        target: [String] = [],
        trigger: MenuTrigger,
        optionKeyPressed: Bool? = nil,
        destinationID: String? = nil
    ) {
        self.itemId = itemId
        self.itemType = itemType
        self.target = target
        self.trigger = trigger
        self.optionKeyPressed = optionKeyPressed
        self.destinationID = destinationID
    }
}

// MARK: - 辅助类型

/// 运行状态消息载荷（用于通知 Extension 主程序运行状态）
struct RunningPayload: Codable {
    /// 监听目录列表
    let directories: [String]

    init(directories: [String] = []) {
        self.directories = directories
    }
}

/// 菜单项类型
enum MenuItemType: String, Codable {
    case action = "action"  // 动作菜单
    case app = "app"  // 应用菜单
    case newFile = "new-file"  // 新建文件
    case commonDir = "common-dir"  // 常用目录
}

/// 触发来源
enum MenuTrigger: String, Codable {
    /// 选中文件/文件夹右键
    case contextualItems = "ctx-items"
    /// 空白处右键
    case contextualContainer = "ctx-container"
    /// 侧边栏右键
    case contextualSidebar = "ctx-sidebar"
    /// 工具栏
    case toolbar = "toolbar"
}

/// 项目类型（文件/文件夹）
enum ItemType: String, Codable {
    case file = "file"
    case folder = "folder"
    case unknown = "unknown"
}
