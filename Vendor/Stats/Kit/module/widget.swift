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

public enum widget_t: String, CaseIterable {
    case lineChart = "line_chart"
    case mini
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

    // Readers finish on separate queues. Let AppKit commit their status
    // items together without delaying the samples or popup callbacks.
    private static let pendingRedraws = NSHashTable<WidgetWrapper>.weakObjects()

    public func redraw() {
        let pending = WidgetWrapper.pendingRedraws
        let schedule = pending.count == 0
        pending.add(self)
        guard schedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(80)) {
            let widgets = pending.allObjects
            pending.removeAllObjects()
            for widget in widgets { widget.needsDisplay = true }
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

/// AppKit can update the same status item several times per sample, including
/// snapshots for menu bars with different appearances. Keep only this reading.
public class BitmapWidget: WidgetWrapper {
    private struct Frame: Hashable {
        let appearance: NSAppearance.Name
        let size: CGSize
        let scale: CGFloat
    }
    private var images: [Frame: CGImage] = [:]

    override public init(_ type: widget_t, title: String, frame: NSRect) {
        super.init(type, title: title, frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        NotificationCenter.default.addObserver(self, selector: #selector(systemColorsChanged(_:)),
                                               name: NSColor.systemColorsDidChangeNotification, object: nil)
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var wantsUpdateLayer: Bool { true }

    public override func redraw() {
        images.removeAll(keepingCapacity: true)
        super.redraw()
    }

    @objc private func systemColorsChanged(_ notification: Notification) {
        invalidateImage()
    }

    func invalidateImage() {
        images.removeAll(keepingCapacity: true)
        needsDisplay = true
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let resized = frame.size != newSize
        super.setFrameSize(newSize)
        if resized { invalidateImage() }
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        invalidateImage()
    }

    public override func updateLayer() {
        guard let layer, !bounds.isEmpty else { return }
        let scale = window?.backingScaleFactor ?? layer.contentsScale
        let key = Frame(appearance: effectiveAppearance.name, size: bounds.size, scale: scale)
        if let image = images[key] {
            if (layer.contents as AnyObject?) !== image { layer.contents = image }
            return
        }
        let colorSpace = window?.colorSpace?.cgColorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: Int(ceil(bounds.width * scale)),
                                      height: Int(ceil(bounds.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        effectiveAppearance.performAsCurrentDrawingAppearance { drawWidget() }
        NSGraphicsContext.restoreGraphicsState()
        let image = context.makeImage()
        images[key] = image
        layer.contents = image
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawWidget()
    }

    func drawWidget() {}
}


public final class SWidget {
    public let type: widget_t
    public let module: String
    public let item: WidgetWrapper
    public private(set) var menuBarItem: NSStatusItem?
    public var isActive: Bool { self.menuBarItem != nil }

    private let identifier: String

    init(type: widget_t, config: module_c) {
        self.type = type
        self.module = config.name
        // The position belongs to the module. Keep it across style changes and relaunches.
        self.identifier = "\(config.name)_\(config.widget.rawValue)"
        let options = config.widgetConfigs[type.rawValue] ?? [:]
        switch self.type {
        case .lineChart:
            self.item = LineChart(title: self.module, config: options)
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
            self.item = Label(title: self.module, config: options)
        case .tachometer:
            self.item = Tachometer(title: self.module)
        case .text:
            self.item = TextWidget(title: self.module)
        case .icon:
            self.item = IconWidget(title: self.module, config: options, icon: config.icon)
        }
        self.item.identifier = NSUserInterfaceItemIdentifier(self.type.rawValue)
        self.item.widthHandler = { [weak self] in
            guard let self, let statusItem = self.menuBarItem, statusItem.length != self.item.frame.width else { return }
            statusItem.length = self.item.frame.width
        }
    }

    func enable(reusing previous: SWidget? = nil) {
        guard self.menuBarItem == nil else { return }
        let statusItem: NSStatusItem
        if let previous, let existing = previous.menuBarItem {
            previous.item.removeFromSuperview()
            previous.menuBarItem = nil
            statusItem = existing
            statusItem.length = self.item.frame.width
        } else {
            restoreNSStatusItemPosition(id: self.identifier)
            statusItem = NSStatusBar.system.statusItem(withLength: self.item.frame.width)
            statusItem.autosaveName = self.identifier
        }
        self.menuBarItem = statusItem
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
    public var onWidgetChange: (() -> Void)?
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

    func select(_ widget: SWidget) {
        guard widget !== self.selected, self.widgets.contains(where: { $0 === widget }) else { return }
        if self.selected.isActive { widget.enable(reusing: self.selected) }
        self.selected = widget
        Store.shared.set(key: "\(widget.module)_widget", value: widget.type.rawValue)
        self.onWidgetChange?()
    }

    func enable() { self.selected.enable() }
    func disable() { self.selected.disable() }
}
