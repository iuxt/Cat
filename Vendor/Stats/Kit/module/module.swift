//
//  module.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 09/04/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa


public struct module_c {
    public let name: String
    let icon: NSImage?
    let widget: widget_t
    let widgetConfigs: [String: NSDictionary]

    init(module: ModuleType, bundle: Bundle) {
        self.name = module.stringValue
        switch module {
        case .CPU: self.widget = .lineChart
        case .RAM, .GPU, .sensors: self.widget = .mini
        case .disk: self.widget = .networkChart
        case .network: self.widget = .speed
        }
        let config = bundle.url(forResource: "config", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0) }
        self.icon = ["Symbol", "AlternativeSymbol"].compactMap { key -> NSImage? in
            guard let symbol = config?[key] as? String else { return nil }
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }.first
        self.widgetConfigs = config?["Widgets"] as? [String: NSDictionary] ?? [:]
    }
}

open class Module {
    public let config: module_c
    public let moduleType: ModuleType
    public var name: String { self.config.name }
    public private(set) var available = false
    public private(set) var enabled = false
    public let menuBar: MenuBar
    public private(set) var window: Window?
    public var popupKeyboardShortcut: [UInt16] { self.popupView.keyboardShortcut }

    private let settingsView: Settings_v
    private let popupView: Popup_p
    public let preview: PreviewWrapper
    private var popupVisible = false
    private var popup: PopupWindow?
    private var readers: [Reader_p] = []

    public init(moduleType: ModuleType, popup: Popup_p, settings: Settings_v, preview: PreviewWrapper) {
        self.moduleType = moduleType
        self.preview = preview
        self.config = module_c(module: moduleType, bundle: Bundle(for: type(of: self)))
        self.settingsView = settings
        self.popupView = popup
        self.menuBar = MenuBar(config: self.config)
        self.available = self.isAvailable()
        NotificationCenter.default.addObserver(self, selector: #selector(self.listenForPopupToggle), name: .togglePopup, object: nil)
    }

    deinit {
        if self.enabled { PopupHotKeys.shared.remove(self) }
        NotificationCenter.default.removeObserver(self)
    }

    public func ensureSettingsWindow() -> Window? {
        guard self.available else { return nil }
        if let window = self.window { return window }
        let window = Window(menuBar: self.menuBar, moduleSettings: self.settingsView, popupSettings: self.popupView)
        self.window = window
        return window
    }

    /// The module and its readings outlive the host's settings window.
    /// Rebuild only the visited controls when the user opens it again.
    public func releaseSettingsWindow() {
        guard window != nil else { return }
        window = nil
        settingsView.subviews.forEach { $0.removeFromSuperview() }
    }

    public func terminate() {
        self.disable()
        self.willTerminate()
        self.readers.forEach { $0.terminate() }
    }

    open func willTerminate() {}

    public func enable() {
        guard self.available, !self.enabled else { return }
        self.enabled = true
        self.menuBar.enable()
        PopupHotKeys.shared.add(self)
        for reader in self.readers {
            reader.initStoreValues(title: self.name)
            if !reader.popup { reader.start() }
        }
    }

    public func disable() {
        guard self.enabled else { return }
        self.enabled = false
        PopupHotKeys.shared.remove(self)
        self.popup?.setIsVisible(false)
        self.popupVisible = false
        self.preview.setVisible(false)
        for reader in self.readers {
            reader.stop()
        }
        self.menuBar.disable()
    }

    public func setReaders(_ list: [Reader_p?]) {
        self.readers = list.compactMap { $0 }
    }

    open func isAvailable() -> Bool { true }

    public func setPreviewVisible(_ visible: Bool) {
        self.preview.setVisible(visible && self.enabled)
        self.updateDetailReaders()
    }

    private func popupVisibilityCallback(_ visible: Bool) {
        self.popupVisible = visible
        self.updateDetailReaders()
    }

    // A pinned popup and a module preview can be visible simultaneously.
    private func updateDetailReaders() {
        guard self.enabled else { return }
        for reader in self.readers where reader.popup {
            if self.popupVisible || self.preview.contentLoaded {
                reader.start()
            } else {
                reader.stop()
            }
        }
    }

    @objc private func listenForPopupToggle(_ notification: Notification) {
        guard self.enabled, let name = notification.userInfo?["module"] as? String else { return }
        guard name == self.name else {
            self.popup?.dismissIfUnlocked()
            return
        }
        guard let buttonOrigin = notification.userInfo?["origin"] as? CGPoint,
              let buttonCenter = notification.userInfo?["center"] as? CGFloat else { return }

        if self.popup?.isVisible != true, let view = self.popupView as? PopupWrapper {
            view.prepareForDisplay()
        }
        if self.popup == nil {
            self.popup = PopupWindow(title: self.name, module: self.moduleType, view: self.popupView) { [weak self] visible in
                self?.popupVisibilityCallback(visible)
            }
        }
        guard let popup = self.popup, let contentView = popup.contentView else { return }

        if !popup.isVisible {
            let buttonPoint = NSPoint(x: buttonOrigin.x + buttonCenter, y: buttonOrigin.y)
            let screen = NSScreen.screens.first(where: { $0.frame.contains(buttonPoint) }) ?? NSScreen.main
            popup.prepare(on: screen)
            contentView.invalidateIntrinsicContentSize()
            let size = contentView.intrinsicContentSize
            var x = buttonPoint.x - size.width / 2
            let y = buttonOrigin.y - size.height - 3
            if let screen {
                if x + size.width > screen.frame.maxX { x = screen.frame.maxX - size.width - 3 }
                if x < screen.frame.minX { x = screen.frame.minX + 3 }
            }

            popup.show(at: NSPoint(x: x, y: y))
        } else {
            popup.locked = false
            popup.setIsVisible(false)
        }
    }
}
