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
}

public extension Settings_v {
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

    init(widgets: [SWidget], moduleSettings: Settings_v, popupSettings: Popup_p) {
        moduleSettings.load(widgets: widgets.map { $0.type })
        self.pages = [moduleSettings, widgets.first?.item.settings(), popupSettings.settings()]

        for case let stack as NSStackView in self.pages {
            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.alignment = .leading
            stack.distribution = .fill
            stack.spacing = 21
            for section in stack.arrangedSubviews {
                section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
    }

    /// The positions are stable even when a module has no widget or popup.
    public func content(for index: Int) -> NSView? {
        self.pages.indices.contains(index) ? self.pages[index] : nil
    }
}
