//
//  settings.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 23/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

final class Settings: NSStackView, Settings_v {
    var callback: () -> Void = {}
    var refresh: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }

    private var list: [Sensor] = []
    private var widgets: [widget_t] = []

    var fanValue: FanValue { .preferred }

    var selection: Sensor? {
        let key = list.selectedKey
        return list.first { $0.key == key }
    }

    init() {
        super.init(frame: .zero)
        orientation = .vertical
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setList(_ sensors: [Sensor]) {
        let changed = !list.elementsEqual(sensors, by: { $0.key == $1.key })
        list = sensors
        if changed && !arrangedSubviews.isEmpty { load(widgets: widgets) }
    }

    func load(widgets: [widget_t]) {
        self.widgets = widgets
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        let interval = Store.shared.int(key: "Sensors_updateInterval", defaultValue: 3)
        var rows = [
            PreferencesRow(localizedString("Update interval"), component: selectView(
                action: #selector(changeUpdateInterval), items: ReaderUpdateIntervals, selected: String(interval)
            )),
            PreferencesRow(localizedString("Temperature units"), component: selectView(
                action: #selector(changeUnits), items: TemperatureUnits,
                selected: Store.shared.string(key: "temperature_units", defaultValue: "system")
            )),
            PreferencesRow(localizedString("Show unknown sensors"), component: switchView(
                action: #selector(toggleUnknown), state: Store.shared.bool(key: "Sensors_unknown", defaultValue: false)
            ))
        ]
        #if arch(arm64)
        rows.append(PreferencesRow(localizedString("HID sensors"), component: switchView(
            action: #selector(toggleHID), state: SensorsReader.hidEnabled
        )))
        #endif
        addSection(PreferencesSection(group: "Data collection", rows))

        var menuRows: [PreferencesRow] = []
        if widgets.contains(.mini) {
            let picker = NSPopUpButton()
            picker.target = self
            picker.action = #selector(selectSensor)
            picker.autoenablesItems = false
            let selected = list.selectedKey
            for (type, sensors) in list.byType {
                let heading = NSMenuItem(title: localizedString(type.rawValue), action: nil, keyEquivalent: "")
                heading.isEnabled = false
                picker.menu?.addItem(heading)
                for sensor in sensors {
                    let title = "\(localizedString(type.rawValue)) – \(sensor.displayName)"
                    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                    item.indentationLevel = 1
                    item.representedObject = sensor.key
                    item.toolTip = sensor.key
                    picker.menu?.addItem(item)
                    if sensor.key == selected { picker.select(item) }
                }
            }
            if selection == nil {
                let title = selected.isEmpty ? localizedString("No results") : "\(localizedString(selected)) –"
                picker.addItem(withTitle: title)
                picker.lastItem?.isEnabled = false
                picker.select(picker.lastItem)
            }
            picker.isEnabled = !list.isEmpty
            menuRows.append(PreferencesRow(localizedString("Sensor to show"), id: "active_sensor", component: picker))
        }
        if list.contains(where: { $0.type == .fan }), widgets.contains(.mini) || widgets.contains(.stack) {
            menuRows.append(PreferencesRow(localizedString("Fan value"), component: selectView(
                action: #selector(toggleFanValue), items: FanValues, selected: fanValue.rawValue
            )))
        }
        if !menuRows.isEmpty { addSection(PreferencesSection(group: "Menu bar", menuRows)) }

        if widgets.contains(.stack) || widgets.contains(.barChart) {
            let bars = widgets.contains(.barChart)
            let choices = bars ? list.filter { $0.speedPercentage != nil } : list
            if bars && choices.isEmpty {
                addSection(PreferencesSection(group: "Fans", [
                    PreferencesRow(localizedString("Fan value"), component: LabelField(localizedString("Unavailable")))
                ]))
            }
            for (type, sensors) in choices.byType {
                addSection(sensorSection(type, sensors: sensors, state: bars ? \.barState : \.stackState,
                                         action: #selector(toggleSensor)))
            }
        }
        invalidateIntrinsicContentSize()
    }

    private func addSection(_ section: PreferencesSection) {
        addArrangedSubview(section)
        section.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    @objc private func changeUpdateInterval(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let value = Int(key) else { return }
        Store.shared.set(key: "Sensors_updateInterval", value: value)
        setInterval(value)
    }

    @objc private func toggleHID(_ sender: NSControl) {
        Store.shared.set(key: "Sensors_hid", value: controlState(sender))
        refresh()
    }

    @objc private func toggleUnknown(_ sender: NSControl) {
        Store.shared.set(key: "Sensors_unknown", value: controlState(sender))
        refresh()
    }

    @objc private func changeUnits(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        Store.shared.set(key: "temperature_units", value: key)
        callback()
        refresh()
    }

    @objc private func toggleSensor(_ sender: NSControl) {
        guard let key = sender.identifier?.rawValue else { return }
        let suffix = widgets.contains(.barChart) ? "_bar" : ""
        Store.shared.set(key: "sensor_\(key)\(suffix)", value: controlState(sender))
        callback()
    }

    @objc private func toggleFanValue(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        Store.shared.set(key: "Sensors_fanValue", value: key)
        callback()
    }

    @objc private func selectSensor(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        Store.shared.set(key: "Sensors_sensor", value: key)
        callback()
    }
}

extension Array where Element == Sensor {
    var selectedKey: String {
        let fallback = ["Average System Total", "Average CPU", "Average GPU", "PSTR"].first { key in
            contains { $0.key == key }
        }
        return Store.shared.string(key: "Sensors_sensor", defaultValue: fallback ?? first?.key ?? "")
    }

    var byType: [(SensorType, [Sensor])] {
        let types: [SensorType] = [.fan, .temperature, .voltage, .current, .power, .energy]
        let grouped = Dictionary(grouping: self, by: \.type)
        return types.compactMap { type in
            guard let values = grouped[type] else { return nil }
            let groups: [SensorGroup] = [.CPU, .GPU, .system, .sensor, .hid, .unknown]
            return (type, groups.flatMap { group in values.filter { $0.group == group } })
        }
    }
}

extension NSView {
    func sensorSection(_ type: SensorType, sensors: [Sensor], state: KeyPath<Sensor, Bool>, action: Selector) -> PreferencesSection {
        let section = PreferencesSection(group: type.rawValue)
        for sensor in sensors {
            let button = switchView(action: action, state: sensor[keyPath: state])
            button.identifier = NSUserInterfaceItemIdentifier(sensor.key)
            button.toolTip = sensor.key
            section.add(PreferencesRow(sensor.displayName, component: button))
        }
        return section
    }
}
