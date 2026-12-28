//
//  main.swift
//  GPU
//
//  Created by Serhiy Mytrovtsiy on 17/08/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

/// An immutable snapshot of a powered, reporting accelerator. Optional metrics
/// stay absent if the hardware does not report them or needs a second sample.
public struct GPU_Info: Codable {
    public let id: String
    public let type: String
    public let model: String
    public let cores: Int?
    public let utilization: Double
    public let renderUtilization: Double?
    public let tilerUtilization: Double?
    public let aneUtilization: Double?
    public let fps: Double?
    public let memory: Double?

    var usageText: String { Self.percent(utilization) }
    var aneText: String { aneUtilization.map(Self.percent) ?? "n/a" }
    var memoryText: String { memory.map { Units(bytes: Int64($0)).getReadableMemory(style: .memory) } ?? "n/a" }
    var fpsText: String { fps.map { String(format: "%.0f", $0) } ?? "n/a" }

    private static func percent(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    func formatted(_ template: String) -> String {
        TextWidget.format(template) { token in
            switch token {
            case "$usage": return usageText
            case "$render": return renderUtilization.map(Self.percent) ?? "n/a"
            case "$tiler": return tilerUtilization.map(Self.percent) ?? "n/a"
            case "$ane": return aneText
            case "$memory": return memoryText
            case "$fps": return fpsText
            default: return nil
            }
        }
    }
}

struct GPUSample {
    let devices: [GPU_Info]
    let date: Date

    func selection(_ id: String) -> GPU_Info? {
        // Stable registry paths distinguish devices with identical model names.
        devices.first { $0.id == id } ?? devices.max { $0.utilization < $1.utilization }
    }
}

public final class GPU: Module {
    private let popupView = Popup(.GPU)
    private let settingsView = Settings(.GPU)
    private let previewView = Preview(.GPU)
    private var infoReader: InfoReader?
    private var processReader: ProcessReader?
    private var latest: GPUSample?
    public private(set) var selectedGPU: GPU_Info?

    public init() {
        super.init(moduleType: .GPU, popup: popupView, settings: settingsView, preview: previewView)
        guard available else { return }

        infoReader = InfoReader(.GPU) { [weak self] value in
            self?.infoCallback(value ?? [])
        }
        #if arch(arm64)
        processReader = ProcessReader(.GPU, popup: true) { [weak self] value in
            self?.popupView.processCallback(value)
            self?.previewView.processCallback(value)
        }
        #endif
        settingsView.selectedGPUHandler = { [weak self] in
            // An immediate second driver read can report zero. Selecting a
            // different device reuses the same sample without double-counting it.
            guard let self, let latest = self.latest, self.enabled else { return }
            let selection = latest.selection(self.settingsView.selectedGPU)
            if selection?.id != self.selectedGPU?.id {
                self.display(selection, at: latest.date)
            }
        }
        settingsView.setInterval = { [weak self] value in
            self?.infoReader?.setInterval(value)
        }
        settingsView.callbackWhenUpdateNumberOfProcesses = { [weak self] in
            self?.popupView.numberOfProcessesUpdated()
            self?.previewView.numberOfProcessesUpdated()
            self?.processReader?.refresh()
        }
        settingsView.setTopInterval = { [weak self] value in
            self?.processReader?.setInterval(value)
        }
        settingsView.callback = { [weak self] in self?.updateWidgets() }
        menuBar.onWidgetChange = { [weak self] in self?.updateWidgets() }
        setReaders([infoReader, processReader])
    }

    private func infoCallback(_ gpus: [GPU_Info]) {
        guard enabled else { return }
        let sample = GPUSample(devices: gpus, date: Date())
        latest = sample
        settingsView.setList(gpus)
        previewView.record(sample)
        display(sample.selection(settingsView.selectedGPU), at: sample.date)
    }

    private func display(_ gpu: GPU_Info?, at date: Date) {
        let previousID = selectedGPU?.id
        selectedGPU = gpu
        if previousID != selectedGPU?.id {
            for widget in menuBar.widgets {
                (widget.item as? LineChart)?.setValue(nil)
            }
        }
        popupView.loadCallback(selectedGPU, at: date)
        previewView.loadCallback(selectedGPU, at: date)
        updateWidgets()
    }

    private func updateWidgets() {
        guard enabled else { return }
        let utilization = selectedGPU?.utilization
        for widget in menuBar.activeWidgets {
            switch widget.item {
            case let mini as Mini:
                mini.setValue(utilization)
                mini.setTitle(settingsView.showTypeValue ? selectedGPU.map { "\($0.type)GPU" } : nil)
            case let chart as LineChart:
                chart.setValue(utilization)
            case let chart as BarChart:
                chart.setValue(utilization.map { [[ColorValue($0)]] } ?? [])
            case let chart as Tachometer:
                chart.setValue(utilization.map { [ColorValue($0, color: .systemBlue)] } ?? [])
            case let text as TextWidget:
                text.setValue(selectedGPU?.formatted(settingsView.textValue) ?? "n/a")
            default: break
            }
        }
    }
}
