//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 09/05/2026
//  Using Swift 6.0
//  Running on macOS 26.4
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

final class Preview: PreviewWrapper {
    let chartHistory = NetworkChartData(capacity: 600)
    let connectivityHistory = GridChartData(capacity: 300)
    var latestUsage: Network_Usage?
    var latestConnectivity: Network_Connectivity?
    var locationPermissionAction: ((@escaping () -> Void) -> Void)?
    var connectivityEnabled = false
    var publicIPEnabled = false
    var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.module.stringValue)_base", defaultValue: "byte")) ?? .byte
    }
    var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.module.stringValue)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        let reading = self.latestUsage.map { usage in
            PreviewSummary.Reading.traffic(
                upload: Units(bytes: usage.bandwidth.upload).getReadableTuple(base: self.base, unit: self.speedUnit),
                download: Units(bytes: usage.bandwidth.download).getReadableTuple(base: self.base, unit: self.speedUnit)
            )
        }
        let points = history.map { (upload: $0.points("upload"), download: $0.points("download")) } ?? self.chartHistory.snapshot()
        return PreviewSummary(
            reading: reading,
            primary: (points.upload, self.summaryColor("uploadColor", .secondRed)),
            secondary: (points.download, self.summaryColor("downloadColor", .secondBlue)),
            reversed: Store.shared.bool(key: "\(self.module.stringValue)_reverseOrder", defaultValue: false)
        )
    }

    func processCallback(_ list: [Network_Process]) {
        updateProcesses(list) { process in
            let download = Units(bytes: Int64(process.download)).getReadableSpeed(base: base, unit: speedUnit)
            let upload = Units(bytes: Int64(process.upload)).getReadableSpeed(base: base, unit: speedUnit)
            return ([download, upload], nil)
        }
    }

    func usageCallback(_ value: Network_Usage) {
        let date = Date()
        latestUsage = value
        if !publicIPEnabled { latestUsage?.raddr = Network_addr() }
        chartHistory.append(upload: Double(value.bandwidth.upload), download: Double(value.bandwidth.download), at: date)
        minutes.append(["upload": Double(value.bandwidth.upload), "download": Double(value.bandwidth.download)], at: date)
        readingsChanged()
    }

    func setNetworkOptions(publicIP: Bool, connectivity: Bool) {
        publicIPEnabled = publicIP
        connectivityEnabled = connectivity
        if !publicIP { latestUsage?.raddr = Network_addr() }
        if !connectivity { resetConnectivityView() }
        readingsChanged()
    }

    func resetConnectivityView() {
        latestConnectivity = nil
        connectivityHistory.reset()
        readingsChanged()
    }

    func connectivityCallback(_ value: Network_Connectivity) {
        guard connectivityEnabled else { return }
        latestConnectivity = value
        connectivityHistory.append(value.status)
        readingsChanged()
    }

    override func detail(history: PreviewHistory?) -> AnyView {
        AnyView(NetworkDetail(source: self, history: history))
    }
}
