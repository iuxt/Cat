//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 22/04/2026
//  Using Swift 6.0
//  Running on macOS 26.4
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

final class Preview: PreviewWrapper {
    let chartHistory = NetworkChartData(capacity: 600)
    var drives: [drive] = []
    var main: drive?
    var latestActivity = stats()
    var health: [String: smart_t] = [:]
    var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.module.stringValue)_base", defaultValue: DataSizeBase.byte.rawValue)) ?? .byte
    }
    var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.module.stringValue)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        let disk = self.main
        let reading = disk.flatMap { drive -> PreviewSummary.Reading? in
            guard drive.size > 0, drive.free >= 0 else { return nil }
            return .usage(drive.percentage, [
                (localizedString("Used"), drive.percentage, self.summaryColor("mainColor", .secondBlue)),
                (localizedString("Free"), 1 - drive.percentage, SColor.lightGray.color)
            ])
        }
        let id = disk?.uuid ?? ""
        let points: (upload: [DoubleValue?], download: [DoubleValue?])
        if let history {
            points = (history.points("\(id).write"), history.points("\(id).read"))
        } else {
            points = self.chartHistory.snapshot()
        }
        return PreviewSummary(
            reading: reading,
            primary: (points.upload, self.summaryColor("writeColor", .secondRed)),
            secondary: (points.download, self.summaryColor("readColor", .secondBlue)),
            reversed: Store.shared.bool(key: "\(self.module.stringValue)_reverseOrder", defaultValue: false)
        )
    }

    func processCallback(_ list: [Disk_process]) {
        updateProcesses(list) { process in
            let read = Units(bytes: Int64(process.read)).getReadableSpeed(base: process.base, unit: process.speedUnit)
            let write = Units(bytes: Int64(process.write)).getReadableSpeed(base: process.base, unit: process.speedUnit)
            return ([read, write], nil)
        }
    }

    func capacityCallback(_ value: Disks, main: drive?) {
        if main?.uuid != self.main?.uuid {
            latestActivity = stats()
            chartHistory.clear()
        }
        self.main = main
        drives = value.array
        readingsChanged()
    }

    func smartCallback(_ value: Disks) {
        health.removeAll(keepingCapacity: true)
        value.forEach { health[$0.uuid] = $0.smart }
        readingsChanged()
    }

    func activityCallback(_ activity: stats, at date: Date = Date()) {
        guard let id = main?.uuid else { return }
        latestActivity = activity
        let read = activity.read.map(Double.init)
        let write = activity.write.map(Double.init)
        var fields: [String: Double] = [:]
        fields["\(id).read"] = read
        fields["\(id).write"] = write
        minutes.append(fields, at: date)
        chartHistory.append(upload: write, download: read, at: date)
        readingsChanged()
    }

    override func detail(history: PreviewHistory?) -> AnyView {
        AnyView(DiskDetail(source: self, history: history))
    }
}
