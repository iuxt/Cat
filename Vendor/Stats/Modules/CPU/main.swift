//
//  main.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 09/04/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import Kit

public struct CPU_Load: Codable {
    public var totalUsage: Double = 0
    var usagePerCore: [Double] = []
    var usageECores: Double? = nil
    var usagePCores: Double? = nil
    var usageSCores: Double? = nil

    var systemLoad: Double = 0
    var userLoad: Double = 0
    var idleLoad: Double = 0
}

public struct CPU_Frequency: Codable {
    var value: Double? = nil
    var eCore: Double? = nil
    var pCore: Double? = nil
    var sCore: Double? = nil
}

public struct CPU_Limit: Codable {
    var scheduler: Int = 0
    var cpus: Int = 0
    var speed: Int = 0
}

public struct CPU_AverageLoad: Codable {
    var load1: Double = 0
    var load5: Double = 0
    var load15: Double = 0

}

public class CPU: Module {
    private let previewView = Preview(.CPU)
    private let popupView: Popup
    private let settingsView: Settings

    private var loadReader: LoadReader? = nil
    private var processReader: ProcessReader? = nil
    private var temperatureReader: TemperatureReader? = nil
    private var frequencyReader: FrequencyReader? = nil
    private var limitReader: LimitReader? = nil
    private var averageLoadReader: AverageLoadReader? = nil

    public init() {
        self.settingsView = Settings(.CPU)
        self.popupView = Popup(.CPU)

        super.init(
            moduleType: .CPU,
            popup: self.popupView,
            settings: self.settingsView, preview: self.previewView
        )
        guard self.available else { return }

        self.loadReader = LoadReader(.CPU) { [weak self] value in
            self?.loadCallback(value)
        }
        self.processReader = ProcessReader(.CPU, popup: true) { [weak self] value in
            self?.popupView.processCallback(value)
            self?.previewView.processCallback(value)
        }
        self.averageLoadReader = AverageLoadReader(.CPU, popup: true) { [weak self] value in
            self?.popupView.averageCallback(value)
            self?.previewView.averageCallback(value)
        }
        self.temperatureReader = TemperatureReader(.CPU, popup: true) { [weak self] value in
            self?.popupView.temperatureCallback(value)
            self?.previewView.temperatureCallback(value)
        }

        #if arch(x86_64)
        self.limitReader = LimitReader(.CPU, popup: true) { [weak self] value in
            self?.popupView.limitCallback(value)
            self?.previewView.limitCallback(value)
        }
        #else
        self.frequencyReader = FrequencyReader(.CPU, popup: true) { [weak self] value in
            self?.popupView.frequencyCallback(value)
            self?.previewView.frequencyCallback(value)
        }
        self.popupView.frequencyReader = self.frequencyReader
        self.previewView.frequencyReader = self.frequencyReader
        #endif

        self.settingsView.callbackWhenUpdateNumberOfProcesses = { [weak self] in
            self?.popupView.numberOfProcessesUpdated()
            self?.previewView.numberOfProcessesUpdated()
            self?.processReader?.refresh()
        }
        self.settingsView.setInterval = { [weak self] value in
            self?.loadReader?.setInterval(value)
        }
        self.settingsView.setTopInterval = { [weak self] value in
            self?.processReader?.setInterval(value)
        }

        settingsView.updateWidgets = { [weak self] in self?.updateWidgets() }
        menuBar.onWidgetChange = { [weak self] in self?.updateWidgets() }
        self.setReaders([
            self.loadReader,
            self.processReader,
            self.temperatureReader,
            self.frequencyReader,
            self.limitReader,
            self.averageLoadReader
        ])
    }

    private func loadCallback(_ raw: CPU_Load?) {
        guard let value = raw, self.enabled else { return }

        // Stats takes an initial sample even for popup-only readers. Prime the
        // half-second frequency measurement once without starting its timer.
        if let reader = self.frequencyReader, reader.value == nil, !reader.active {
            reader.read()
        }
        self.popupView.loadCallback(value)
        self.previewView.loadCallback(value)
        for widget in menuBar.widgets {
            (widget.item as? LineChart)?.setValue(value.totalUsage)
        }
        updateWidgets()
    }

    private func updateWidgets() {
        guard enabled, let value = previewView.latestLoad else { return }
        func parts() -> [ColorValue] {
            [ColorValue(value.systemLoad, color: previewView.summaryColor("systemColor", .secondRed)),
             ColorValue(value.userLoad, color: previewView.summaryColor("userColor", .secondBlue))]
        }
        for widget in menuBar.displayedWidgets {
            switch widget.item {
            case let mini as Mini: mini.setValue(value.totalUsage)
            case let chart as BarChart:
                let mode = settingsView.mode
                let colors = mode == .cores || mode == .clusters ? settingsView.coreColors : [:]
                chart.setValue(settingsView.bars.columns(for: value, mode: mode, colors: colors, split: parts()))
            case let chart as RadialChart: chart.setValue(parts())
            default: break
            }
        }
    }
}
