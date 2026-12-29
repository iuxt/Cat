//
//  detail.swift
//  GPU
//
//  Created by Serhiy Mytrovtsiy on 17/08/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

struct GPUDetail: View {
    @ObservedObject var source: Preview
    let history: PreviewHistory?

    var body: some View {
        VStack(spacing: 8) {
            if let gpu = source.latestLoad {
                let summary = source.summary(history: history)
                ReadingSection {
                    Text(gpu.model).font(.headline)
                    if let cores = gpu.cores {
                        Text(localizedString("Number of cores", String(cores))).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 16) {
                        UsageRing(summary)
                        VStack(spacing: 4) {
                            MetricRow("ANE utilization", gpu.aneText)
                            MetricRow("Memory usage", gpu.memoryText)
                            MetricRow("FPS", gpu.fpsText)
                        }
                    }
                }
                ReadingSection("GPU utilization") {
                    source.historyChart(summary)
                }
                if gpu.memory != nil {
                    ReadingSection("Memory usage history") {
                        let points = history?.points("\(gpu.id).memory") ?? source.memoryHistory.snapshot()
                        ReadingChart(points, scale: .linear) {
                            Units(bytes: Int64($0)).getReadableMemory(style: .memory)
                        }
                        .frame(height: 130)
                    }
                }
                if gpu.aneUtilization != nil {
                    ReadingSection("ANE utilization") {
                        ReadingChart(history?.points("\(gpu.id).ane") ?? source.aneHistory.snapshot()).frame(height: 130)
                    }
                }
                if gpu.fps != nil {
                    ReadingSection("FPS") {
                        ReadingChart(history?.points("\(gpu.id).fps") ?? source.fpsHistory.snapshot(),
                                     scale: .linear, format: { String(format: "%.0f FPS", $0) })
                        .frame(height: 130)
                    }
                }
            } else {
                Text(localizedString("Unavailable")).foregroundStyle(.secondary)
            }
            #if arch(arm64)
            source.processes()
            #endif
        }
    }
}
