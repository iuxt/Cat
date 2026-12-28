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

// Cat owns the segmented picker and scroll view. Keep the native controls alive
// while switching pages so their targets, selections and shortcut state survive.
public final class Window {
    private let pages: [NSView?]

    init(menuBar: MenuBar, moduleSettings: Settings_v, popupSettings: Popup_p) {
        moduleSettings.load(widgets: [menuBar.selected.type])
        let widgets: NSView
        if menuBar.widgets.count > 1 {
            widgets = WidgetSettingsPage(menuBar: menuBar, moduleSettings: moduleSettings)
        } else {
            widgets = menuBar.selected.item.settings()
        }
        self.pages = [moduleSettings, widgets, popupSettings.settings()]

        for case let stack as NSStackView in self.pages { Self.layout(stack) }
    }

    fileprivate static func layout(_ stack: NSStackView) {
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
    }

    /// The positions are stable even when a module has no widget or popup.
    public func content(for index: Int) -> NSView? {
        self.pages.indices.contains(index) ? self.pages[index] : nil
    }
}

// The host retains the page when switching tabs. Keep the picker attached
// while replacing the current widget's controls and updating module options.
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
        self.moduleSettings.load(widgets: [widget.type])
        if let stack = self.moduleSettings as? NSStackView { Window.layout(stack) }
        self.loadControls()
        Window.layout(self)
        self.invalidateIntrinsicContentSize()
    }
}
