import AppKit

extension ActionMenuItem {
    var menuSymbol: String {
        id == RCAction.copyPathID && icon == "doc.on.doc" ? "rectangle.portrait.on.rectangle.portrait" : icon
    }
}

final class FinderMenuIcons: Sendable {
    private enum Key: Hashable {
        case symbol(String, dark: Bool)
        case named(String, dark: Bool)
        case app(String)
        case simpleApp(String, dark: Bool)
        case file(String, fallback: String, dark: Bool)
    }

    private let cache = MenuIconCache<Key>()
    private let fileTypes = FileTypeIconProvider()

    /// Schedule the same requests as the menu, with local symbols ahead of
    /// potentially slow LaunchServices lookups. A change in appearance is a
    /// fresh request, even if the host hasn't sent another configuration.
    func preload(_ config: MenuConfigPayload) {
        let dark = MenuSymbolIcon.isDark
        for action in config.actions { _ = symbol(action.menuSymbol, isDark: dark) }
        if config.actionsCollapsed { _ = symbol("ellipsis.circle", isDark: dark) }
        if config.archivesCollapsed { _ = symbol("archivebox", isDark: dark) }
        if config.appsCollapsed { _ = symbol("arrow.up.forward.app", isDark: dark) }
        if config.showsNewFileSubmenu { _ = symbol("doc.badge.plus", isDark: dark) }
        if config.commonDirsCollapsed { _ = symbol("folder", isDark: dark) }
        for dir in config.commonDirs { _ = loadIcon(named: dir.icon, isDark: dark) }

        let style = RCAppIconStyle(rawValue: config.iconStyle) ?? .original
        if style != .none { _ = symbol("app", isDark: dark) }
        if !config.newFiles.isEmpty { _ = symbol("doc", isDark: dark) }
        for app in config.apps where app.showInContextMenu || app.showInToolbar {
            _ = appIcon(app, style: style, isDark: dark)
        }
        for file in config.newFiles { _ = fileIcon(file, isDark: dark) }
    }

    func symbol(_ name: String, isDark: Bool) -> NSImage? {
        cache.image(for: .symbol(name, dark: isDark)) {
            MenuSymbolIcon.image(named: name, isDark: isDark)
        }
    }

    func loadIcon(named name: String, isDark: Bool) -> NSImage? {
        cache.image(for: .named(name, dark: isDark)) {
            if let icon = NSImage(named: name) { return icon }
            if let icon = MenuSymbolIcon.image(named: name, isDark: isDark) { return icon }
            let fallback = name == "apps.iphone.badge.checkmark" ? "square.grid.2x2" : FileTypeIcon.symbolName(for: name)
            return fallback == name ? nil : MenuSymbolIcon.image(named: fallback, isDark: isDark)
        }
    }

    private func appImage(_ path: String, simple: Bool, isDark: Bool) -> NSImage? {
        let key: Key = simple ? .simpleApp(path, dark: isDark) : .app(path)
        return cache.image(for: key) {
            if simple, let name = AppPresets.symbolName(forAppPath: path),
               let icon = MenuSymbolIcon.image(named: name, isDark: isDark) { return icon }
            let icon = NSWorkspace.shared.icon(forFile: path)
            return icon.size.width > 0 ? icon : nil
        }
    }

    func appIcon(_ app: AppMenuItem, style: RCAppIconStyle, isDark: Bool) -> NSImage? {
        guard style != .none else { return nil }
        if let path = app.appURL {
            return appImage(path, simple: style == .simple, isDark: isDark) ?? symbol(app.icon, isDark: isDark)
        }
        return loadIcon(named: app.icon, isDark: isDark)
    }

    private func fileIcon(_ file: NewFileMenuItem, isDark: Bool) -> NSImage? {
        if let path = file.appURL { return appImage(path, simple: false, isDark: isDark) }
        return cache.image(for: .file(file.ext, fallback: file.icon, dark: isDark)) { [fileTypes] in
            switch fileTypes.source(for: file.ext, fallbackSymbol: file.icon) {
            case .image(let image):
                let copy = image.copy() as? NSImage
                copy?.size = NSSize(width: 18, height: 18)
                return copy
            case .symbol(let name): return MenuSymbolIcon.image(named: name, isDark: isDark)
            }
        }
    }

    func newFileIcon(_ file: NewFileMenuItem, isDark: Bool) -> NSImage? {
        let image = fileIcon(file, isDark: isDark) ?? symbol("doc", isDark: isDark)
        // Never change the size or accessibility label of a shared image.
        let copy = image?.copy() as? NSImage
        copy?.accessibilityDescription = file.name
        return copy
    }
}
