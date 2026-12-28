//
//  Chart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 18/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa

public class LineChart: WidgetWrapper {
    private var labelState: Bool = false
    private var boxState: Bool = true
    private var frameState: Bool = false
    private var valueState: Bool = false
    private var valueColorState: Bool = false
    private var gradientFillState: Bool = true
    private var colorState: SColor = .systemAccent
    private var historyCount: Int = 60
    private var scaleState: Scale = .none

    private let history = LineChartData(capacity: 60)
    private lazy var chart = LineChartView(frame: NSRect(
        x: 0,
        y: 0,
        width: 32,
        height: Constants.Widget.chartHeight
    ), animation: false, history: self.history)
    private var colors: [SColor] = SColor.allCases.filter({ $0 != SColor.cluster })
    private var _value: Double?
    private var _pressureLevel: RAMPressure = .normal

    private var historyNumbers: [KeyValue_p] = [
        KeyValue_t(key: "30", value: "30"),
        KeyValue_t(key: "60", value: "60"),
        KeyValue_t(key: "90", value: "90"),
        KeyValue_t(key: "120", value: "120")
    ]
    private var width: CGFloat {
        get {
            switch self.historyCount {
            case 30:
                return 24
            case 60:
                return 32
            case 90:
                return 42
            case 120:
                return 52
            default:
                return 32
            }
        }
    }

    private var boxSettingsView: NSSwitch? = nil
    private var frameSettingsView: NSSwitch? = nil

    public var NSLabelCharts: [NSAttributedString] = []

    public init(title: String, config: NSDictionary) {
        var widgetTitle: String = title
        if let titleFromConfig = config["Title"] as? String {
            widgetTitle = titleFromConfig
        }
        if let box = config["Box"] as? Bool {
            self.boxState = box
        }
        if let value = config["Value"] as? Bool {
            self.valueState = value
        }
        if let unsupportedColors = config["Unsupported colors"] as? [String] {
            self.colors = self.colors.filter{ !unsupportedColors.contains($0.key) }
        }
        if let color = config["Color"] as? String {
            if let defaultColor = self.colors.first(where: { $0.key == color }) {
                self.colorState = defaultColor
            }
        }

        super.init(.lineChart, title: widgetTitle, frame: CGRect(
            x: Constants.Widget.margin.x,
            y: Constants.Widget.margin.y,
            width: 32 + (Constants.Widget.margin.x*2),
            height: Constants.Widget.chartHeight
        ))

        self.labelState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_label", defaultValue: self.labelState)
        self.boxState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_box", defaultValue: self.boxState)
        self.frameState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_frame", defaultValue: self.frameState)
        self.valueState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_value", defaultValue: self.valueState)
        self.valueColorState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_valueColor", defaultValue: self.valueColorState)
        self.gradientFillState = Store.shared.bool(key: "\(self.title)_\(self.type.rawValue)_gradientFill", defaultValue: self.gradientFillState)
        self.colorState = SColor.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_color", defaultValue: self.colorState.key))
        let savedCount = Store.shared.int(key: "\(self.title)_\(self.type.rawValue)_historyCount", defaultValue: self.historyCount)
        if [30, 60, 90, 120].contains(savedCount) { self.historyCount = savedCount }
        self.scaleState = Scale.fromString(Store.shared.string(key: "\(self.title)_\(self.type.rawValue)_scale", defaultValue: self.scaleState.key))

        self.chart.setScale(self.scaleState)
        self.chart.reinit(self.historyCount)
        self.chart.setGradientFill(self.gradientFillState)

        self.updateWidgetSize()

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let stringAttributes = [
            NSAttributedString.Key.font: NSFont.systemFont(ofSize: 7, weight: .regular),
            NSAttributedString.Key.foregroundColor: NSColor.textColor,
            NSAttributedString.Key.paragraphStyle: style
        ]

        for char in String(self.title.prefix(3)).uppercased().reversed() {
            let str = NSAttributedString.init(string: "\(char)", attributes: stringAttributes)
            self.NSLabelCharts.append(str)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        guard let context = NSGraphicsContext.current?.cgContext else { return }

        let (reading, pressureLevel) = self.queue.sync { (self._value, self._pressureLevel) }
        guard let value = reading else {
            let dash = NSAttributedString(string: "—", attributes: [.foregroundColor: NSColor.textColor])
            dash.draw(at: NSPoint(x: self.bounds.midX - dash.size().width / 2, y: self.bounds.midY - dash.size().height / 2))
            return
        }

        var width = self.width + (Constants.Widget.margin.x*2)
        var x: CGFloat = 0
        let lineWidth = self.pixelWidth
        let offset = lineWidth / 2
        var boxSize: CGSize = CGSize(width: self.width - (Constants.Widget.margin.x*2), height: self.frame.size.height)

        var color: NSColor = .controlAccentColor
        switch self.colorState {
        case .systemAccent: color = .controlAccentColor
        case .utilization: color = value.usageColor()
        case .pressure: color = pressureLevel.pressureColor()
        case .monochrome:
            if self.boxState {
                color = (self.isDarkMode ? NSColor.black : NSColor.white)
            } else {
                color = (self.isDarkMode ? NSColor.white : NSColor.black)
            }
        default: color = self.colorState.additional as? NSColor ?? .controlAccentColor
        }

        if self.labelState {
            let letterHeight = self.frame.height / 3
            let letterWidth: CGFloat = 6.0

            var yMargin: CGFloat = 0
            for char in self.NSLabelCharts {
                let rect = CGRect(x: x, y: yMargin, width: letterWidth, height: letterHeight)
                char.draw(with: rect)
                yMargin += letterHeight
            }

            width += letterWidth + Constants.Widget.spacing
            x = letterWidth + Constants.Widget.spacing
        }

        if self.valueState {
            let style = NSMutableParagraphStyle()
            style.alignment = .right

            var valueColor = self.isDarkMode ? NSColor.white : NSColor.black
            if self.valueColorState {
                valueColor = color
            }

            let stringAttributes = [
                NSAttributedString.Key.font: NSFont.systemFont(ofSize: 8, weight: .regular),
                NSAttributedString.Key.foregroundColor: valueColor,
                NSAttributedString.Key.paragraphStyle: style
            ]

            let rect = CGRect(x: x+2, y: boxSize.height-7, width: boxSize.width - 2, height: 7)
            let str = NSAttributedString.init(string: "\(Int((value * 100).rounded()))%", attributes: stringAttributes)
            str.draw(with: rect)

            boxSize.height = offset == 0.5 ? 10 : 9
        }

        let box = NSBezierPath(roundedRect: NSRect(
            x: x+offset,
            y: offset,
            width: self.width - offset*2,
            height: boxSize.height - (offset*2)
        ), xRadius: 2, yRadius: 2)

        if self.boxState {
            (self.isDarkMode ? NSColor.white : NSColor.black).set()
            box.stroke()
            box.fill()
            self.chart.setTransparent(false)
        } else if self.frameState {
            self.chart.setTransparent(true)
        } else {
            self.chart.setTransparent(true)
        }

        context.saveGState()
        context.translateBy(x: x+offset+lineWidth, y: offset)

        let chartSize = NSSize(
            width: box.bounds.width - (offset*2+lineWidth),
            height: box.bounds.height - offset
        )
        self.chart.setColor(color)
        self.chart.setFrameSize(chartSize)
        self.chart.drawChart()

        context.restoreGState()

        if self.boxState || self.frameState {
            (self.isDarkMode ? NSColor.white : NSColor.black).set()
            box.lineWidth = lineWidth
            box.stroke()
        }

        self.setWidth(width)
    }

    public func setValue(_ newValue: Double?) {
        let value = newValue.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.queue.sync { self._value = value }
        if let value {
            self.chart.addValue(value)
        } else {
            // A different GPU can become active between successive samples.
            self.history.clear()
        }
        DispatchQueue.main.async(execute: {
            self.needsDisplay = true
        })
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

        let box = self.switchView(
            action: #selector(self.toggleBox),
            state: self.boxState
        )
        self.boxSettingsView = box
        let frame = self.switchView(
            action: #selector(self.toggleFrame),
            state: self.frameState
        )
        self.frameSettingsView = frame

        let display = PreferencesSection(group: "Line chart widget", [
            PreferencesRow(localizedString("Show vertical label"), component: self.switchView(
                action: #selector(self.toggleLabel),
                state: self.labelState
            )),
            PreferencesRow(localizedString(self.title == "GPU" ? "GPU utilization" : "Show CPU usage"), component: self.switchView(
                action: #selector(self.toggleValue),
                state: self.valueState
            )),
            PreferencesRow(localizedString("Show background"), component: box),
            PreferencesRow(localizedString("Show border"), component: frame),
            PreferencesRow(localizedString("Gradient fill"), component: self.switchView(
                action: #selector(self.toggleGradientFill),
                state: self.gradientFillState
            )),
            PreferencesRow(localizedString("Line color"), component: self.colorSelectView(
                action: #selector(self.toggleColor),
                items: self.colors,
                selected: self.colorState.key
            )),
            PreferencesRow(localizedString("Colorize value"), component: self.switchView(
                action: #selector(self.toggleValueColor),
                state: self.valueColorState
            ))
        ])
        view.addArrangedSubview(display)
        self.displaySection = display
        display.setRowVisibility(6, newState: self.valueState)

        view.addArrangedSubview(PreferencesSection(group: "Chart range", [
            PreferencesRow(localizedString("Sample count"), component: self.selectView(
                action: #selector(self.toggleHistoryCount),
                items: self.historyNumbers,
                selected: "\(self.historyCount)"
            )),
            PreferencesRow(localizedString("Scaling"), component: self.selectView(
                action: #selector(self.toggleScale),
                items: Scale.allCases.filter({ $0 != .fixed }),
                selected: self.scaleState.key
            ))
        ]))

        return view
    }

    @objc private func toggleLabel(_ sender: NSControl) {
        self.labelState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_label", value: self.labelState)
        self.updateWidgetSize()
    }

    private func updateWidgetSize() {
        let width = self.width + (2 * Constants.Widget.margin.x) + (self.labelState ? 6 + Constants.Widget.spacing : 0)
        self.shadowSize.width = width
        self.setFrameSize(self.shadowSize)
        self.widthHandler?()
        self.needsDisplay = true
    }

    @objc private func toggleBox(_ sender: NSControl) {
        self.boxState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_box", value: self.boxState)

        if self.frameState {
            self.frameSettingsView?.state = .off
            self.frameState = false
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_frame", value: self.frameState)
        }

        self.display()
    }

    @objc private func toggleFrame(_ sender: NSControl) {
        self.frameState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_frame", value: self.frameState)

        if self.boxState {
            self.boxSettingsView?.state = .off
            self.boxState = false
            Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_box", value: self.boxState)
        }

        self.display()
    }

    @objc private func toggleValue(_ sender: NSControl) {
        self.valueState = controlState(sender)
        self.displaySection?.setRowVisibility(6, newState: self.valueState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_value", value: self.valueState)
        self.display()
    }

    @objc private func toggleColor(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.colorState = SColor.fromString(key, defaultValue: self.colorState)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_color", value: self.colorState.key)
        self.display()
    }

    @objc private func toggleValueColor(_ sender: NSControl) {
        self.valueColorState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_valueColor", value: self.valueColorState)
        self.display()
    }

    @objc private func toggleGradientFill(_ sender: NSControl) {
        self.gradientFillState = controlState(sender)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_gradientFill", value: self.gradientFillState)
        self.chart.setGradientFill(self.gradientFillState)
        self.display()
    }

    @objc private func toggleHistoryCount(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.historyCount = value
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_historyCount", value: value)
        self.chart.reinit(value)
        self.display()
    }

    @objc private func toggleScale(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String,
              let value = Scale.allCases.first(where: { $0.key == key }) else { return }
        self.scaleState = value
        self.chart.setScale(value)
        Store.shared.set(key: "\(self.title)_\(self.type.rawValue)_scale", value: key)
        self.display()
    }
}
