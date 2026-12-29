//
//  detail.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

struct NetworkDetail: View {
    @ObservedObject var source: Preview
    let history: PreviewHistory?

    private var upload: Color { source.summaryColor("uploadColor", .secondRed) }
    private var download: Color { source.summaryColor("downloadColor", .secondBlue) }

    var body: some View {
        let summary = source.summary(history: history)
        VStack(spacing: 8) {
            ReadingSection {
                if case let .traffic(up, down) = summary?.reading {
                    HStack(spacing: 8) {
                        rate("Uploading", "arrow.up", up, upload)
                        Divider().frame(height: 38)
                        rate("Downloading", "arrow.down", down, download)
                    }
                }
                source.historyChart(summary) {
                    Units(bytes: Int64($0)).getReadableSpeed(base: source.base, unit: source.speedUnit)
                }
            }
            if let usage = source.latestUsage {
                ReadingSection {
                    HStack {
                        Text(localizedString("Details")).font(.headline)
                        Spacer()
                        Button {
                            NotificationCenter.default.post(name: .resetTotalNetworkUsage, object: nil)
                        } label: {
                            Label(localizedString("Reset"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .labelStyle(.iconOnly)
                        .help(localizedString("Reset"))
                    }
                    MetricRow("Status", localizedString(usage.status ? "Online" : "Offline"),
                              color: usage.status ? .green : .red)
                    MetricRow("Total upload", Units(bytes: usage.total.upload).getReadableMemory(), color: upload)
                    MetricRow("Total download", Units(bytes: usage.total.download).getReadableMemory(), color: download)
                    if let date = usage.lastReset {
                        Text(localizedString("Last reset", date.formatted())).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                interface(usage)
                addresses(usage)
            }
            source.processes(columns: [("Downloading", download), ("Uploading", upload)])
        }
    }

    private func rate(_ title: String, _ icon: String, _ reading: PreviewSummary.Rate, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Label(localizedString(title), systemImage: icon).foregroundStyle(color)
            Text("\(reading.value) \(reading.unit)").font(.title3.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }

    private func interface(_ value: Network_Usage) -> some View {
        ReadingSection {
            Text(localizedString("Interface")).font(.headline)
            if let device = value.interface {
                MetricRow("Interface", "\(device.displayName) (\(device.BSDName))")
                MetricRow("Status", localizedString(device.status ? "Up" : "Down"),
                          color: device.status ? .green : .red)
                MetricRow("Physical address", device.address)
            }
            MetricRow("Connection type", value.connectionType?.rawValue.capitalized)
            if value.connectionType == .wifi {
                let wifi = value.wifiDetails
                MetricRow("Wi-Fi standard", wifi.standard)
                if let security = wifi.security { MetricRow("Security", security) }
                if let channel = wifi.channel {
                    MetricRow("Channel", [channel, wifi.channelBand, wifi.channelWidth].compactMap { $0 }.joined(separator: ", "))
                }
                if let rssi = wifi.RSSI { MetricRow("Signal", "\(rssi) dBm") }
                if let noise = wifi.noise { MetricRow("Noise", "\(noise) dBm") }
            }
            MetricRow("Link speed", value.interface.map { "\(Int($0.transmitRate.rounded())) Mbps" })
        }
    }

    private func addresses(_ value: Network_Usage) -> some View {
        ReadingSection("Address") {
            MetricRow("Local IP", [value.laddr.v4, value.laddr.v6].compactMap { $0 }.joined(separator: "\n"))
            if !value.dns.isEmpty { MetricRow("DNS Server", value.dns.joined(separator: "\n")) }
        }
    }
}
