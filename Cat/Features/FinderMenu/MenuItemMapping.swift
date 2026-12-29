import Foundation

extension RCAction {
    /// Convert RCAction to ActionMenuItem for the extension
    func toActionMenuItem() -> ActionMenuItem {
        return ActionMenuItem(
            id: id,
            name: displayName,
            icon: icon,
            tag: idx
        )
    }
}

extension OpenWithApp {
    /// Convert OpenWithApp to AppMenuItem for the extension
    func toAppMenuItem() -> AppMenuItem {
        return AppMenuItem(
            id: id,
            name: name,
            icon: "app",
            tag: 0,
            appURL: url.path,
            opensNewInstance: opensNewInstance,
            showInToolbar: showInToolbar,
            showInContextMenu: showInContextMenu,
            opensContainingDir: opensContainingDir
        )
    }
}
