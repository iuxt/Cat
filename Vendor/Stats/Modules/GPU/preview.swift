//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 11/04/2026
//  Using Swift 6.0
//  Running on macOS 26.4
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

final class Preview: PreviewWrapper {
    let utilizationHistory = LineChartData(capacity: 600)
    let aneHistory = LineChartData(capacity: 600)
    let memoryHistory = LineChartData(capacity: 600)
    let fpsHistory = LineChartData(capacity: 600)
    var latestLoad: GPU_Info?
    private var hasSample = false

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        if hasSample && latestLoad == nil { return nil }
        let reading = latestLoad.map { gpu in
            PreviewSummary.Reading.usage(gpu.utilization, [
                (localizedString("Usage"), gpu.utilization, .blue),
                (localizedString("Idle"), 1 - gpu.utilization, SColor.lightGray.color)
            ])
        }
        let points = history?.points("\(latestLoad?.id ?? "").utilization") ?? utilizationHistory.snapshot()
        return PreviewSummary(reading: reading, primary: (points, SColor.systemAccent.color))
    }

    func record(_ sample: GPUSample) {
        var fields: [String: Double] = [:]
        for gpu in sample.devices {
            fields["\(gpu.id).utilization"] = gpu.utilization
            fields["\(gpu.id).ane"] = gpu.aneUtilization
            fields["\(gpu.id).memory"] = gpu.memory
            fields["\(gpu.id).fps"] = gpu.fps
        }
        minutes.append(fields, at: sample.date)
    }

    func loadCallback(_ value: GPU_Info?, at date: Date) {
        let changed = latestLoad?.id != value?.id
        latestLoad = value
        hasSample = true

        if changed {
            [utilizationHistory, aneHistory, memoryHistory, fpsHistory].forEach { $0.clear() }
        }
        if let value {
            utilizationHistory.append(DoubleValue(value.utilization, at: date))
            if let ane = value.aneUtilization { aneHistory.append(DoubleValue(ane, at: date)) }
            if let memory = value.memory { memoryHistory.append(DoubleValue(memory, at: date)) }
            if let fps = value.fps { fpsHistory.append(DoubleValue(fps, at: date)) }
        }
        readingsChanged()
    }

    func processCallback(_ list: [TopProcess]?) {
        updateProcesses(list ?? []) {
            ([String(format: "%.1f%%", $0.usage)], ColorValue($0.usage / 100, color: .blue))
        }
    }

    override func detail(history: PreviewHistory?) -> AnyView {
        AnyView(GPUDetail(source: self, history: history))
    }
}
