//
//  settings.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 13/04/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public protocol Settings_v: AnyObject {
    @MainActor func moduleSettings(for type: widget_t) -> AnyView
    @MainActor func widgetSettings(for type: widget_t) -> AnyView?
    @MainActor func popupSettings() -> AnyView?
}

public extension Settings_v {
    @MainActor func widgetSettings(for type: widget_t) -> AnyView? { nil }
    @MainActor func popupSettings() -> AnyView? { nil }
}

/// The host owns navigation and scrolling. Create only the selected page.
/// Readers, device lists and preferences belong to the module, not its views.
public final class Window {
    private let menuBar: MenuBar
    private let moduleSettings: Settings_v
    private let popupSettings: PreviewWrapper

    init(menuBar: MenuBar, moduleSettings: Settings_v, popupSettings: PreviewWrapper) {
        self.menuBar = menuBar
        self.moduleSettings = moduleSettings
        self.popupSettings = popupSettings
    }

    @MainActor public func content(for index: Int) -> AnyView? {
        switch index {
        case 0: return moduleSettings.moduleSettings(for: menuBar.selected.type)
        case 1: return AnyView(WidgetSettingsPage(menuBar: menuBar, moduleSettings: moduleSettings))
        case 2:
            let controls = moduleSettings.popupSettings()
            let shortcut = popupSettings.keyboardShortcut
            return AnyView(VStack(spacing: 21) {
                MonitorSection("Open popup") {
                    MonitorRow("Keyboard shortcut") {
                        PopupShortcutRecorder(value: shortcut) { [weak popupSettings] in
                            popupSettings?.setKeyboardShortcut($0)
                        }
                    }
                }
                controls
            })
        default: return nil
        }
    }
}

private struct WidgetSettingsPage: View {
    let menuBar: MenuBar
    let moduleSettings: Settings_v

    var body: some View {
        let widget = menuBar.selected
        VStack(spacing: 21) {
            if menuBar.widgets.count > 1 {
                MonitorSection("Menu bar") {
                    MonitorRow("Display mode") {
                        Picker(localizedString("Display mode"), selection: Binding(
                            get: { menuBar.selected.type },
                            set: { type in
                                if let next = menuBar.widgets.first(where: { $0.type == type }) {
                                    menuBar.select(next)
                                }
                            }
                        )) {
                            ForEach(menuBar.widgets, id: \.type) { item in
                                Text(item.type.name()).tag(item.type)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
            }
            widget.item.settings().id(widget.type)
            moduleSettings.widgetSettings(for: widget.type)
        }
    }
}
