//
//  Speed.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class SpeedWidget: BitmapWidget {
    private var icon: String = "dots"
    private var valueState: Bool = true
    private var unitsState: Bool = true
    private var monochromeState: Bool = false
    private var valueColorState: String = "none"
    private var iconColorState: String = "default"
    private var valueAlignmentState: String = "right"
    private var modeState: String = "twoRows"
    private var iconAlignmentState: String = "left"
    private var displayValueState: String = "oi"

    private var inputColorState: SColor = .secondBlue
    private var outputColorState: SColor = .secondRed

    private var symbols: (input: String, output: String) = ("I", "O")
    private var words: (input: String, output: String) = ("Input", "Output")

    // AppKit may draw the same reading several times for different menu bars.
    // Format it once and keep the icon threshold independent of rounding.
    struct Reading: Equatable {
        let number: String
        let unit: String
        let active: Bool

        init(_ value: Int64, base: DataSizeBase, unit: String) {
            let bytes = Int64(clamping: value.magnitude)
            (number, self.unit) = Units(bytes: bytes).getReadableTuple(base: base, unit: unit)
            active = bytes >= 1024
        }

        func text(showUnits: Bool) -> String {
            showUnits ? "\(number) \(unit)" : number
        }
    }
    private lazy var inputValue = Reading(0, base: base, unit: speedUnit)
    private lazy var outputValue = Reading(0, base: base, unit: speedUnit)

    private weak var displaySection: PreferencesSection?
    private weak var valueSection: PreferencesSection?
    private weak var displayModeView: NSPopUpButton?
    private weak var iconView: NSPopUpButton?
    private weak var valueSwitch: NSSwitch?

    private var inputColor: (String) -> NSColor {{ state in
        if state == "none" { return .textColor }
        var color = self.monochromeState ? MonochromeColor.blue : (self.inputColorState.additional as? NSColor ?? NSColor.systemBlue)
        if !self.inputValue.active {
            if state == "transparent" {
                color = .clear
            } else if state == "default" {
                color = .textColor
            }
        }
        return color
    }}
    private var outputColor: (String) -> NSColor {{ state in
        if state == "none" { return .textColor }
        var color = self.monochromeState ? MonochromeColor.red : (self.outputColorState.additional as? NSColor ?? NSColor.red)
        if !self.outputValue.active {
            if state == "transparent" {
                color = .clear
            } else if state == "default" {
                color = .textColor
            }
        }
        return color
    }}

    private var valueAlignment: NSTextAlignment {
        get {
            if let alignmentPair = Alignments.first(where: { $0.key == self.valueAlignmentState }) {
                return alignmentPair.additional as? NSTextAlignment ?? .left
            }
            return .left
        }
    }

    private var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.title)_base", defaultValue: "byte")) ?? .byte
    }
    private var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.title)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }

    public init(title: String, config: NSDictionary) {
        if let symbols = config["Symbols"] as? NSDictionary {
            if let i = symbols["Input"] as? String { self.symbols.input = i }
            if let o = symbols["Output"] as? String { self.symbols.output = o }
        }
        if let icon = config["Icon"] as? String { self.icon = icon }
        if let words = config["Words"] as? NSDictionary {
            if let i = words["Input"] as? String { self.words.input = i }
            if let o = words["Output"] as? String { self.words.output = o }
        }

        super.init(.speed, title: title, frame: CGRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: 55,
            height: Constants.Widget.chartHeight
        ))

        self.valueState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_value", defaultValue: self.valueState)
        self.icon = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_icon", defaultValue: self.icon)
        if self.icon == "none" { self.valueState = true }
        self.unitsState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_units", defaultValue: self.unitsState)
        self.monochromeState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_monochrome", defaultValue: self.monochromeState)
        self.valueColorState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_valueColor", defaultValue: self.valueColorState)
        if self.valueColorState == "0" {
            self.valueColorState = "none"
        }
        self.inputColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_downloadColor", defaultValue: self.inputColorState.key))
        self.outputColorState = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_uploadColor", defaultValue: self.outputColorState.key))
        self.valueAlignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_valueAlignment", defaultValue: self.valueAlignmentState)
        self.modeState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_mode", defaultValue: self.modeState)
        self.iconAlignmentState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_iconAlignment", defaultValue: self.iconAlignmentState)
        self.iconColorState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_iconColor", defaultValue: self.iconColorState)
        self.displayValueState = Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_displayValue", defaultValue: self.displayValueState)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawWidget() {
        var width: CGFloat = 0
        switch self.modeState {
        case "oneRow":
            width = self.drawOneRow()
        case "twoRows":
            width = self.drawTwoRows()
        default:
            width = 0
        }

        self.setWidth(width)
    }

    // MARK: - one row

    private func drawOneRow() -> CGFloat {
        var width: CGFloat = Constants.Widget.margin.x

        if self.displayValueState.first == "i" {
            width = self.drawRowItem(
                initWidth: width,
                symbol: self.symbols.input,
                iconColor: self.inputColor(self.iconColorState),
                value: self.inputValue,
                valueColor: self.inputColor(self.valueColorState)
            )
        } else {
            width = self.drawRowItem(
                initWidth: width,
                symbol: self.symbols.output,
                iconColor: self.outputColor(self.iconColorState),
                value: self.outputValue,
                valueColor: self.outputColor(self.valueColorState)
            )
        }

        if self.displayValueState.count > 1 {
            width += Constants.Widget.spacing*3
            if self.displayValueState.last == "i" {
                width = self.drawRowItem(
                    initWidth: width,
                    symbol: self.symbols.input,
                    iconColor: self.inputColor(self.iconColorState),
                    value: self.inputValue,
                    valueColor: self.inputColor(self.valueColorState)
                )
            } else {
                width = self.drawRowItem(
                    initWidth: width,
                    symbol: self.symbols.output,
                    iconColor: self.outputColor(self.iconColorState),
                    value: self.outputValue,
                    valueColor: self.outputColor(self.valueColorState)
                )
            }
        }

        return width + Constants.Widget.margin.x
    }

    private func drawRowItem(initWidth: CGFloat, symbol: String, iconColor: NSColor, value: Reading, valueColor: NSColor) -> CGFloat {
        var width = initWidth

        if self.iconAlignmentState == "left" {
            switch self.icon {
            case "dots":
                width += self.drawDot(CGPoint(x: width, y: 0), color: iconColor)
            case "arrows":
                width += self.drawArrow(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            case "chars":
                width += self.drawChar(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            default: break
            }
            width += self.valueState && self.icon != "none" ? 2 : 0
        }

        if self.valueState {
            width += self.drawValue(value, offset: CGPoint(x: width, y: 0), color: valueColor)
        }

        if self.iconAlignmentState == "right" {
            if self.valueState {
                width += 2
            }
            switch self.icon {
            case "dots":
                width += self.drawDot(CGPoint(x: width, y: 0), color: iconColor)
            case "arrows":
                width += self.drawArrow(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            case "chars":
                width += self.drawChar(CGPoint(x: width, y: 0), symbol: symbol, color: iconColor)
            default: break
            }
        }

        return width
    }

    private func drawValue(_ value: Reading, offset: CGPoint, color: NSColor) -> CGFloat {
        var rowWidth: CGFloat = self.unitsState ? 58 : 32
        let height: CGFloat = self.frame.height
        let style = NSMutableParagraphStyle()
        style.alignment = self.valueAlignment
        let size: CGFloat = 10

        let inputStringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 11, weight: .regular),
            NSAttributedString.Key.foregroundColor: color,
            NSAttributedString.Key.paragraphStyle: style
        ]

        let value = NSAttributedString.init(
            string: value.text(showUnits: self.unitsState),
            attributes: inputStringAttributes
        )
        if self.speedUnit != NetworkSpeedUnitAuto {
            rowWidth = max(rowWidth, value.size().width.rounded(.up) + (Constants.Widget.margin.x*2))
        }
        let rect = CGRect(x: offset.x, y: (height-size)/2 + offset.y + 1, width: rowWidth - (Constants.Widget.margin.x*2), height: size)
        value.draw(with: rect)

        return rowWidth
    }

    private func drawDot(_ offset: CGPoint, color: NSColor) -> CGFloat {
        var size: CGFloat = 8
        var height: CGFloat = self.frame.height

        if self.modeState == "twoRows" {
            size = 6
            height /= 2
        }

        var circle = NSBezierPath()
        circle = NSBezierPath(ovalIn: CGRect(x: offset.x, y: (height-size)/2 + offset.y, width: size, height: size))
        color.set()
        circle.fill()

        return size
    }

    private func drawArrow(_ offset: CGPoint, symbol: String, color: NSColor) -> CGFloat {
        let height = self.frame.height
        let size = height * 0.8
        let scaleFactor = 1 / self.pixelWidth
        let lineWidth: CGFloat = 1
        let arrowSize: CGFloat = 3 + (scaleFactor/2)
        let x = arrowSize + (lineWidth / 2)
        let y = (height - size)/2

        var start: CGPoint = CGPoint(x: offset.x + x, y: y)
        var end: CGPoint = CGPoint(x: offset.x + x, y: size + y)
        if symbol == "D" || symbol == "R" {
            start = CGPoint(x: offset.x + x, y: size + y)
            end = CGPoint(x: offset.x + x, y: y)
        } else if symbol == "U" || symbol == "W" {
            start = CGPoint(x: offset.x + x, y: y)
            end = CGPoint(x: offset.x + x, y: size + y)
        }

        let arrow = NSBezierPath()
        arrow.addArrow(
            start: start,
            end: end,
            pointerLineLength: arrowSize,
            arrowAngle: CGFloat(Double.pi / 5)
        )

        color.set()
        arrow.lineWidth = lineWidth
        arrow.stroke()
        arrow.close()

        return arrowSize
    }

    private func drawChar(_ offset: CGPoint, symbol: String, color: NSColor) -> CGFloat {
        let rowHeight: CGFloat = self.frame.height
        let height: CGFloat = 10
        let inputAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 12, weight: .regular),
            NSAttributedString.Key.foregroundColor: color,
            NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
        ]
        let rect = CGRect(x: offset.x, y: offset.y + ((rowHeight-height)/2) + 1, width: 10, height: height)
        let str = NSAttributedString.init(string: symbol, attributes: inputAttributes)
        str.draw(with: rect)

        return 10
    }

    // MARK: - two rows

    private func drawTwoRows() -> CGFloat {
        var width: CGFloat = 7
        var x: CGFloat = 7

        if self.iconAlignmentState == "right" {
            x = 0
        }
        if self.icon == "none" {
            x = 0
            width = 0
        }

        if self.valueState {
            var rowWidth: CGFloat = self.unitsState ? 48 : 30
            let rowHeight: CGFloat = self.frame.height / 2
            let style = NSMutableParagraphStyle()
            style.alignment = self.valueAlignment

            let inputStringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .light),
                NSAttributedString.Key.foregroundColor: self.inputColor(self.valueColorState),
                NSAttributedString.Key.paragraphStyle: style
            ]
            let outputStringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .light),
                NSAttributedString.Key.foregroundColor: self.outputColor(self.valueColorState),
                NSAttributedString.Key.paragraphStyle: style
            ]

            let inputY: CGFloat = self.displayValueState == "io" ? rowHeight + 1 : 1
            let outputY: CGFloat = self.displayValueState == "io" ? 1 : rowHeight + 1

            let input = NSAttributedString.init(
                string: self.inputValue.text(showUnits: self.unitsState),
                attributes: inputStringAttributes
            )
            let output = NSAttributedString.init(
                string: self.outputValue.text(showUnits: self.unitsState),
                attributes: outputStringAttributes
            )
            if self.speedUnit != NetworkSpeedUnitAuto {
                rowWidth = max(rowWidth, max(input.size().width, output.size().width).rounded(.up) + (Constants.Widget.margin.x*2))
            }

            var rect = CGRect(x: Constants.Widget.margin.x + x, y: inputY, width: rowWidth - (Constants.Widget.margin.x*2), height: rowHeight)
            input.draw(with: rect)

            rect = CGRect(x: Constants.Widget.margin.x + x, y: outputY, width: rowWidth - (Constants.Widget.margin.x*2), height: rowHeight)
            output.draw(with: rect)

            width += rowWidth
        }

        switch self.icon {
        case "dots":
            self.drawDots(width)
        case "arrows":
            self.drawArrows(width)
        case "chars":
            self.drawChars(width)
        default: break
        }

        return width
    }

    private func drawDots(_ width: CGFloat) {
        let rowHeight: CGFloat = self.frame.height / 2
        let size: CGFloat = 6
        let y: CGFloat = (rowHeight-size)/2
        let x: CGFloat = self.iconAlignmentState == "left" ? Constants.Widget.margin.x : Constants.Widget.margin.x+(width-6)
        let inputY: CGFloat = self.displayValueState == "io" ? 10.5 : y-0.2
        let outputdY: CGFloat = self.displayValueState == "io" ? y-0.2 : 10.5

        var inputCircle = NSBezierPath()
        inputCircle = NSBezierPath(ovalIn: CGRect(x: x, y: inputY, width: size, height: size))
        self.inputColor(self.iconColorState).set()
        inputCircle.fill()

        var outputCircle = NSBezierPath()
        outputCircle = NSBezierPath(ovalIn: CGRect(x: x, y: outputdY, width: size, height: size))
        self.outputColor(self.iconColorState).set()
        outputCircle.fill()
    }

    private func drawArrows(_ width: CGFloat) {
        let arrowAngle = CGFloat(Double.pi / 5)
        let half = self.frame.size.height / 2
        let scaleFactor = 1 / self.pixelWidth
        let lineWidth: CGFloat = 1
        let arrowSize: CGFloat = 3 + (scaleFactor/2)
        var x = Constants.Widget.margin.x + arrowSize + (lineWidth / 2)
        if self.iconAlignmentState == "right" {
            x += (width-7)
        }

        let inputYStart: CGFloat = self.displayValueState == "io" ? self.frame.size.height : half - Constants.Widget.spacing/2
        let inputYEnd: CGFloat = self.displayValueState == "io" ? (half + Constants.Widget.spacing/2)+1 : 1

        let outputYStart: CGFloat = self.displayValueState == "io" ? 0 : half + Constants.Widget.spacing/2
        let uploadYEnd: CGFloat = self.displayValueState == "io" ? (half - Constants.Widget.spacing/2)-1 : self.frame.size.height-1

        let inputArrow = NSBezierPath()
        inputArrow.addArrow(
            start: CGPoint(x: x, y: inputYStart),
            end: CGPoint(x: x, y: inputYEnd),
            pointerLineLength: arrowSize,
            arrowAngle: arrowAngle
        )

        self.inputColor(self.iconColorState).set()
        inputArrow.lineWidth = lineWidth
        inputArrow.stroke()
        inputArrow.close()

        let outputArrow = NSBezierPath()
        outputArrow.addArrow(
            start: CGPoint(x: x, y: outputYStart),
            end: CGPoint(x: x, y: uploadYEnd),
            pointerLineLength: arrowSize,
            arrowAngle: arrowAngle
        )

        self.outputColor(self.iconColorState).set()
        outputArrow.lineWidth = lineWidth
        outputArrow.stroke()
        outputArrow.close()
    }

    private func drawChars(_ width: CGFloat) {
        let rowHeight: CGFloat = self.frame.height / 2
        let inputY: CGFloat = self.displayValueState == "io" ? rowHeight+1 : 1
        let outputY: CGFloat = self.displayValueState == "io" ? 1 : rowHeight+1
        let x: CGFloat = self.iconAlignmentState == "left" ? Constants.Widget.margin.x : Constants.Widget.margin.x+(width-6)

        let inputAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .regular),
            NSAttributedString.Key.foregroundColor: self.inputColor(self.iconColorState),
            NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
        ]
        var rect = CGRect(x: x, y: inputY, width: 8, height: rowHeight)
        var str = NSAttributedString.init(string: self.symbols.input, attributes: inputAttributes)
        str.draw(with: rect)

        let outputAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 9, weight: .regular),
            NSAttributedString.Key.foregroundColor: self.outputColor(self.iconColorState),
            NSAttributedString.Key.paragraphStyle: NSMutableParagraphStyle()
        ]
        rect = CGRect(x: x, y: outputY, width: 8, height: rowHeight)
        str = NSAttributedString.init(string: self.symbols.output, attributes: outputAttributes)
        str.draw(with: rect)
    }

    // MARK: - settings

    public override func settings() -> NSView {
        let view = SettingsContainerView()

        let icon = self.selectView(action: #selector(self.toggleIcon), items: SpeedPictogram, selected: self.icon)
        self.iconView = icon
        let showSpeed = self.switchView(action: #selector(self.toggleValue), state: self.valueState)
        self.valueSwitch = showSpeed
        let displayMode = self.selectView(
            action: #selector(self.changeDisplayMode),
            items: SpeedWidgetMode,
            selected: self.modeState
        )
        self.displayModeView = displayMode

        let sensorWidgetValue = SpeedWidgetValue.map { v in
            var value = v.value.replacingOccurrences(of: "input", with: localizedString(self.words.input), options: .literal, range: nil)
            value = value.replacingOccurrences(of: "output", with: localizedString(self.words.output), options: .literal, range: nil)
            return KeyValue_t(key: v.key, value: value)
        }

        let display = PreferencesSection(group: "Upload and download speeds", [
            PreferencesRow(localizedString("Display content"), component: self.selectView(
                action: #selector(self.changeDisplayValue),
                items: sensorWidgetValue,
                selected: self.displayValueState
            )),
            PreferencesRow(localizedString("Display mode"), id: "mode", component: displayMode),
            PreferencesRow(localizedString("Pictogram"), component: icon),
            PreferencesRow(localizedString("Icon color"), id: "iconColor", component: self.selectView(
                action: #selector(self.toggleIconColor),
                items: SpeedPictogramColor.filter({ $0.key != "none" }),
                selected: self.iconColorState
            )),
            PreferencesRow(localizedString("Icon position"), id: "iconPosition", component: self.selectView(
                action: #selector(self.toggleIconAlignment),
                items: Alignments.filter({ $0.key != "center" }),
                selected: self.iconAlignmentState
            ))
        ])
        view.addArrangedSubview(display)
        self.displaySection = display

        let value = PreferencesSection(group: "Value", [
            PreferencesRow(localizedString("Show speed"), component: showSpeed),
            PreferencesRow(localizedString("Value color"), id: "valueColor", component: self.selectView(
                action: #selector(self.toggleValueColor), items: SpeedPictogramColor, selected: self.valueColorState
            )),
            PreferencesRow(localizedString("Value alignment"), id: "valueAlignment", component: self.selectView(
                action: #selector(self.toggleValueAlignment), items: Alignments, selected: self.valueAlignmentState
            )),
            PreferencesRow(localizedString("Show units"), id: "units", component: self.switchView(
                action: #selector(self.toggleUnits), state: self.unitsState
            ))
        ])
        view.addArrangedSubview(value)
        self.valueSection = value
        self.updateSettingsVisibility()

        view.addArrangedSubview(PreferencesSection(group: "Colors", [
            PreferencesRow(localizedString("Monochrome accent"), component: self.switchView(
                action: #selector(self.toggleMonochrome),
                state: self.monochromeState
            )),
            PreferencesRow(localizedString("Color of download"), component: self.colorSelectView(
                action: #selector(self.toggleInputColor),
                items: SColor.allColors,
                selected: self.inputColorState.key
            )),
            PreferencesRow(localizedString("Color of upload"), component: self.colorSelectView(
                action: #selector(self.toggleOutputColor),
                items: SColor.allColors,
                selected: self.outputColorState.key
            ))
        ]))

        return view
    }

    private func updateSettingsVisibility() {
        self.displaySection?.setRowVisibility("mode", newState: self.displayValueState.count > 1)
        for row in ["iconColor", "iconPosition"] {
            self.displaySection?.setRowVisibility(row, newState: self.icon != "none")
        }
        for row in ["valueColor", "valueAlignment", "units"] {
            self.valueSection?.setRowVisibility(row, newState: self.valueState)
        }
    }

    @objc private func changeDisplayValue(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.displayValueState = key

        if key.count == 1 {
            if self.modeState != "oneRow" {
                self.modeState = "oneRow"
                Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_mode", value: self.modeState)
            }
            self.displayModeView?.selectItem(at: 0)
        }
        self.updateSettingsVisibility()

        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_displayValue", value: key)
        self.invalidateImage()
    }

    @objc private func changeDisplayMode(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.modeState = key
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_mode", value: key)
        self.invalidateImage()
    }

    @objc private func toggleValue(_ sender: NSControl) {
        self.valueState = controlState(sender)

        // Keep a clickable status item even when the user hides the numbers.
        if !self.valueState && self.icon == "none" {
            self.icon = "dots"
            if let menu = self.iconView, let item = menu.itemArray.first(where: { $0.representedObject as? String == self.icon }) {
                menu.select(item)
            }
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_icon", value: self.icon)
        }
        self.updateSettingsVisibility()
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_value", value: self.valueState)
        self.invalidateImage()
    }

    @objc private func toggleUnits(_ sender: NSControl) {
        self.unitsState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_units", value: self.unitsState)
        self.invalidateImage()
    }

    @objc private func toggleIcon(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.icon = key
        if self.icon == "none" && !self.valueState {
            self.valueState = true
            self.valueSwitch?.state = .on
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_value", value: true)
        }
        self.updateSettingsVisibility()
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_icon", value: key)
        self.invalidateImage()
    }

    @objc private func toggleMonochrome(_ sender: NSControl) {
        self.monochromeState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_monochrome", value: self.monochromeState)
        self.invalidateImage()
    }

    @objc private func toggleValueColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if let newColor = SpeedPictogramColor.first(where: { $0.key == key }) {
            self.valueColorState = newColor.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_valueColor", value: key)
        self.invalidateImage()
    }

    @objc private func toggleOutputColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.outputColorState = SColor.fromString(key, defaultValue: self.outputColorState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_uploadColor", value: self.outputColorState.key)
        self.invalidateImage()
    }
    @objc private func toggleInputColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.inputColorState = SColor.fromString(key, defaultValue: self.inputColorState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_downloadColor", value: self.inputColorState.key)
        self.invalidateImage()
    }

    public func setValue(input: Int64, output: Int64) {
        let base = self.base, unit = self.speedUnit
        let input = Reading(input, base: base, unit: unit)
        let output = Reading(output, base: base, unit: unit)
        guard input != self.inputValue || output != self.outputValue else { return }
        let activityChanged = input.active != self.inputValue.active || output.active != self.outputValue.active
        self.inputValue = input
        self.outputValue = output
        if self.valueState || activityChanged { self.redraw() }
    }

    @objc private func toggleValueAlignment(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.valueAlignmentState = newAlignment.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_valueAlignment", value: key)
        self.invalidateImage()
    }

    @objc private func toggleIconAlignment(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if let newAlignment = Alignments.first(where: { $0.key == key }) {
            self.iconAlignmentState = newAlignment.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_iconAlignment", value: key)
        self.invalidateImage()
    }

    @objc private func toggleIconColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        if let newColor = SpeedPictogramColor.first(where: { $0.key == key }) {
            self.iconColorState = newColor.key
        }
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_iconColor", value: key)
        self.invalidateImage()
    }
}
