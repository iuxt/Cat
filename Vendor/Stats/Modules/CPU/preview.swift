//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 09/03/2026
//  Using Swift 6.0
//  Running on macOS 26.3
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

final class Preview: PreviewWrapper {
    weak var frequencyReader: FrequencyReader?
    let chartHistory = LineChartData(capacity: 600)
    var latestLoad: CPU_Load?
    var average: CPU_AverageLoad?
    var limit: CPU_Limit?
    var temperatureReading: Double?
    var frequency: CPU_Frequency?

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        let reading = self.latestLoad.map { load in
            PreviewSummary.Reading.usage(load.totalUsage, [
                (localizedString("System"), load.systemLoad, self.summaryColor("systemColor", .secondRed)),
                (localizedString("User"), load.userLoad, self.summaryColor("userColor", .secondBlue)),
                (localizedString("Idle"), load.idleLoad, self.summaryColor("idleColor", .lightGray))
            ])
        }
        let points = history?.points("usage") ?? self.chartHistory.snapshot()
        return PreviewSummary(reading: reading, primary: (points, self.summaryColor("chartColor", .systemAccent)))
    }

    func processCallback(_ list: [TopProcess]?) {
        let color = summaryColor("chartColor", .systemAccent)
        updateProcesses(list ?? []) { ([String(format: "%.1f%%", $0.usage)], ColorValue($0.usage / 100, color: color)) }
    }

    func loadCallback(_ value: CPU_Load) {
        let sample = DoubleValue(value.totalUsage)
        latestLoad = value
        chartHistory.append(sample)
        minutes.append(["usage": value.totalUsage], at: sample.ts)
        readingsChanged()
    }

    func temperatureCallback(_ value: Double?) {
        temperatureReading = value
        readingsChanged()
    }

    func frequencyCallback(_ value: CPU_Frequency?) {
        frequency = value
        readingsChanged()
    }

    func limitCallback(_ value: CPU_Limit?) {
        limit = value
        readingsChanged()
    }

    func averageCallback(_ value: CPU_AverageLoad?) {
        average = value
        readingsChanged()
    }

    override func detail(history: PreviewHistory?) -> AnyView {
        AnyView(CPUDetail(source: self, summary: summary(history: history)))
    }
}
