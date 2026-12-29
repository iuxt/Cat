//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 06/04/2026
//  Using Swift 6.0
//  Running on macOS 26.4
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

final class Preview: PreviewWrapper {
    let loadHistory = LineChartData(capacity: 600)
    let pressureHistory = LineChartData(capacity: 600)
    let swapHistory = LineChartData(capacity: 600)
    var latestLoad: RAM_Usage?

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        let reading = self.latestLoad.flatMap { load -> PreviewSummary.Reading? in
            guard load.total > 0 else { return nil }
            return .usage(load.usage, [
                (localizedString("App"), load.app / load.total, self.summaryColor("appColor", .secondBlue)),
                (localizedString("Wired"), load.wired / load.total, self.summaryColor("wiredColor", .secondOrange)),
                (localizedString("Compressed"), load.compressed / load.total, self.summaryColor("compressedColor", .pink)),
                (localizedString("Free"), load.free / load.total, self.summaryColor("freeColor", .lightGray))
            ])
        }
        let points = history?.points("usage") ?? self.loadHistory.snapshot()
        return PreviewSummary(reading: reading, primary: (points, self.summaryColor("chartColor", .systemAccent)))
    }

    func processCallback(_ list: [TopProcess]) {
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let color = summaryColor("chartColor", .systemAccent)
        updateProcesses(list) { process in
            let usage = Units(bytes: Int64(process.usage)).getReadableMemory(style: .memory)
            return ([usage], ColorValue(total > 0 ? process.usage / total : 0, color: color))
        }
    }

    func loadCallback(_ value: RAM_Usage) {
        let date = Date()
        latestLoad = value
        loadHistory.append(DoubleValue(value.usage, at: date))
        let pressure = value.pressure.percentage.map { Double($0) / 100 }
        pressureHistory.append(pressure.map { DoubleValue($0, at: date) })
        swapHistory.append(DoubleValue(value.swap.used, at: date))
        var fields = ["usage": value.usage, "swap": value.swap.used]
        fields["pressure"] = pressure
        minutes.append(fields, at: date)
        readingsChanged()
    }

    override func detail(history: PreviewHistory?) -> AnyView {
        AnyView(MemoryDetail(source: self, history: history))
    }
}
