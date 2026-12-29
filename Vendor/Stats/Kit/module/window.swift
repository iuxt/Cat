//
//  settings.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 13/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public protocol Settings_v: NSView {
    func load(widgets: [widget_t])
    func widgetSettings(for type: widget_t) -> NSView?
}

public extension Settings_v {
    func widgetSettings(for type: widget_t) -> NSView? { nil }

    func processCountRow(_ count: Int, action: Selector) -> PreferencesRow {
        let options = NumbersOfProcesses.map { number in
            KeyValue_t(key: String(number), value: number == 0 ? "Do not show" : localizedString("%0 processes", String(number)))
        }
        return PreferencesRow(localizedString("Processes to show"), component: self.selectView(
            action: action, items: options, selected: String(count)
        ))
    }
}

// Cat owns the segmented picker and scroll view. Build only the requested
// controls, then retain them so selections and shortcut state survive a switch.
public final class Window {
    private let menuBar: MenuBar
    private let moduleSettings: Settings_v
    private let popupSettings: Popup_p
    private var loadedWidget: widget_t?
    private lazy var widgetPage: NSView = {
        if menuBar.widgets.count > 1 {
            return Self.layout(WidgetSettingsPage(menuBar: menuBar, moduleSettings: moduleSettings))
        }
        return Self.layout(menuBar.selected.item.settings())
    }()
    private lazy var popupPage = popupSettings.settings().map(Self.layout)

    init(menuBar: MenuBar, moduleSettings: Settings_v, popupSettings: Popup_p) {
        self.menuBar = menuBar
        self.moduleSettings = moduleSettings
        self.popupSettings = popupSettings
    }

    @discardableResult
    fileprivate static func layout(_ page: NSView) -> NSView {
        guard let stack = page as? NSStackView else { return page }
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 21
        for section in stack.arrangedSubviews {
            guard !stack.constraints.contains(where: {
                $0.firstItem === section && $0.firstAttribute == .width && $0.secondItem === stack
            }) else { continue }
            section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    /// The positions are stable even when a module has no widget or popup.
    public func content(for index: Int) -> NSView? {
        switch index {
        case 0:
            // Changing display modes can change the module's controls. Rebuild
            // them once on return, even if several modes were tried in between.
            let widget = menuBar.selected.type
            if loadedWidget != widget {
                moduleSettings.load(widgets: [widget])
                Self.layout(moduleSettings)
                loadedWidget = widget
            }
            return moduleSettings
        case 1: return widgetPage
        case 2: return popupPage
        default: return nil
        }
    }
}

// The host retains the page when switching tabs. Keep the picker attached
// while replacing the current widget's controls.
private final class WidgetSettingsPage: SettingsContainerView {
    private let menuBar: MenuBar
    private let moduleSettings: Settings_v

    init(menuBar: MenuBar, moduleSettings: Settings_v) {
        self.menuBar = menuBar
        self.moduleSettings = moduleSettings
        super.init()

        let picker = NSPopUpButton()
        for widget in menuBar.widgets {
            picker.addItem(withTitle: widget.type.name())
            picker.lastItem?.representedObject = widget.type.rawValue
            if widget === menuBar.selected { picker.select(picker.lastItem) }
        }
        picker.target = self
        picker.action = #selector(self.changeWidget)
        self.addArrangedSubview(PreferencesSection(group: "Menu bar", [
            PreferencesRow(localizedString("Display mode"), component: picker)
        ]))
        self.loadControls()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func loadControls() {
        self.arrangedSubviews.dropFirst().forEach { $0.removeFromSuperview() }
        let widget = self.menuBar.selected
        if let settings = widget.item.settings() as? NSStackView {
            Window.layout(settings)
            self.addArrangedSubview(settings)
        }
        if let custom = self.moduleSettings.widgetSettings(for: widget.type) {
            self.addArrangedSubview(custom)
        }
    }

    @objc private func changeWidget(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String,
              let widget = self.menuBar.widgets.first(where: { $0.type.rawValue == key }),
              widget !== self.menuBar.selected else { return }
        self.menuBar.select(widget)
        self.loadControls()
        Window.layout(self)
        self.invalidateIntrinsicContentSize()
    }
}
