//
//  widget.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Combine
import SwiftUI

public enum widget_t: String, CaseIterable {
    case lineChart = "line_chart"
    case mini
    case pieChart = "pie_chart"
    case memory
    case networkChart = "network_chart"
    case speed
    case barChart = "bar_chart"
    case stack = "sensors"
    case label
    case tachometer
    case text
    case icon

    public func name() -> String {
        switch self {
        case .lineChart: return localizedString("Line chart widget")
        case .pieChart: return localizedString("Ring chart")
        case .memory: return localizedString("Memory widget")
        case .mini: return localizedString("Mini widget")
        case .networkChart: return localizedString("Network chart widget")
        case .speed: return localizedString("Speed widget")
        case .barChart: return localizedString("Bar chart widget")
        case .stack: return localizedString("Stack widget")
        case .label: return localizedString("Label widget")
        case .tachometer: return localizedString("Tachometer widget")
        case .text: return localizedString("Text widget")
        case .icon: return localizedString("Icon widget")
        }
    }
}

/// Reader callbacks are delivered on the main queue. A single model feeds
/// both the status item and the live thumbnail in Cat's settings.
public class WidgetWrapper: ObservableObject {
    public let type: widget_t
    public let title: String
    let config: NSDictionary
    public let objectWillChange = ObservableObjectPublisher()

    init(_ type: widget_t, title: String, config: NSDictionary = [:]) {
        self.type = type
        self.title = config["Title"] as? String ?? title
        self.config = config
    }

    func key(_ option: String) -> String { "\(title)_\(type.rawValue)_\(option)" }

    func flag(_ option: String, _ fallback: Bool = false) -> Bool {
        Store.shared.bool(key: key(option), defaultValue: fallback)
    }

    func choice(_ option: String, _ fallback: String) -> String {
        Store.shared.string(key: key(option), defaultValue: fallback)
    }

    func toggle(_ option: String, _ fallback: Bool = false, change: ((Bool) -> Void)? = nil) -> Binding<Bool> {
        Binding(get: { self.flag(option, fallback) }, set: { value in
            Store.shared.set(key: self.key(option), value: value)
            change?(value)
            self.redraw()
        })
    }

    func selection(_ option: String, _ fallback: String, change: ((String) -> Void)? = nil) -> Binding<String> {
        Binding(get: { self.choice(option, fallback) }, set: { value in
            Store.shared.set(key: self.key(option), value: value)
            change?(value)
            self.redraw()
        })
    }

    var alignment: HorizontalAlignment {
        switch choice("alignment", "left") {
        case "right": .trailing
        case "center": .center
        default: .leading
        }
    }

    var colors: [SColor] {
        let unsupported = config["Unsupported colors"] as? [String] ?? []
        return SColor.allCases.filter { !unsupported.contains($0.key) && ($0 != .cluster || type == .barChart) }
    }

    func color(_ key: String, value: Double? = nil, pressure: RAMPressure = .normal, inverted: Bool = false) -> Color {
        let color = SColor.fromString(key)
        switch color {
        case .monochrome: return inverted ? Color(nsColor: .textBackgroundColor) : .primary
        case .pressure: return pressure.pressureColor()
        case .utilization: return value?.usageColor() ?? .primary
        case .systemAccent: return .accentColor
        default: return color.color
        }
    }

    public func redraw() { objectWillChange.send() }

    @MainActor func display() -> AnyView { AnyView(EmptyView()) }
    @MainActor func controls() -> AnyView { AnyView(EmptyView()) }
    @MainActor public func settings() -> AnyView { AnyView(WidgetSettings(model: self)) }
}

private struct WidgetSettings: View {
    @ObservedObject var model: WidgetWrapper
    var body: some View { model.controls() }
}

struct WidgetContent: View {
    @ObservedObject var model: WidgetWrapper
    var resized: ((CGSize) -> Void)? = nil
    var body: some View {
        model.display()
            .lineLimit(1)
            .frame(minWidth: 6)
            .frame(height: Constants.Widget.chartHeight)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { resized?($0) }
    }
}

/// Leave clicks and command-drag positioning to the system status button.
private final class StatusHost: NSHostingView<WidgetContent> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

public final class SWidget {
    public let type: widget_t
    public let module: String
    public let item: WidgetWrapper
    public private(set) var menuBarItem: NSStatusItem?
    public var isActive: Bool { self.menuBarItem != nil }

    private let identifier: String
    private var host: StatusHost?

    init(type: widget_t, config: module_c) {
        self.type = type
        self.module = config.name
        // The position belongs to the module. Keep it across style changes and relaunches.
        self.identifier = "\(config.name)_\(config.widget.rawValue)"
        let options = config.widgetConfigs[type.rawValue] ?? [:]
        switch self.type {
        case .lineChart:
            self.item = LineChart(title: self.module, config: options)
        case .pieChart:
            self.item = RingChart(title: self.module, config: options)
        case .memory:
            self.item = MemoryWidget(title: self.module, config: options)
        case .mini:
            self.item = Mini(title: self.module, config: options)
        case .networkChart:
            self.item = NetworkChart(title: self.module, config: options)
        case .speed:
            self.item = SpeedWidget(title: self.module, config: options)
        case .barChart:
            self.item = BarChart(title: self.module, config: options)
        case .stack:
            self.item = StackWidget(title: self.module, config: options)
        case .label:
            self.item = LabelWidget(title: self.module, config: options)
        case .tachometer:
            self.item = Tachometer(title: self.module)
        case .text:
            self.item = TextWidget(title: self.module)
        case .icon:
            self.item = IconWidget(title: self.module, config: options, symbol: config.symbol)
        }
    }

    private func detach() {
        host?.removeFromSuperview()
        host = nil
        menuBarItem = nil
    }

    // A fixed-size SwiftUI view reports its natural width even when the
    // previous reading occupied less space. Resize only on width changes.
    private func resize(_ size: CGSize) {
        guard let host, let statusItem = menuBarItem, let button = statusItem.button else { return }
        let width = ceil(size.width)
        guard width > 0 else { return }
        if statusItem.length != width { statusItem.length = width }
        host.frame = CGRect(x: 0, y: (button.bounds.height - size.height) / 2, width: width, height: size.height)
    }

    func enable(reusing previous: SWidget? = nil) {
        guard self.menuBarItem == nil else { return }
        let statusItem: NSStatusItem
        if let previous, let existing = previous.menuBarItem {
            previous.detach()
            statusItem = existing
        } else {
            restoreNSStatusItemPosition(id: self.identifier)
            statusItem = NSStatusBar.system.statusItem(withLength: Constants.Widget.width)
            statusItem.autosaveName = self.identifier
        }
        self.menuBarItem = statusItem
        if let button = statusItem.button {
            let host = StatusHost(rootView: WidgetContent(model: item, resized: { [weak self] in
                self?.resize($0)
            }))
            host.autoresizingMask = [.minYMargin, .maxYMargin]
            self.host = host
            button.addSubview(host)
            resize(host.fittingSize)
        }
        statusItem.button?.toolTip = "\(localizedString(self.module)): \(self.type.name())"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(self.togglePopup)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem.isVisible = true
    }

    func disable() {
        guard let statusItem = self.menuBarItem else { return }
        saveNSStatusItemPosition(id: self.identifier)
        detach()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    @objc private func togglePopup() {
        if let item = self.menuBarItem, let window = item.button?.window {
            NotificationCenter.default.post(name: .togglePopup, object: nil, userInfo: [
                "module": self.module,
                "widget": self.type,
                "origin": window.frame.origin,
                "center": window.frame.width/2
            ])
        }
    }
}

private struct MenuBarPreview: View {
    let menu: MenuBar
    var body: some View { WidgetContent(model: menu.selected.item) }
}

@Observable
public final class MenuBar {
    @MainActor public var preview: AnyView { AnyView(MenuBarPreview(menu: self)) }
    public let widgets: [SWidget]
    public var activeWidgets: [SWidget] { self.widgets.filter { $0.isActive } }
    public var onWidgetChange: (() -> Void)?
    @ObservationIgnored private var previewingStyles = false

    // Only the open style picker needs readings for all the alternatives.
    // History widgets receive samples separately so switching never adds a data point.
    public var displayedWidgets: [SWidget] { previewingStyles ? widgets : activeWidgets }

    public func setStylePreviewsVisible(_ visible: Bool) {
        guard visible != previewingStyles else { return }
        previewingStyles = visible
        if visible { onWidgetChange?() }
    }

    private(set) var selected: SWidget

    init(config: module_c) {
        let primary = SWidget(type: config.widget, config: config)
        let alternatives = widget_t.allCases.filter {
            $0 != config.widget && config.widgetConfigs[$0.rawValue] != nil
        }.sorted {
            (config.widgetConfigs[$0.rawValue]?["Order"] as? Int ?? 0) <
            (config.widgetConfigs[$1.rawValue]?["Order"] as? Int ?? 0)
        }
        self.widgets = [primary] + alternatives.map { SWidget(type: $0, config: config) }
        let saved = Store.shared.string(key: "\(config.name)_widget", defaultValue: config.widget.rawValue)
        self.selected = self.widgets.first { $0.type.rawValue == saved } ?? primary
    }

    public func select(_ widget: SWidget) {
        guard widget !== self.selected, self.widgets.contains(where: { $0 === widget }) else { return }
        if self.selected.isActive { widget.enable(reusing: self.selected) }
        self.selected = widget
        Store.shared.set(key: "\(widget.module)_widget", value: widget.type.rawValue)
        self.onWidgetChange?()
    }

    func enable() { self.selected.enable() }
    func disable() { self.selected.disable() }
}
