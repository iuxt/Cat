//
//  main.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

public final class Sensors: Module {
    private let settingsView = Settings()
    private let popupView = Popup()
    private let previewView = Preview(.sensors)
    public private(set) var readings: [Sensor] = []
    private var catalog: [Sensor] = []

    public init() {
        super.init(moduleType: .sensors, popup: popupView, settings: settingsView, preview: previewView)

        let reader = SensorsReader(.sensors) { [weak self] values in
            guard let self, self.enabled, let values else { return }
            self.catalog = values
            self.readings = values.filter(\.isAvailable)
            self.settingsView.setList(values)
            self.popupView.usageCallback(values)
            self.previewView.usageCallback(values)
            self.renderWidgets()
        }
        setReaders([reader])
        settingsView.setInterval = { [weak reader] in reader?.setInterval($0) }
        settingsView.refresh = { [weak reader] in reader?.refresh() }
        settingsView.callback = { [weak self] in self?.renderWidgets() }
        menuBar.onWidgetChange = { [weak self] in self?.renderWidgets() }
    }

    private func renderWidgets() {
        let percentage = settingsView.fanValue == .percentage
        for widget in menuBar.activeWidgets {
            switch widget.item {
            case let mini as Mini:
                guard let sensor = settingsView.selection, sensor.isAvailable else {
                    widget.menuBarItem?.button?.toolTip = localizedString("Unavailable")
                    mini.setValue(nil)
                    continue
                }
                if percentage, let speed = sensor.speedPercentage {
                    mini.setValue(Double(speed) / 100, text: "\(speed)%")
                } else {
                    mini.setValue(sensor.localValue / 100, text: sensor.formattedMiniValue)
                }
                widget.menuBarItem?.button?.toolTip = "\(sensor.displayName): \(sensor.formattedPopupValue)"
            case let stack as StackWidget:
                let values = catalog.filter(\.stackState).map { sensor in
                    let speed = percentage && sensor.isAvailable ? sensor.speedPercentage : nil
                    return Stack_t(key: sensor.key, value: speed.map { "\($0)%" } ?? sensor.formattedMiniValue,
                                   label: sensor.displayName)
                }
                stack.setValues(values)
            case let chart as BarChart:
                let speeds = readings.filter { $0.type == .fan && $0.barState }.compactMap(\.speedPercentage)
                chart.setValue(speeds.map { [ColorValue(Double($0) / 100)] })
            case let icon as IconWidget:
                icon.setValue(readings.contains { $0.type == .fan && !$0.isComputed && $0.value > 0 })
            default: break
            }
        }
    }
}
