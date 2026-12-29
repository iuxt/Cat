//
//  popup.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 22/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

final class Popup: PopupWrapper {
    private var list: [String: NSView] = [:]
    private var history: [String: LineChartData] = [:]
    private var sensors: [Sensor] = []
    private weak var settingsView: NSStackView?
    private var fanValue = FanValue(rawValue: Store.shared.string(key: "Sensors_popup_fanValue", defaultValue: "percentage")) ?? .percentage

    init() {
        super.init(.sensors, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))
        orientation = .vertical
        spacing = 0
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: Constants.Popup.width).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadContent() {
        // Preserve expanded charts when a new sensor is discovered.
        let previous = list
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        list.removeAll()
        let width = Constants.Popup.width
        for (type, group) in sensors.filter(\.popupState).byType {
            addArrangedSubview(separatorView(localizedString(type.rawValue), width: width))
            for sensor in group {
                let row: NSView
                if let existing = previous[sensor.key] {
                    row = existing
                } else if type == .fan {
                    row = FanSpeedView(sensor, width: width, format: fanValue)
                } else {
                    let data = history[sensor.key] ?? LineChartData(capacity: 120)
                    history[sensor.key] = data
                    row = SensorView(sensor, width: width, history: data) { [weak self] in
                        self?.resizeToFitContent()
                    }
                }
                list[sensor.key] = row
                addArrangedSubview(row)
            }
        }
        if list.isEmpty {
            let empty = LabelField(localizedString("No results"))
            empty.heightAnchor.constraint(equalToConstant: 40).isActive = true
            addArrangedSubview(empty)
        }
        resizeToFitContent()
    }

    override func unloadContent() {
        list.removeAll()
    }

    func usageCallback(_ values: [Sensor]) {
        let changed = !sensors.elementsEqual(values, by: { $0.key == $1.key })
        sensors = values
        if changed {
            let keys = Set(values.map(\.key))
            history = history.filter { keys.contains($0.key) }
            if let settingsView { loadSettings(settingsView) }
            if contentLoaded { loadContent() }
        }
        let date = Date()
        for sensor in sensors {
            if sensor.type == .fan {
                (list[sensor.key] as? FanSpeedView)?.update(sensor, format: fanValue)
            } else {
                let data = history[sensor.key] ?? LineChartData(capacity: 120)
                history[sensor.key] = data
                if sensor.isAvailable { data.append(DoubleValue(sensor.value / 100, at: date)) }
                (list[sensor.key] as? SensorView)?.update(sensor)
            }
        }
    }

    override func settings() -> NSView? {
        if let settingsView { return settingsView }
        let view = NSStackView()
        view.orientation = .vertical
        view.addArrangedSubview(keyboardShortcutSettings())
        settingsView = view
        loadSettings(view)
        return view
    }

    private func loadSettings(_ view: NSStackView) {
        view.arrangedSubviews.dropFirst().forEach { $0.removeFromSuperview() }
        for (type, group) in sensors.byType {
            if type == .fan {
                let picker = selectView(action: #selector(toggleFanValue), items: FanValues, selected: fanValue.rawValue)
                view.addArrangedSubview(PreferencesSection(group: "Popup", [
                    PreferencesRow(localizedString("Fan value"), component: picker)
                ]))
            }
            view.addArrangedSubview(sensorSection(type, sensors: group, state: \.popupState, action: #selector(toggleSensor)))
        }
        for section in view.arrangedSubviews.dropFirst() {
            section.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true
        }
        view.invalidateIntrinsicContentSize()
    }

    @objc private func toggleFanValue(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let value = FanValue(rawValue: key) else { return }
        fanValue = value
        Store.shared.set(key: "Sensors_popup_fanValue", value: key)
        for sensor in sensors where sensor.type == .fan {
            (list[sensor.key] as? FanSpeedView)?.update(sensor, format: value)
        }
    }

    @objc private func toggleSensor(_ sender: NSControl) {
        guard let id = sender.identifier else { return }
        Store.shared.set(key: "sensor_\(id.rawValue)_popup", value: controlState(sender))
        if contentLoaded { loadContent() }
    }
}

// MARK: - Sensor view

internal class SensorView: NSStackView {
    public var sizeCallback: (() -> Void)

    private var valueView: ValueSensorView!
    private var chartView: ChartSensorView? = nil
    private let sensor: Sensor
    private let history: LineChartData

    private var opened: Bool = false

    public init(_ sensor: Sensor, width: CGFloat, toggleable: Bool = true, history: LineChartData = LineChartData(capacity: 120), callback: @escaping (() -> Void)) {
        self.history = history
        self.sizeCallback = callback
        self.sensor = sensor

        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 22))

        self.orientation = .vertical
        self.distribution = .fillProportionally
        self.spacing = 0

        self.valueView = ValueSensorView(sensor, width: width, toggleable: toggleable, callback: { [weak self] in
            self?.open()
        })

        self.addArrangedSubview(self.valueView)

        NSLayoutConstraint.activate([
            self.valueView.widthAnchor.constraint(equalTo: self.widthAnchor),
            self.widthAnchor.constraint(equalToConstant: self.bounds.width)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(_ sensor: Sensor) {
        self.valueView.update(sensor.formattedPopupValue)
        self.chartView?.update(sensor.unit)
    }

    private func open() {
        if self.opened {
            self.chartView?.removeFromSuperview()
        } else {
            let chart = self.chartView ?? ChartSensorView(width: self.frame.width, sensor: sensor, history: self.history)
            self.chartView = chart
            self.addArrangedSubview(chart)
        }
        self.opened = !self.opened

        let h = self.arrangedSubviews.map({ $0.bounds.height }).reduce(0, +)
        self.setFrameSize(NSSize(width: self.frame.width, height: h))
        self.sizeCallback()
    }
}

internal class ValueSensorView: NSStackView {
    public var callback: (() -> Void)

    private var labelView: LabelField = {
        let view = LabelField(frame: NSRect.zero)
        view.cell?.truncatesLastVisibleLine = true
        return view
    }()
    private var valueView: ValueField = ValueField(frame: NSRect.zero)

    private let isToggleable: Bool

    public init(_ sensor: Sensor, width: CGFloat, toggleable: Bool = true, callback: @escaping (() -> Void)) {
        self.callback = callback
        self.isToggleable = toggleable
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 22))

        self.wantsLayer = true
        self.orientation = .horizontal
        self.distribution = .fillProportionally
        self.spacing = 0
        self.layer?.cornerRadius = 3

        self.labelView.stringValue = sensor.displayName
        self.labelView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.valueView.setContentCompressionResistancePriority(.required, for: .horizontal)
        self.labelView.toolTip = sensor.key
        self.valueView.stringValue = sensor.formattedPopupValue

        self.addArrangedSubview(self.labelView)
        self.addArrangedSubview(self.valueView)

        if self.isToggleable {
            self.addTrackingArea(NSTrackingArea(
                rect: NSRect(x: 0, y: 0, width: self.frame.width, height: 22),
                options: [NSTrackingArea.Options.activeAlways, NSTrackingArea.Options.mouseEnteredAndExited, NSTrackingArea.Options.activeInActiveApp],
                owner: self,
                userInfo: nil
            ))
        }

        NSLayoutConstraint.activate([
            self.labelView.heightAnchor.constraint(equalToConstant: 16),
            self.heightAnchor.constraint(equalToConstant: self.bounds.height)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(_ value: String) {
        self.valueView.stringValue = value
    }

    override func mouseDown(with theEvent: NSEvent) {
        guard self.isToggleable else { return }
        self.callback()
    }

    public override func mouseEntered(with: NSEvent) {
        guard self.isToggleable else { return }
        self.layer?.backgroundColor = .init(gray: 0.01, alpha: 0.05)
    }

    public override func mouseExited(with: NSEvent) {
        guard self.isToggleable else { return }
        self.layer?.backgroundColor = .none
    }
}

internal class ChartSensorView: NSStackView {
    private var chart: LineChartView? = nil
    private var currentSuffix: String

    public init(width: CGFloat, sensor: Sensor, history: LineChartData) {
        let suffix = sensor.unit
        self.currentSuffix = suffix
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 60))

        self.wantsLayer = true
        self.layer?.backgroundColor = NSColor.lightGray.withAlphaComponent(0.1).cgColor
        self.orientation = .horizontal
        self.distribution = .fillProportionally
        self.spacing = 0
        self.layer?.cornerRadius = 3

        self.chart = LineChartView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: self.frame.height), scale: .linear, history: history)
        self.chart?.setSuffix(suffix)
        self.chart?.setToolTipFunc { point in
            var sample = sensor
            sample.isAvailable = true
            sample.value = point.value * 100
            return sample.formattedPopupValue
        }

        if let view = self.chart {
            self.addArrangedSubview(view)
        }

        NSLayoutConstraint.activate([
            self.widthAnchor.constraint(equalToConstant: self.bounds.width),
            self.heightAnchor.constraint(equalToConstant: self.bounds.height)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateLayer() {
        self.chart?.display()
    }

    public func update(_ suffix: String) {
        guard let chart = self.chart else { return }
        if self.currentSuffix != suffix {
            self.currentSuffix = suffix
            chart.setSuffix(suffix)
        }
        chart.historyUpdated()
    }
}

// MARK: - Fan view

private class FanSpeedView: NSStackView {
    static let verticalInset: CGFloat = 4
    private let valueField = TextView()
    private let barView = BarChartView(size: 6, horizontal: true)

    init(_ fan: Sensor, width: CGFloat, format: FanValue) {
        let inset = FanSpeedView.verticalInset
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 16 + 2*inset))
        self.widthAnchor.constraint(equalToConstant: self.frame.width).isActive = true
        self.heightAnchor.constraint(equalToConstant: self.frame.height).isActive = true
        self.orientation = .horizontal
        self.alignment = .centerY
        self.edgeInsets = NSEdgeInsets(top: inset, left: 0, bottom: inset, right: 0)
        self.distribution = .fill
        self.spacing = 0

        let nameField: NSTextField = TextView()
        nameField.stringValue = fan.displayName
        nameField.toolTip = fan.key
        nameField.cell?.truncatesLastVisibleLine = true

        self.valueField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        self.valueField.alignment = .trailing
        nameField.widthAnchor.constraint(equalToConstant: 100).isActive = true
        nameField.lineBreakMode = .byTruncatingTail
        self.barView.widthAnchor.constraint(equalToConstant: 95).isActive = true

        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.valueField.setContentCompressionResistancePriority(.required, for: .horizontal)
        self.addArrangedSubview(nameField)
        self.addArrangedSubview(self.barView)
        self.addArrangedSubview(self.valueField)
        self.update(fan, format: format)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(_ fan: Sensor, format: FanValue) {
        if fan.isAvailable, format == .percentage, let percentage = fan.speedPercentage {
            self.valueField.stringValue = "\(percentage)%"
        } else {
            self.valueField.stringValue = fan.formattedPopupValue
        }
        self.valueField.toolTip = fan.formattedPopupValue
        self.barView.isHidden = !fan.isAvailable || fan.speedPercentage == nil
        if let speed = fan.speedPercentage {
            self.barView.setValue(ColorValue(Double(speed) / 100))
        }
    }
}
