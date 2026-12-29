//
//  detail.swift
//  Memory
//
//  Created by Serhiy Mytrovtsiy on 18/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

struct MemoryDetail: View {
    @ObservedObject var source: Preview
    let history: PreviewHistory?

    private func memory(_ bytes: Double) -> String {
        Units(bytes: Int64(bytes)).getReadableMemory(style: .memory)
    }

    var body: some View {
        let summary = source.summary(history: history)
        VStack(spacing: 8) {
            if let load = source.latestLoad {
                ReadingSection {
                    HStack(spacing: 16) {
                        UsageRing(summary)
                        VStack(spacing: 4) {
                            MetricRow("Used", memory(load.used))
                            if case let .usage(_, portions) = summary?.reading {
                                Canvas { context, size in
                                    var offset: CGFloat = 0
                                    for part in portions where part.fraction.isFinite && part.fraction > 0 {
                                        let width = size.width * part.fraction
                                        let rect = CGRect(x: offset, y: 0, width: width, height: size.height)
                                        context.fill(Path(rect), with: .color(part.color))
                                        offset += width
                                    }
                                }
                                .frame(height: 7)
                                .clipShape(Capsule())
                            }
                            MetricRow("App", memory(load.app), color: source.summaryColor("appColor", .secondBlue))
                            MetricRow("Wired", memory(load.wired), color: source.summaryColor("wiredColor", .secondOrange))
                            MetricRow("Compressed", memory(load.compressed), color: source.summaryColor("compressedColor", .pink))
                            MetricRow("Free", memory(load.free), color: source.summaryColor("freeColor", .lightGray))
                        }
                    }
                }
                ReadingSection("Usage history") {
                    source.historyChart(summary)
                }
                HStack(alignment: .top) {
                    ReadingSection("Memory pressure") {
                        let color = load.pressure.value.pressureColor()
                        MetricRow(load.pressure.value.rawValue.capitalized, load.pressure.percentage.map { "\($0)%" }, color: color)
                        HStack(spacing: 8) {
                            Gauge(value: (Double(load.pressure.value.number()) + 0.5) / 3) {
                                Text(localizedString("Memory pressure"))
                            }
                            .gaugeStyle(.accessoryCircular)
                            .tint(Gradient(colors: [.green, .yellow, .red]))
                            ReadingChart(history?.points("pressure") ?? source.pressureHistory.snapshot(),
                                         color: color).frame(height: 92)
                        }
                    }
                    ReadingSection("Swap") {
                        MetricRow("Used", "\(memory(load.swap.used)) / \(memory(load.swap.total))")
                        HStack(spacing: 8) {
                            let fraction = load.swap.total > 0 ? min(1, load.swap.used / load.swap.total) : 0
                            Gauge(value: fraction) {
                                Text(localizedString("Swap"))
                            } currentValueLabel: {
                                Text(readingPercent(fraction))
                            }
                            .gaugeStyle(.accessoryCircularCapacity)
                            .tint(source.summaryColor("chartColor", .systemAccent))
                            ReadingChart(history?.points("swap") ?? source.swapHistory.snapshot(),
                                         scale: .linear, format: memory).frame(height: 92)
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            source.processes()
        }
    }
}
