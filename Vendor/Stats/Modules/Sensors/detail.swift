//
//  detail.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 22/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Kit

struct SensorDetail: View {
    @ObservedObject var source: Preview
    let history: PreviewHistory?
    @State private var selectedKey: String?
    @State private var query = ""
    @State private var expanded = Set<String>()
    @State private var sort: Int?
    @State private var ascending = true

    private let headings = ["Min", "Max", "Value"]
    private let widths: CGFloat = 74

    private var temperatures: [SensorReading] {
        let readings = source.readings
        let temperatures = (source.latestUsage ?? []).compactMap { readings[$0.key] }.filter { $0.sensor.type == .temperature }
        let preferred = [
            readings["Average CPU"] ?? temperatures.first { $0.sensor.group == .CPU },
            readings["Average GPU"] ?? temperatures.first { $0.sensor.group == .GPU },
            readings["TB1T"] ?? readings["gas gauge battery"] ?? readings["Average SOC"]
        ].compactMap { $0 }
        return Array((preferred + temperatures.filter { !preferred.contains($0) }).prefix(3))
    }

    private var groups: [(SensorType, [SensorReading])] {
        let sensors = source.latestUsage ?? []
        return sensors.byType.compactMap { type, values in
            var rows = values.compactMap { source.readings[$0.key] }
            if !query.isEmpty, !localizedString(type.rawValue).localizedStandardContains(query) {
                rows = rows.filter { reading in
                    let sensor = reading.sensor
                    return [sensor.displayName, sensor.name, sensor.key].contains { $0.localizedStandardContains(query) }
                }
            }
            guard !rows.isEmpty else { return nil }
            if let sort {
                let path = [\SensorReading.minimum, \.maximum, \.value][sort]
                rows.sort { ascending ? $0[keyPath: path] < $1[keyPath: path] : $0[keyPath: path] > $1[keyPath: path] }
            }
            return (type, rows)
        }
    }

    var body: some View {
        let list = groups
        VStack(spacing: 8) {
            if !temperatures.isEmpty {
                ReadingSection {
                    HStack {
                        ForEach(temperatures, id: \.sensor.key) { reading in
                            VStack(spacing: 3) {
                                Text(reading.sensor.displayName).foregroundStyle(.secondary)
                                Text(reading.sensor.formattedPopupValue).font(.title2)
                                HStack {
                                    Text("\(localizedString("Min")) \(reading.format(reading.minimum))")
                                    Text("\(localizedString("Max")) \(reading.format(reading.maximum))")
                                }
                                .font(.caption)
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            historyPicker
            controls
            if list.isEmpty {
                Text(localizedString("No results")).foregroundStyle(.secondary).padding()
            }
            ForEach(list, id: \.0) { type, readings in
                ReadingSection(type.rawValue) {
                    ForEach(readings, id: \.sensor.key) { reading in
                        sensorRow(reading)
                    }
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            TextField(localizedString("Search"), text: $query)
                .textFieldStyle(.roundedBorder)
            ForEach(headings.indices, id: \.self) { index in
                Button {
                    if sort != index { sort = index; ascending = true }
                    else if ascending { ascending = false }
                    else { sort = nil }
                } label: {
                    HStack(spacing: 2) {
                        if sort == index { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
                        Text(localizedString(headings[index]))
                    }
                    .frame(width: widths, alignment: .trailing)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10)
    }

    @ViewBuilder private var historyPicker: some View {
        let sensors = source.latestUsage ?? []
        let selection = selectedKey.flatMap { source.readings[$0] } ?? temperatures.first
            ?? sensors.first.flatMap { source.readings[$0.key] }
        if let selection {
            ReadingSection("History") {
                Picker(localizedString("Sensor to show"), selection: Binding(
                    get: { selection.sensor.key }, set: { selectedKey = $0 }
                )) {
                    ForEach(sensors.byType, id: \.0) { type, values in
                        Section(localizedString(type.rawValue)) {
                            ForEach(values, id: \.key) { sensor in
                                Text(sensor.displayName).tag(sensor.key)
                            }
                        }
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280, alignment: .leading)
                chart(selection)
            }
        }
    }

    @ViewBuilder private func sensorRow(_ reading: SensorReading) -> some View {
        let sensor = reading.sensor
        Button {
            expanded.formSymmetricDifference([sensor.key])
        } label: {
            HStack(spacing: 6) {
                Image(systemName: expanded.contains(sensor.key) ? "chevron.down" : "chevron.right")
                    .font(.caption2).frame(width: 10).foregroundStyle(.secondary)
                Text(sensor.displayName).lineLimit(1)
                Spacer(minLength: 0)
                Text(reading.format(reading.minimum)).frame(width: widths, alignment: .trailing)
                Text(reading.format(reading.maximum)).frame(width: widths, alignment: .trailing)
                Text(reading.format(reading.value)).frame(width: widths, alignment: .trailing)
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(sensor.key)
        if expanded.contains(sensor.key) { chart(reading) }
    }

    private func chart(_ reading: SensorReading) -> some View {
        let points = history?.points(reading.historyKey) ?? reading.history.snapshot()
        return ReadingChart(points, scale: .linear, legend: true) {
            reading.format($0 * 100)
        }
        .frame(height: 126)
    }
}
