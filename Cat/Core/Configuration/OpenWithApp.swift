import AppKit
import Foundation

struct OpenWithApp: @MainActor RCBase {
    var id: String

    init(id: String = UUID().uuidString, appURL url: URL) {
        self.id = id
        self.url = url
        itemName = url.deletingPathExtension().lastPathComponent
    }

    var url: URL
    var itemName: String
    var inheritFromGlobalArguments = true
    var inheritFromGlobalEnvironment = true
    var arguments: [String] = []
    var environment: [String: String] = [:]
    /// 是否以新实例（新窗口）打开（对应 NSWorkspace.OpenConfiguration.createsNewApplicationInstance）
    var opensNewInstance = false
    /// 是否在 Finder 自定义工具栏菜单中显示
    var showInToolbar = true
    /// 是否在右键菜单中显示
    var showInContextMenu = true
    /// 选中文件交给该应用时是否改为打开所在目录（终端类行为）
    /// `nil` = 未手动设置，运行时按预设终端分类（AppPresets.terminalBundleIDs）兜底
    var opensContainingDir: Bool? = nil

    nonisolated var appName: String {
        FileManager.default.displayName(atPath: url.path)
    }

    nonisolated var name: String {
        itemName.isEmpty ? appName : itemName
    }
}

@MainActor
extension OpenWithApp {
    init?(bundleIdentifier identifier: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else {
            return nil
        }
        self.init(appURL: url)
    }

    static var vscode: OpenWithApp? {
        // 尝试多个 VS Code 变体的 bundle identifier
        let identifiers = [
            "com.microsoft.VSCode",
            "com.microsoft.VSCodeInsiders",
        ]
        if let id = identifiers.first(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            return OpenWithApp(appURL: url)
        }
        // 回退：搜索常见路径
        let commonPaths = [
            "/Applications/Visual Studio Code.app",
            "/Applications/Visual Studio Code - Insiders.app",
            NSHomeDirectory() + "/Applications/Visual Studio Code.app",
        ]
        for path in commonPaths {
            if FileManager.default.fileExists(atPath: path) {
                return OpenWithApp(appURL: URL(fileURLWithPath: path))
            }
        }
        return nil
    }
    static let terminal = OpenWithApp(bundleIdentifier: "com.apple.Terminal")
    static var defaultApps: [OpenWithApp] {
        [
            .terminal,
            vscode,
        ].compactMap { $0 }
    }
}
