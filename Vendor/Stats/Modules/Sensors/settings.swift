//
//  settings.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 23/06/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import SwiftUI

@Observable final class Settings: Settings_v {
    private let preferences = MonitorPreferences(.sensors)
    private let popup = MonitorPreferences(.sensors, popup: true)
    var callback: () -> Void = {}
    var refresh: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }

    // Render widgets from the latest sample. Settings only need to update when
    // the available choices change, not when a temperature or fan speed changes.
    @ObservationIgnored private var samples: [Sensor] = []
    private var choices: [Sensor] = []
    var fanValue: FanValue { .preferred }
    var selection: Sensor? {
        let key = samples.selectedKey
        return samples.first { $0.key == key }
    }

    func setList(_ sensors: [Sensor]) {
        samples = sensors
        if !choices.elementsEqual(sensors, by: { $0.key == $1.key && $0.maxSpeed == $1.maxSpeed }) {
            choices = sensors
        }
    }

    func moduleSettings(for type: widget_t) -> AnyView {
        AnyView(VStack(spacing: 21) {
            MonitorSection("Data collection") {
                MonitorPicker("Update interval", items: ReaderUpdateIntervals,
                              selection: preferences.int("updateInterval", default: 3, onChange: setInterval))
                MonitorPicker("Temperature units", items: TemperatureUnits,
                              selection: preferences.string(fullKey: "temperature_units", default: "system") { _ in
                    self.callback()
                    self.refresh()
                })
                MonitorToggle("Show unknown sensors", isOn: preferences.bool("unknown") { _ in self.refresh() })
                #if arch(arm64)
                MonitorToggle("HID sensors", isOn: preferences.bool("hid", default: SensorsReader.hidEnabled) { _ in self.refresh() })
                #endif
            }
            let fan = choices.contains { $0.type == .fan }
            if type == .mini || (type == .stack && fan) {
                MonitorSection("Menu bar") {
                    if type == .mini { sensorPicker }
                    if fan {
                        MonitorPicker("Fan value", items: FanValues,
                                      selection: preferences.string("fanValue", default: FanValue.percentage.rawValue) { _ in
                            self.callback()
                        })
                    }
                }
            }
            if type == .barChart || type == .stack {
                let bars = type == .barChart
                let sensors = bars ? choices.filter { $0.speedPercentage != nil } : choices
                if bars && sensors.isEmpty {
                    MonitorSection("Fans") {
                        MonitorRow("Fan value") { Text(localizedString("Unavailable")).foregroundStyle(.secondary) }
                    }
                }
                ForEach(sensors.byType, id: \.0) { kind, group in
                    self.sensorSection(kind, group) { sensor in
                        self.preferences.bool(fullKey: "sensor_\(sensor.key)" + (bars ? "_bar" : ""),
                                              default: bars ? sensor.barState : sensor.stackState) { _ in self.callback() }
                    }
                }
            }
        })
    }

    @MainActor private var sensorPicker: some View {
        let selected = choices.selectedKey
        return MonitorRow("Sensor to show") {
            Picker(localizedString("Sensor to show"), selection: preferences.string("sensor", default: selected) { _ in
                self.callback()
            }) {
                if !choices.contains(where: { $0.key == selected }) {
                    Text(selected.isEmpty ? localizedString("No results") : "\(localizedString(selected)) –")
                        .tag(selected).disabled(true)
                }
                ForEach(choices.byType, id: \.0) { type, sensors in
                    Section(localizedString(type.rawValue)) {
                        ForEach(sensors, id: \.key) { sensor in
                            Text("\(localizedString(type.rawValue)) – \(sensor.displayName)").tag(sensor.key).help(sensor.key)
                        }
                    }
                }
            }
            .labelsHidden()
            .frame(maxWidth: 300, alignment: .trailing)
            .disabled(choices.isEmpty)
        }
    }

    @MainActor private func sensorSection(_ type: SensorType, _ sensors: [Sensor],
                                          state: @escaping (Sensor) -> Binding<Bool>) -> some View {
        MonitorSection(type.rawValue) {
            ForEach(sensors, id: \.key) { sensor in
                MonitorToggle(sensor.displayName, isOn: state(sensor)).help(sensor.key)
            }
        }
    }

    func popupSettings() -> AnyView? {
        AnyView(VStack(spacing: 21) {
            ForEach(choices.byType, id: \.0) { type, group in
                if type == .fan {
                    MonitorSection("Popup") {
                        MonitorPicker("Fan value", items: FanValues,
                                      selection: self.popup.string("popup_fanValue", default: FanValue.percentage.rawValue))
                    }
                }
                self.sensorSection(type, group) { sensor in
                    self.popup.bool(fullKey: "sensor_\(sensor.key)_popup", default: true)
                }
            }
        })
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
