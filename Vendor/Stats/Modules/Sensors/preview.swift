//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 23/12/2026.
//  Using Swift 6.0.
//  Running on macOS 27.3.
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

final class Preview: PreviewWrapper {
    private(set) var latestUsage: [Sensor]?
    private(set) var readings: [String: SensorReading] = [:]

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        guard let latestUsage else {
            return PreviewSummary(reading: nil, primary: ([], SColor.systemAccent.color))
        }
        return summary(history: history, selectedKey: latestUsage.selectedKey, fanValue: .preferred)
    }

    func summary(history: PreviewHistory?, selectedKey: String, fanValue: FanValue) -> PreviewSummary? {
        guard let latestUsage, let first = readings[selectedKey], first.sensor.isAvailable else { return nil }
        var displayed = [first]
        for key in ["Average CPU", "Average GPU", "PSTR", "TB1T"] + latestUsage.map(\.key) {
            guard let reading = readings[key], !displayed.contains(reading) else { continue }
            displayed.append(reading)
            if displayed.count == 3 { break }
        }

        let points: [DoubleValue?]
        if fanValue == .rpm || first.sensor.previewsRPM, let rpmHistory = first.rpmHistory {
            points = history?.points(first.rpmKey) ?? rpmHistory.snapshot()
        } else {
            points = history?.points(selectedKey) ?? first.history.snapshot()
        }
        let labels = displayed.map { reading in
            let sensor = reading.sensor
            let value = fanValue == .rpm && sensor.type == .fan ? sensor.formattedPopupValue : reading.format(reading.value)
            return (label: sensor.displayName, value: value)
        }
        return PreviewSummary(reading: .sensors(labels), primary: (points, SColor.systemAccent.color))
    }

    func usageCallback(_ sensors: [Sensor]) {
        let date = Date()
        if let previous = latestUsage, !previous.elementsEqual(sensors, by: { $0.key == $1.key }) {
            let keys = Set(sensors.map(\.key))
            readings = readings.filter { keys.contains($0.key) }
        }
        latestUsage = sensors
        var fields: [String: Double] = [:]
        for sensor in sensors {
            let reading: SensorReading
            if let previous = readings[sensor.key], previous.sensor.previewsRPM == sensor.previewsRPM {
                reading = previous
            } else {
                // A maximum speed may appear or disappear on wake. Rebuild
                // labels, min/max and expanded charts in the correct unit.
                reading = SensorReading(sensor, rpmHistory: readings[sensor.key]?.rpmHistory)
            }
            let sample = DoubleValue(sensor.previewValue / 100, at: date)
            reading.update(sensor, sample: sample)
            readings[sensor.key] = reading
            guard sensor.isAvailable else { continue }
            if !sensor.previewsRPM { fields[sensor.key] = sample.value }
            if let rpmHistory = reading.rpmHistory {
                let rpm = DoubleValue(sensor.value / 100, at: date)
                rpmHistory.append(rpm)
                fields[reading.rpmKey] = rpm.value
            }
        }
        minutes.append(fields, at: date)
        readingsChanged()
    }

    override func detail(history: PreviewHistory?) -> AnyView {
        AnyView(SensorDetail(source: self, history: history))
    }
}

private extension Sensor {
    var previewsRPM: Bool { type == .fan && speedPercentage == nil }
}

final class SensorReading: Equatable {
    private(set) var sensor: Sensor
    private(set) var minimum: Double
    private(set) var maximum: Double
    let history: LineChartData
    // Preserve RPM independently. Rounded percentages cannot recover the
    // original speed, especially for the computed fastest fan.
    let rpmHistory: LineChartData?
    var rpmKey: String { sensor.key + ".rpm" }
    var historyKey: String { sensor.previewsRPM ? rpmKey : sensor.key }

    var value: Double { self.sensor.isAvailable ? self.sensor.previewValue : -.infinity }

    init(_ sensor: Sensor, rpmHistory: LineChartData?) {
        self.sensor = sensor
        let rpm = sensor.type == .fan ? (rpmHistory ?? LineChartData(capacity: 600)) : nil
        self.rpmHistory = rpm
        if sensor.previewsRPM, let rpm {
            self.history = rpm
        } else {
            self.history = LineChartData(capacity: 600)
        }
        self.minimum = .infinity
        self.maximum = -.infinity
    }

    static func == (lhs: SensorReading, rhs: SensorReading) -> Bool {
        lhs === rhs
    }

    func update(_ sensor: Sensor, sample: DoubleValue) {
        self.sensor = sensor
        guard sensor.isAvailable else { return }
        self.minimum = min(self.minimum, self.value)
        self.maximum = max(self.maximum, self.value)
        if !sensor.previewsRPM { self.history.append(sample) }
    }

    func format(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        if self.sensor.speedPercentage != nil { return "\(Int(value.rounded()))%" }
        var sensor = self.sensor
        sensor.isAvailable = true
        sensor.value = value
        return sensor.formattedPopupValue
    }
}
