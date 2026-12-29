//
//  detail.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

struct CPUDetail: View {
    @ObservedObject var source: Preview
    let summary: PreviewSummary?

    private var uptime: String? {
        let formatter = DateComponentsFormatter()
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .hour, .minute]
        return SystemKit.shared.device.bootDate.flatMap { formatter.string(from: $0, to: Date()) }
    }

    private var cpu: cpu_s? { SystemKit.shared.device.info.cpu }
    private var frequency: CPU_Frequency? { source.frequencyReader?.value ?? source.frequency }
    private var efficiency: Color { source.summaryColor("eCoresColor", .teal) }
    private var performance: Color { source.summaryColor("pCoresColor", .indigo) }
    private var superCore: Color { source.summaryColor("sCoresColor", .orange) }

    var body: some View {
        VStack(spacing: 8) {
            ReadingSection {
                if let name = cpu?.name {
                    Text(verbatim: name).font(.headline)
                    HStack(spacing: 12) {
                        if let count = cpu?.eCores {
                            Text("\(localizedString("Efficiency cores")) \(count)").foregroundStyle(efficiency)
                        }
                        if let count = cpu?.pCores {
                            Text("\(localizedString("Performance cores")) \(count)").foregroundStyle(performance)
                        }
                        if let count = cpu?.sCores {
                            Text("\(localizedString("Super cores")) \(count)").foregroundStyle(superCore)
                        }
                    }
                    .font(.caption)
                }
                HStack(spacing: 16) {
                    UsageRing(summary)
                    VStack(spacing: 4) {
                        MetricRow("Temperature", source.temperatureReading.map { temperature($0) })
                        MetricRow("Frequency", frequency?.value.map { String(format: "%.2f GHz", $0 / 1000) })
                        MetricRow("Uptime", uptime)
                    }
                }
            }
            ReadingSection("Usage history") {
                source.historyChart(summary)
            }
            ReadingSection("Load per core") { cores }
            if let load = source.latestLoad {
                ReadingSection("Details") {
                    MetricRow("System", readingPercent(load.systemLoad), color: source.summaryColor("systemColor", .secondRed))
                    MetricRow("User", readingPercent(load.userLoad), color: source.summaryColor("userColor", .secondBlue))
                    MetricRow("Idle", readingPercent(load.idleLoad), color: source.summaryColor("idleColor", .lightGray))
                    if let value = load.usageECores { MetricRow("Efficiency cores", readingPercent(value), color: efficiency) }
                    if let value = load.usagePCores { MetricRow("Performance cores", readingPercent(value), color: performance) }
                    if let value = load.usageSCores { MetricRow("Super cores", readingPercent(value), color: superCore) }
                    if let limit = source.limit {
                        MetricRow("Scheduler limit", "\(limit.scheduler)%")
                        MetricRow("Speed limit", "\(limit.speed)%")
                    }
                }
            }
            HStack(alignment: .top) {
                ReadingSection("Average load") {
                    MetricRow("1 minute", source.average.map { String($0.load1) })
                    MetricRow("5 minutes", source.average.map { String($0.load5) })
                    MetricRow("15 minutes", source.average.map { String($0.load15) })
                }
                if let frequency {
                    ReadingSection("Frequency") {
                        MetricRow("All cores", frequency.value.map { "\(Int($0)) MHz" })
                        if let v = frequency.eCore { MetricRow("Efficiency cores", "\(Int(v)) MHz", color: efficiency) }
                        if let v = frequency.pCore { MetricRow("Performance cores", "\(Int(v)) MHz", color: performance) }
                        if let v = frequency.sCore { MetricRow("Super cores", "\(Int(v)) MHz", color: superCore) }
                    }
                }
            }
            source.processes()
        }
    }

    private func coreInfo(_ index: Int) -> (String, Color) {
        let type = cpu?.cores?.first { Int($0.id) == index }?.type
        let count = cpu?.cores?.filter { $0.type == type && Int($0.id) <= index }.count ?? index + 1
        switch type {
        case .efficiency: return ("\(localizedString("Efficiency core")) \(count)", efficiency)
        case .performance: return ("\(localizedString("Performance core")) \(count)", performance)
        case .super: return ("\(localizedString("Super core")) \(count)", superCore)
        default: return ("\(localizedString("Core")) \(index + 1)", .accentColor)
        }
    }

    @ViewBuilder private var cores: some View {
        let loads = source.latestLoad?.usagePerCore ?? []
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(loads.indices, id: \.self) { index in
                let (title, color) = coreInfo(index)
                VStack(spacing: 2) {
                    HStack { Text(title); Spacer(); Text(readingPercent(loads[index])) }
                    ProgressView(value: max(0, min(1, loads[index]))).tint(color)
                }
            }
        }
    }
}
