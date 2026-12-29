//
//  preview.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 13/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI
import Combine

/// The settings page reads the same samples as the full preview without
/// creating its views or activating readers for processes and sensors.
public struct PreviewSummary {
    public typealias Portion = (label: String, fraction: Double, color: Color)
    public typealias Rate = (value: String, unit: String)
    public typealias Series = (points: [DoubleValue?], color: Color)

    public enum Reading {
        case usage(Double, [Portion])
        case traffic(upload: Rate, download: Rate)
        case sensors([(label: String, value: String)])
    }

    public let reading: Reading?
    public let primary: Series
    public let secondary: Series?
    public let reversed: Bool

    public init(reading: Reading?, primary: Series, secondary: Series? = nil, reversed: Bool = false) {
        self.reading = reading
        self.primary = primary
        self.secondary = secondary
        self.reversed = reversed
    }
}

// Keep only the chart's numeric samples, grouped into minutes for the Stats
// range picker. No reader snapshots, processes or network addresses go to disk.
public final class PreviewMinutes {
    fileprivate struct Mean {
        var sum: Double = 0
        var count = 0
        mutating func add(_ sample: Double) {
            sum += sample
            count += 1
        }
    }
    // The set of fields usually stays the same for hours. Share the column
    // lookup between minutes, storing only the sums and counts in each row.
    fileprivate struct Row {
        var columns: [String: Int]
        var means: [Mean]

        init(fields: [String: Double], previous: Row?) {
            if let previous, previous.columns.count == fields.count,
               fields.keys.allSatisfy({ previous.columns[$0] != nil }) {
                columns = previous.columns
            } else {
                columns = Dictionary(uniqueKeysWithValues: zip(fields.keys, 0..<fields.count))
            }
            means = Array(repeating: Mean(), count: columns.count)
        }

        mutating func append(_ fields: [String: Double]) {
            for (field, value) in fields where value.isFinite {
                if let index = columns[field] {
                    means[index].add(value)
                } else {
                    // A device can appear mid-minute. Swift copies the lookup
                    // only for this row, leaving previous snapshots intact.
                    columns[field] = means.count
                    means.append(Mean(sum: value, count: 1))
                }
            }
        }
    }
    private var samples: [Int: Row] = [:]
    private var latest: Int?
    public init() {}

    public func append(_ fields: [String: Double], at date: Date) {
        let minute = Int(date.timeIntervalSince1970 / 60)
        if latest != minute {
            if let last = latest {
                if last + 1 == minute {
                    samples.removeValue(forKey: minute - 1440)
                } else {
                    samples = samples.filter { $0.key > minute - 1440 && $0.key <= minute }
                }
            }
            if samples[minute] == nil {
                samples[minute] = Row(fields: fields, previous: latest.flatMap { samples[$0] })
            }
            latest = minute
        }
        samples[minute]?.append(fields)
    }

    func snapshot(hours: Int, minute: Int) -> PreviewHistory {
        PreviewHistory(first: minute - hours * 60 + 1, count: hours * 60, samples: samples)
    }
}

public struct PreviewHistory {
    fileprivate let first: Int
    fileprivate let count: Int
    fileprivate let samples: [Int: PreviewMinutes.Row]
    var start: Date { Date(timeIntervalSince1970: Double(first * 60)) }

    public func points(_ field: String) -> [DoubleValue?] {
        (first..<(first + count)).map { minute in
            guard let row = samples[minute], let column = row.columns[field] else { return nil }
            let mean = row.means[column]
            guard mean.count > 0 else { return nil }
            return DoubleValue(mean.sum / Double(mean.count), at: Date(timeIntervalSince1970: Double(minute * 60)))
        }
    }
}

/// SwiftUI settings previews share the module's readers with the native popup.
/// Only the visible preview needs to redraw when its readings change.
open class PreviewWrapper: ObservableObject {
    public let module: ModuleType
    public let minutes = PreviewMinutes()
    public private(set) var contentLoaded = false
    public private(set) var keyboardShortcut: [UInt16]
    public let objectWillChange = ObservableObjectPublisher()
    private var preferences: AnyCancellable?
    private var previewProcesses: ProcessRows?
    private var replayProcesses: ((ProcessRows) -> Void)?

    public init(_ module: ModuleType) {
        self.module = module
        keyboardShortcut = Store.shared.array(key: "\(module.stringValue)_popup_keyboardShortcut", defaultValue: []) as? [UInt16] ?? []
        preferences = NotificationCenter.default.publisher(for: .popupPreferencesChanged)
            .filter { ($0.object as? String) == module.stringValue }
            .sink { [weak self] _ in self?.readingsChanged() }
    }

    public func setKeyboardShortcut(_ binding: [UInt16]) {
        keyboardShortcut = binding
        Store.shared.set(key: "\(module.stringValue)_popup_keyboardShortcut", value: binding)
        PopupHotKeys.shared.refresh()
    }

    func setVisible(_ visible: Bool) {
        guard contentLoaded != visible else { return }
        contentLoaded = visible
        if visible {
            objectWillChange.send()
        } else {
            previewProcesses?.unlock()
            previewProcesses = nil
        }
    }

    // The compact settings summary reads cached samples on its own timeline.
    // Keep collecting data while hidden, but skip SwiftUI invalidations.
    public func readingsChanged() {
        if contentLoaded { objectWillChange.send() }
    }

    public func summary(hours: Int, at date: Date) -> PreviewSummary? {
        summary(history: history(hours: hours, at: date))
    }

    fileprivate func history(hours: Int, at date: Date) -> PreviewHistory? {
        guard hours > 0 else { return nil }
        return minutes.snapshot(hours: min(hours, 24), minute: Int(date.timeIntervalSince1970 / 60))
    }

    open func summary(history: PreviewHistory?) -> PreviewSummary? { nil }

    public func summaryColor(_ name: String, _ fallback: SColor) -> Color {
        let key = Store.shared.string(key: "\(module.stringValue)_\(name)", defaultValue: fallback.key)
        return SColor.fromString(key, defaultValue: fallback).color
    }

    public func integer(_ name: String, _ fallback: Int) -> Int {
        Store.shared.int(key: "\(module.stringValue)_\(name)", defaultValue: fallback)
    }

    public var numberOfProcesses: Int {
        min(100, max(0, integer("processes", module == .disk ? 5 : 8)))
    }

    public func numberOfProcessesUpdated() {
        replayProcesses = nil
        previewProcesses?.reset(count: numberOfProcesses)
        objectWillChange.send()
    }

    public func updateProcesses<P: Process_p>(_ samples: [P], format: (P) -> ([String], ColorValue?)) {
        // Retain only the latest bounded sample until the preview is shown.
        var fields: [Int: ([String], ColorValue?)] = [:]
        for sample in samples where fields[sample.pid] == nil {
            fields[sample.pid] = format(sample)
        }
        let replay: (ProcessRows) -> Void = { rows in
            rows.update(samples) { fields[$0.pid] ?? ([], nil) }
        }
        replayProcesses = replay
        if let previewProcesses { replay(previewProcesses) }
    }

    private func processRows() -> ProcessRows {
        if let rows = previewProcesses { return rows }
        let rows = ProcessRows(count: numberOfProcesses)
        replayProcesses?(rows)
        previewProcesses = rows
        return rows
    }

    @MainActor @ViewBuilder public func processes(columns: [ProcessHeader] = [("Usage", nil)]) -> some View {
        if numberOfProcesses > 0 {
            ReadingSection("Top processes") {
                PreviewProcessesView(rows: processRows(), columns: columns)
            }
        }
    }

    @MainActor public func content() -> AnyView {
        AnyView(DetailContent(source: self))
    }

    @MainActor open func detail(history: PreviewHistory?) -> AnyView {
        AnyView(EmptyView())
    }
}

struct DetailContent: View {
    @ObservedObject var source: PreviewWrapper
    @State private var hours: Int

    init(source: PreviewWrapper) {
        self.source = source
        let range = source.integer("previewRange", 0)
        _hours = State(initialValue: PreviewHistoryControl.ranges.contains(range) ? range : 0)
    }

    var body: some View {
        VStack(spacing: 12) {
            PreviewHistoryControl(hours: $hours)
                .onChange(of: hours) { _, value in
                    Store.shared.set(key: "\(source.module.stringValue)_previewRange", value: value)
                }
            source.detail(history: source.history(hours: hours, at: Date()))
        }
        .font(.callout)
        .monospacedDigit()
        .frame(maxWidth: .infinity)
        .fixedSize(horizontal: false, vertical: true)
    }
}

public struct PreviewHistoryControl: View {
    public static let ranges = [0, 1, 6, 12, 24]
    @Binding var hours: Int

    public init(hours: Binding<Int>) {
        _hours = hours
    }

    public var body: some View {
        Picker(localizedString("Chart history"), selection: $hours) {
            ForEach(Self.ranges, id: \.self) { hours in
                Text(localizedString(hours == 0 ? "Live" : "\(hours)h")).tag(hours)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .frame(maxWidth: 320)
    }
}

public struct ReadingSection<Content: View>: View {
    private let title: String
    private let content: Content

    public init(_ title: String = "", @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !title.isEmpty {
                Text(localizedString(title)).font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.opacity(0.62), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).strokeBorder(.secondary.opacity(0.14))
                .allowsHitTesting(false)
        }
    }
}

public struct MetricRow: View {
    private let title: String
    private let value: String
    private let color: Color?

    public init(_ title: String, _ value: String?, color: Color? = nil) {
        self.title = title
        self.value = value ?? "—"
        self.color = color
    }

    public var body: some View {
        HStack(spacing: 5) {
            if let color {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            }
            Text(localizedString(title)).foregroundStyle(.secondary)
            Spacer(minLength: 6)
            Text(verbatim: value)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .frame(minHeight: 15)
    }
}
