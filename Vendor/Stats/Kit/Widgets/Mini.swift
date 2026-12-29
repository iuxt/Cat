//
//  Mini.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class Mini: WidgetWrapper {
    private var labelState: Bool = true
    private var colorState: SColor = .monochrome
    private var alignmentState: String = "left"

    private var colors: [SColor] = SColor.allCases.filter { $0 != .cluster }

    private var _value: Double?
    private var _text: String?
    private var _label: String?
    private var _pressureLevel: RAMPressure = .normal

    private var width: CGFloat {
        (self.labelState ? 31 : 36) + (2*Constants.Widget.margin.x)
    }

    private var alignment: NSTextAlignment {
        if let alignmentPair = Alignments.first(where: { $0.key == self.alignmentState }) {
            return alignmentPair.additional as? NSTextAlignment ?? .left
        }
        return .left
    }

    public init(title: String, config: NSDictionary) {
        let widgetTitle = config["Title"] as? String ?? title
        if let unsupportedColors = config["Unsupported colors"] as? [String] {
            self.colors = self.colors.filter { !unsupportedColors.contains($0.key) }
        }
        self.labelState = Store.shared.bool(key: "\(widgetTitle)_\(widget_t.mini.rawValue)_label", defaultValue: self.labelState)

        super.init(.mini, title: widgetTitle, frame: CGRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: (self.labelState ? 31 : 36) + (2*Constants.Widget.margin.x),
            height: Constants.Widget.chartHeight
        ))

        self.colorState = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_color", defaultValue: self.colorState.key))
        self.alignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_alignment", defaultValue: self.alignmentState)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let (value, text, label, pressureLevel) = self.queue.sync {
            (self._value, self._text, self._label, self._pressureLevel)
        }

        let valueSize: CGFloat = self.labelState ? 12 : 14
        var origin: CGPoint = CGPoint(x: Constants.Widget.margin.x, y: (self.bounds.height-valueSize)/2 + Constants.Widget.margin.y)
        let style = NSMutableParagraphStyle()
        style.alignment = self.labelState ? self.alignment : .center

        if self.labelState {
            let style = NSMutableParagraphStyle()
            style.alignment = self.alignment

            let stringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 7, weight: .light),
                NSAttributedString.Key.foregroundColor: self.isDarkMode ? NSColor.white : NSColor.textColor,
                NSAttributedString.Key.paragraphStyle: style
            ]
            let rect = CGRect(x: origin.x, y: 12, width: self.width - (Constants.Widget.margin.x*2), height: 7)
            let str = NSAttributedString.init(string: label ?? self.title, attributes: stringAttributes)
            str.draw(with: rect)

            origin.y = 1
        }

        var color: NSColor = .controlAccentColor
        switch self.colorState {
        case .systemAccent: color = .controlAccentColor
        case .utilization: color = value?.usageColor() ?? .textColor
        case .pressure: color = pressureLevel.pressureColor()
        case .monochrome: color = (self.isDarkMode ? NSColor.white : NSColor.black)
        default: color = self.colorState.additional as? NSColor ?? .controlAccentColor
        }

        let stringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: valueSize, weight: .regular),
            NSAttributedString.Key.foregroundColor: color,
            NSAttributedString.Key.paragraphStyle: style
        ]
        // Round after scaling so a utilization of 0.29 is displayed as 29%.
        // Sensors may supply preformatted text with fractional readings and units.
        let display = text ?? value.flatMap { Int(exactly: ($0 * 100).rounded()) }.map { "\($0)%" } ?? "—"
        let str = NSAttributedString(string: display, attributes: stringAttributes)
        let width = max(self.width, ceil(str.size().width) + (Constants.Widget.margin.x * 2))
        let rect = CGRect(x: origin.x, y: origin.y, width: width - (Constants.Widget.margin.x*2), height: valueSize+1)
        str.draw(with: rect)

        self.setWidth(width)
    }

    public func setValue(_ newValue: Double?, text: String? = nil) {
        let value = newValue?.isFinite == true ? newValue : nil
        // A sensor can provide text (e.g. RPM) without a known utilization.
        let updated = self.queue.sync { () -> Bool in
            guard self._value != value || self._text != text else { return false }
            self._value = value
            self._text = text
            return true
        }
        if updated { self.redraw() }
    }

    public func setTitle(_ title: String?) {
        let updated = self.queue.sync { () -> Bool in
            guard self._label != title else { return false }
            self._label = title
            return true
        }
        if updated { self.redraw() }
    }

    public func setPressure(_ newPressureLevel: RAMPressure) {
        let updated = self.queue.sync { () -> Bool in
            guard self._pressureLevel != newPressureLevel else { return false }
            self._pressureLevel = newPressureLevel
            return true
        }
        guard updated else { return }
        DispatchQueue.main.async(execute: {
            self.needsDisplay = true
        })
    }

    // MARK: - Settings

    private weak var displaySection: PreferencesSection?

    public override func settings() -> NSView {
        let view = SettingsContainerView()

        let display = PreferencesSection(group: self.title == "RAM" ? "Memory percentage" : "Mini widget", [
            PreferencesRow(localizedString(self.title == "RAM" ? "Show RAM label" : "Label"), component: self.switchView(
                action: #selector(self.toggleLabel),
                state: self.labelState
            )),
            PreferencesRow(localizedString("Value color"), component: self.colorSelectView(
                action: #selector(self.toggleColor),
                items: self.colors,
                selected: self.colorState.key
            )),
            PreferencesRow(localizedString("Alignment"), component: self.selectView(
                action: #selector(self.toggleAlignment),
                items: Alignments,
                selected: self.alignmentState
            ))
        ])
        view.addArrangedSubview(display)
        self.displaySection = display
        display.setRowVisibility(2, newState: self.labelState)

        return view
    }

    @objc private func toggleColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.colorState = SColor.fromString(key, defaultValue: self.colorState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_color", value: self.colorState.key)
        self.display()
    }

    @objc private func toggleLabel(_ sender: NSControl) {
        self.labelState = controlState(sender)
        self.displaySection?.setRowVisibility(2, newState: self.labelState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_label", value: self.labelState)
        self.display()
    }

    @objc private func toggleAlignment(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.alignmentState = newAlignment.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_alignment", value: key)
        self.display()
    }
}
