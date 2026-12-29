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
                WidgetStylePicker(menuBar: menuBar)
            }
            moduleSettings.widgetSettings(for: widget.type)
            widget.item.settings().id(widget.type)
        }
    }
}

public extension EnvironmentValues {
    @Entry var monitorStylePreviewsVisible = true
}

private struct WidgetStylePicker: View {
    let menuBar: MenuBar
    @State private var widths: [widget_t: Int] = [:]

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                Text(localizedString("Menu bar display")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let width = widths[menuBar.selected.type] {
                    Text(localizedString("Icon width: %0 pt", String(width)))
                        .monospacedDigit().foregroundStyle(.secondary).font(.callout)
                }
            }
            let columns = min(5, menuBar.widgets.count)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 8) {
                ForEach(menuBar.widgets, id: \.type) { widget in
                    let selected = menuBar.selected === widget
                    Button { menuBar.select(widget) } label: {
                        WidgetStyleCard(widget: widget, selected: selected, width: widths[widget.type]) {
                            widths[widget.type] = Int(ceil($0.width))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(widget.displayName)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(widget.displayName)
                }
            }
        }
    }
}

private extension SWidget {
    var displayName: String {
        switch (module, type) {
        case ("Disk", .networkChart): localizedString("Read/write chart")
        case ("Disk", .speed): localizedString("Read/write speeds")
        case ("Sensors", .barChart): localizedString("Fan speed")
        case ("Sensors", .mini): localizedString("Sensor reading")
        case (_, .mini): localizedString("Percentage")
        default: type.name()
        }
    }
}

private struct WidgetStyleCard: View {
    @Environment(\.monitorStylePreviewsVisible) private var visible
    let widget: SWidget
    let selected: Bool
    let width: Int?
    let measured: (CGSize) -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        VStack(spacing: 6) {
            GeometryReader { area in
                if visible {
                    // Keep menu bar text and symbols at native resolution. Only
                    // shrink wide widgets, such as a multi-column sensor stack.
                    let scale = min(1, area.size.width / CGFloat(max(1, width ?? 1)))
                    WidgetContent(model: widget.item, resized: measured)
                        .scaleEffect(scale)
                        .frame(width: area.size.width, height: area.size.height)
                }
            }
            .frame(height: 24)
            .padding(.horizontal, 16)
            Text(widget.displayName)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(selected ? Color.accentColor : .primary)
                .font(.callout).lineLimit(2).multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .padding(.top, 12)
        .background(.background, in: shape)
        .overlay(shape.fill(Color.accentColor.opacity(selected ? 0.08 : 0)))
        .overlay {
            shape.strokeBorder(selected ? Color.accentColor : .secondary.opacity(0.22), lineWidth: selected ? 2 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if selected {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                    .background(.background, in: Circle()).padding(6)
            }
        }
        .clipShape(shape)
        .contentShape(shape)
    }
}
