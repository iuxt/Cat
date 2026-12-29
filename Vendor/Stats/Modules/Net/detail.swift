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
    @Environment(\.openURL) private var openURL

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
            if source.connectivityEnabled {
                connectivity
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

    private var connectivity: some View {
        let check = source.latestConnectivity
        return ReadingSection("Connectivity history") {
            ConnectivityGrid(points: source.connectivityHistory.snapshot(), columns: 50)
                .frame(height: 54)
            MetricRow("Internet connection", check.map { localizedString($0.status ? "Online" : "Offline") },
                      color: check.map { $0.status ? .green : .red })
            if let check, check.status {
                HStack {
                    MetricRow("Latency", "\(Int(check.latency)) ms")
                    Divider().frame(height: 14)
                    MetricRow("Jitter", "\(Int(check.jitter)) ms")
                }
            }
        }
    }

    private func interface(_ value: Network_Usage) -> some View {
        ReadingSection {
            Text(localizedString("Interface")).font(.headline)
            let wifi = value.wifiDetails
            if value.connectionType == .wifi {
                if let access = value.wifiLocationAuthorization, access != .authorized {
                    Button(localizedString(access == .notDetermined ? "Allow access to Wi-Fi details" : "Open Location Settings")) {
                        source.locationPermissionAction? {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                                openURL(url)
                            }
                        }
                    }
                    .controlSize(.small)
                }
                MetricRow("Network", wifi.ssid)
            }
            if let device = value.interface {
                MetricRow("Interface", "\(device.displayName) (\(device.BSDName))")
                MetricRow("Status", localizedString(device.status ? "Up" : "Down"),
                          color: device.status ? .green : .red)
                MetricRow("Physical address", device.address)
            }
            MetricRow("Connection type", value.connectionType?.rawValue.capitalized)
            if value.connectionType == .wifi {
                if let bssid = wifi.bssid { MetricRow("BSSID", bssid) }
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
        ReadingSection {
            HStack {
                Text(localizedString("Address")).font(.headline)
                Spacer()
                if source.publicIPEnabled {
                    Button {
                        NotificationCenter.default.post(name: .refreshPublicIP, object: nil)
                    } label: {
                        Label(localizedString("Refresh"), systemImage: "arrow.clockwise")
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(localizedString("Refresh"))
                }
            }
            MetricRow("Local IP", [value.laddr.v4, value.laddr.v6].compactMap { $0 }.joined(separator: "\n"))
            if source.publicIPEnabled {
                let country = value.raddr.countryCode.map { code -> String in
                    if Store.shared.bool(key: "Network_emojiCC", defaultValue: true), let flag = countryFlag(code) {
                        return " " + flag
                    }
                    return " (\(code))"
                } ?? ""
                let addresses = [value.raddr.v4, value.raddr.v6].compactMap { $0 }.map { $0 + country }
                MetricRow("Public IP", addresses.isEmpty ? nil : addresses.joined(separator: "\n"))
            }
            if !value.dns.isEmpty { MetricRow("DNS Server", value.dns.joined(separator: "\n")) }
        }
    }
}

private struct ConnectivityGrid: View {
    let points: [DoubleValue?]
    let columns: Int
    @State private var selected: Int?

    var body: some View {
        let rows = max(1, points.count / columns)
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(columns)
            let height = proxy.size.height / CGFloat(rows)
            Canvas { context, _ in
                for (index, point) in points.enumerated() {
                    let x = CGFloat(index % columns) * width
                    let y = CGFloat(index / columns) * height
                    let rect = CGRect(x: x, y: y, width: width, height: height).insetBy(dx: 1, dy: 1)
                    let color: Color = point.map { $0.value == 1 ? .green : .red } ?? .secondary.opacity(0.15)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }
            .overlay {
                if let selected, points.indices.contains(selected), let point = points[selected] {
                    Text(point.ts, format: .dateTime.hour().minute().second())
                        .padding(3).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
                        .allowsHitTesting(false)
                }
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase, width > 0, height > 0 {
                    selected = Int(point.y / height) * columns + Int(point.x / width)
                } else {
                    selected = nil
                }
            }
        }
    }
}
