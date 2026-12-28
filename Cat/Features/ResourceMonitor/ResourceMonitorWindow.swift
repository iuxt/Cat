import AppKit
import Kit

/// The popup's ⌘ button opens the full Stats preview. Its gear routes to
/// the same preferences as the corresponding category in Cat Settings.
@MainActor
final class ResourceMonitorWindow: NSWindow, NSToolbarDelegate, NSWindowDelegate {
    private weak var monitors: ResourceMonitorService?
    private weak var active: (any ResourceMonitorModule)?
    private(set) var selected: ResourceMonitorKind?

    private let detail = NSView()
    private let enableSwitch = NSSwitch()
    private let settingsButton = NSButton()
    private var buttons: [ResourceMonitorKind: NSButton] = [:]
    private static let modeID = NSToolbarItem.Identifier("Cat.Monitor.Preview")
    private static let enabledID = NSToolbarItem.Identifier("Cat.Monitor.Enabled")

    init(monitors: ResourceMonitorService) {
        self.monitors = monitors
        super.init(contentRect: NSRect(x: 0, y: 0, width: 720, height: 480),
                   styleMask: [.closable, .titled, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isRestorable = false
        delegate = self
        minSize = NSSize(width: 720, height: 438)
        titlebarAppearsTransparent = true

        let split = NSSplitViewController()
        let sidebar = NSViewController()
        sidebar.view = makeSidebar()
        let main = NSViewController()
        main.view = detail
        let leading = NSSplitViewItem(sidebarWithViewController: sidebar)
        leading.canCollapse = false
        leading.minimumThickness = 180
        leading.maximumThickness = 180
        let content = NSSplitViewItem(viewController: main)
        content.minimumThickness = Kit.Constants.Settings.width
        split.addSplitViewItem(leading)
        split.addSplitViewItem(content)
        contentViewController = split

        let bar = NSToolbar(identifier: "Cat.Monitor.Toolbar")
        bar.delegate = self
        toolbar = bar
        enableSwitch.controlSize = .small
        enableSwitch.target = self
        enableSwitch.action = #selector(toggleModule)
        enableSwitch.setAccessibilityLabel(localizedString("Toggle the module"))
        settingsButton.isBordered = false
        settingsButton.bezelStyle = .regularSquare
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.target = self
        settingsButton.action = #selector(openSettings)
        settingsButton.image = iconFromSymbol(name: "gear", scale: .large)
        settingsButton.toolTip = AppLocalization.localized("Open in Cat Settings")
        settingsButton.setAccessibilityLabel(settingsButton.toolTip)
        settingsButton.widthAnchor.constraint(equalToConstant: 32).isActive = true
        center()
        setFrameAutosaveName("Cat.Monitor.WindowFrame")
    }

    private func makeSidebar() -> NSView {
        let sidebar = NSView(frame: NSRect(x: 0, y: 0, width: 180, height: 480))
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .width
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        sidebar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: sidebar.safeAreaLayoutGuide.topAnchor, constant: 10)
        ])
        for kind in [ResourceMonitorKind.cpu, .memory, .disk, .network] {
            let icon = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil) ?? NSImage()
            let button = NSButton(title: localizedString(kind.rawValue), image: icon, target: self, action: #selector(selectModule))
            button.imagePosition = .imageLeading
            button.alignment = .left
            button.isBordered = false
            button.bezelStyle = .regularSquare
            button.wantsLayer = true
            button.layer?.cornerRadius = 5
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            stack.addArrangedSubview(button)
            button.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            buttons[kind] = button
        }
        return sidebar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.modeID, Self.enabledID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == Self.modeID || id == Self.enabledID else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.view = id == Self.modeID ? settingsButton : enableSwitch
        item.isBordered = false
        return item
    }

    func open(_ kind: ResourceMonitorKind) {
        if isMiniaturized { deminiaturize(nil) }
        show(kind)
        NSApp.activate()
        makeKeyAndOrderFront(nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Cat is a menu bar app and does not install the usual Window menu.
        if event.type == .keyDown, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            switch event.charactersIgnoringModifiers {
            case "w", "q": close(); return true
            case "m": miniaturize(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    @objc private func selectModule(_ sender: NSButton) {
        guard let kind = buttons.first(where: { $0.value === sender })?.key, kind != selected else { return }
        show(kind)
    }

    @objc func openSettings() {
        guard let selected else { return }
        close()
        monitors?.requestSettings(for: selected)
    }

    @objc private func toggleModule(_ sender: NSControl) {
        guard let selected else { return }
        monitors?.setEnabled(sender === enableSwitch ? enableSwitch.state == .on : true, for: selected)
    }

    func updateEnabledState(for kind: ResourceMonitorKind) {
        if (isVisible || isMiniaturized), selected == kind { show(kind) }
    }

    private func detach() {
        active?.setPreviewVisible(false)
        active = nil
        detail.subviews.forEach { $0.removeFromSuperview() }
    }

    private func show(_ kind: ResourceMonitorKind) {
        detach()
        selected = kind
        title = localizedString(kind.rawValue)
        for (key, button) in buttons {
            let current = key == kind
            button.layer?.backgroundColor = current ? NSColor.selectedContentBackgroundColor.cgColor : nil
            button.contentTintColor = current ? .white : .labelColor
            button.setAccessibilitySelected(current)
        }

        active = monitors?.module(for: kind)
        enableSwitch.state = active == nil ? .off : .on
        settingsButton.isHidden = active == nil

        guard let active else {
            let enable = NSButton(title: localizedString("Enable"), target: self, action: #selector(toggleModule))
            enable.translatesAutoresizingMaskIntoConstraints = false
            detail.addSubview(enable)
            NSLayoutConstraint.activate([
                enable.centerXAnchor.constraint(equalTo: detail.centerXAnchor),
                enable.centerYAnchor.constraint(equalTo: detail.centerYAnchor)
            ])
            return
        }

        let margin = Kit.Constants.Settings.margin
        let page = ScrollableStackView()
        page.stackView.edgeInsets = NSEdgeInsets(top: 0, left: margin, bottom: margin, right: margin)
        let preview = active.previewView
        page.stackView.addArrangedSubview(preview)
        preview.widthAnchor.constraint(equalTo: page.stackView.widthAnchor, constant: -2 * margin).isActive = true
        page.translatesAutoresizingMaskIntoConstraints = false
        detail.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            page.topAnchor.constraint(equalTo: detail.topAnchor, constant: Kit.Constants.Popup.headerHeight * 1.4),
            page.bottomAnchor.constraint(equalTo: detail.bottomAnchor)
        ])
        if !isMiniaturized { active.setPreviewVisible(true) }
    }

    func windowWillClose(_ notification: Notification) {
        detach()
        selected = nil
    }

    func windowDidMiniaturize(_ notification: Notification) {
        active?.setPreviewVisible(false)
    }

    func windowDidDeminiaturize(_ notification: Notification) {
        active?.setPreviewVisible(true)
    }
}
