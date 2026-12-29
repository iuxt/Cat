//
//  main.swift
//  Memory
//
//  Created by Serhiy Mytrovtsiy on 12/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import Kit

public struct RAM_Usage: Codable {
    var total: Double
    var used: Double
    var free: Double

    var active: Double
    var inactive: Double
    var wired: Double
    var compressed: Double

    var app: Double
    var cache: Double

    var swap: Swap
    var pressure: Pressure

    var swapins: Int64
    var swapouts: Int64

    public var usage: Double {
        get { Double((self.total - self.free) / self.total) }
    }
}

public struct Swap: Codable {
    var total: Double
    var used: Double
    var free: Double
}

public struct Pressure: Codable {
    let level: Int
    let value: RAMPressure
    let percentage: Int?
}

public class RAM: Module {
    private let previewView = Preview(.RAM)
    private let popupView: Popup
    private let settingsView: Settings

    private var usageReader: UsageReader? = nil
    private var processReader: ProcessReader? = nil

    public init() {
        self.settingsView = Settings(.RAM)
        self.popupView = Popup(.RAM)

        super.init(
            moduleType: .RAM,
            popup: self.popupView,
            settings: self.settingsView, preview: self.previewView
        )
        guard self.available else { return }

        self.settingsView.callback = { [weak self] in
            self?.processReader?.refresh()
        }
        self.settingsView.setInterval = { [weak self] value in
            self?.usageReader?.setInterval(value)
        }
        self.settingsView.setTopInterval = { [weak self] value in
            self?.processReader?.setInterval(value)
        }

        self.usageReader = UsageReader(.RAM) { [weak self] value in
            self?.loadCallback(value)
        }
        self.processReader = ProcessReader(.RAM, popup: true) { [weak self] value in
            if let list = value {
                self?.popupView.processCallback(list)
                self?.previewView.processCallback(list)
            }
        }

        self.settingsView.callbackWhenUpdateNumberOfProcesses = { [weak self] in
            self?.popupView.numberOfProcessesUpdated()
            self?.previewView.numberOfProcessesUpdated()
            self?.processReader?.refresh()
        }

        menuBar.onWidgetChange = { [weak self] in self?.updateWidgets() }
        settingsView.updateWidgets = { [weak self] in self?.updateWidgets() }
        self.setReaders([self.usageReader, self.processReader])
    }

    private func loadCallback(_ raw: RAM_Usage?) {
        guard let value = raw, self.enabled else { return }

        self.popupView.loadCallback(value)
        self.previewView.loadCallback(value)
        for widget in menuBar.widgets {
            if let line = widget.item as? LineChart {
                line.setValue(value.total > 0 ? value.usage : nil)
                line.setPressure(value.pressure.value)
            }
        }
        updateWidgets()
    }

    private func updateWidgets() {
        guard enabled, let value = previewView.latestLoad else { return }
        let usage = value.total > 0 ? value.usage : nil
        func parts() -> [ColorValue] {
            guard value.total > 0 else { return [] }
            return [
                ColorValue(value.app / value.total, color: previewView.summaryColor("appColor", .secondBlue)),
                ColorValue(value.wired / value.total, color: previewView.summaryColor("wiredColor", .secondOrange)),
                ColorValue(value.compressed / value.total, color: previewView.summaryColor("compressedColor", .pink))
            ]
        }
        for widget in menuBar.displayedWidgets {
            switch widget.item {
            case let mini as Mini:
                mini.setValue(usage)
                mini.setPressure(value.pressure.value)
            case let chart as BarChart:
                let columns = usage.map { [settingsView.splitBars ? parts() : [ColorValue($0)]] } ?? []
                chart.setValue(columns, pressure: value.pressure.value)
            case let chart as RingChart: chart.setValue(parts())
            case let memory as MemoryWidget:
                func format(_ bytes: Double) -> String {
                    guard usage != nil, bytes >= 0, bytes < Double(Int64.max) else { return "—" }
                    return Units(bytes: Int64(bytes)).getReadableMemory(style: .memory)
                }
                memory.setValue(used: format(value.used), free: format(value.free))
            default: break
            }
        }
    }
}
