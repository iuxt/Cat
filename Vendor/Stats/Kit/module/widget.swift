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

import Cocoa

public enum widget_t: String {
    case lineChart = "line_chart"
    case mini
    case networkChart = "network_chart"
    case speed

    public func name() -> String {
        switch self {
        case .lineChart: return localizedString("Line chart widget")
        case .mini: return localizedString("Mini widget")
        case .networkChart: return localizedString("Network chart widget")
        case .speed: return localizedString("Speed widget")
        }
    }
}

public protocol widget_p: NSView {
    var widthHandler: (() -> Void)? { get set }
    var onClick: (() -> Void)? { get set }

    func settings() -> NSView
}

open class WidgetWrapper: NSView, widget_p {
    public var type: widget_t
    public var title: String
    public var widthHandler: (() -> Void)? = nil
    public var onClick: (() -> Void)? = nil
    public var shadowSize: CGSize
    internal var queue: DispatchQueue
    var pixelWidth: CGFloat { 1 / (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1) }

    public init(_ type: widget_t, title: String, frame: NSRect) {
        self.type = type
        self.title = title
        self.shadowSize = frame.size
        self.queue = DispatchQueue(label: "eu.exelban.Stats.WidgetWrapper.\(type.rawValue).\(title)")

        super.init(frame: frame)
        self.autoresizingMask = [.minYMargin, .maxYMargin]
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setWidth(_ width: CGFloat) {
        var newWidth = width
        if width == 0 || width == 1 {
            newWidth = self.emptyView()
        }

        guard self.shadowSize.width != newWidth else { return }
        self.shadowSize.width = newWidth

        DispatchQueue.main.async {
            self.setFrameSize(NSSize(width: newWidth, height: self.frame.size.height))
            self.widthHandler?()
        }
    }

    public func emptyView() -> CGFloat {
        let size: CGFloat = 15
        let lineWidth = self.pixelWidth
        let offset = lineWidth / 2
        let width: CGFloat = (Constants.Widget.margin.x*2) + size + (lineWidth*2)

        NSColor.textColor.set()

        var circle = NSBezierPath()
        circle = NSBezierPath(ovalIn: CGRect(x: Constants.Widget.margin.x+offset, y: 1+offset, width: size, height: size))
        circle.stroke()
        circle.lineWidth = lineWidth

        let line = NSBezierPath()
        line.move(to: NSPoint(x: 3, y: 3.5))
        line.line(to: NSPoint(x: 13.5, y: 14))
        line.lineWidth = lineWidth
        line.stroke()

        return width
    }

    public func redraw() {
        DispatchQueue.main.async { [weak self] in
            self?.needsDisplay = true
        }
    }

    open func settings() -> NSView { return NSView() }

    open override func mouseDown(with event: NSEvent) {
        if let f = self.onClick {
            f()
            return
        }
        super.mouseDown(with: event)
    }
}


public final class SWidget {
    public let type: widget_t
    public let module: String
    public let item: WidgetWrapper
    public private(set) var menuBarItem: NSStatusItem?
    public var isActive: Bool { self.menuBarItem != nil }

    private var identifier: String { "\(self.module)_\(self.type.rawValue)" }

    init(config: module_c) {
        self.type = config.widget
        self.module = config.name
        switch self.type {
        case .lineChart:
            self.item = LineChart(title: self.module, config: config.widgetConfig)
        case .mini:
            self.item = Mini(title: self.module, config: config.widgetConfig)
        case .networkChart:
            self.item = NetworkChart(title: self.module, config: config.widgetConfig)
        case .speed:
            self.item = SpeedWidget(title: self.module, config: config.widgetConfig)
        }
        self.item.identifier = NSUserInterfaceItemIdentifier(self.type.rawValue)
        self.item.widthHandler = { [weak self] in
            guard let self, let statusItem = self.menuBarItem, statusItem.length != self.item.frame.width else { return }
            statusItem.length = self.item.frame.width
        }
    }

    func enable() {
        guard self.menuBarItem == nil else { return }
        restoreNSStatusItemPosition(id: self.identifier)
        let statusItem = NSStatusBar.system.statusItem(withLength: self.item.frame.width)
        self.menuBarItem = statusItem
        statusItem.autosaveName = self.identifier
        if let button = statusItem.button {
            self.item.setFrameOrigin(NSPoint(x: 0, y: (button.bounds.height - self.item.frame.height) / 2))
            button.addSubview(self.item)
        }
        statusItem.button?.image = NSImage()
        statusItem.button?.toolTip = "\(localizedString(self.module)): \(self.type.name())"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(self.togglePopup)
        statusItem.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem.isVisible = true
    }

    func disable() {
        guard let statusItem = self.menuBarItem else { return }
        saveNSStatusItemPosition(id: self.identifier)
        self.item.removeFromSuperview()
        NSStatusBar.system.removeStatusItem(statusItem)
        self.menuBarItem = nil
    }

    @objc func togglePopup() {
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

public final class MenuBar {
    public let widgets: [SWidget]
    public var activeWidgets: [SWidget] { self.widgets.filter { $0.isActive } }

    init(config: module_c) {
        self.widgets = [SWidget(config: config)]
    }

    func enable() { self.widgets.forEach { $0.enable() } }
    func disable() { self.widgets.forEach { $0.disable() } }
}
