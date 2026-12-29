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

import Cocoa

public class StatusBadgeView: NSStackView {
    private var status: Bool?
    private let ok: String
    private let notOk: String
    private let minimumWidth: CGFloat
    private let labelField: NSTextField = LabelField("")

    public override var intrinsicContentSize: CGSize {
        return CGSize(width: max(self.minimumWidth, self.labelField.intrinsicContentSize.width + 8), height: self.bounds.height)
    }

    private var color: CGColor {
        if let status {
            return status ? NSColor.systemGreen.cgColor : NSColor.systemRed.cgColor
        }
        return NSColor.secondaryLabelColor.cgColor
    }
    private var label: String {
        if let status {
            return status ? localizedString(self.ok) : localizedString(self.notOk)
        }
        return ""
    }

    public init(frame: NSRect = NSRect(origin: .zero, size: NSSize(width: 50, height: 14)), _ status: Bool? = nil, ok: String = "Up", notOk: String = "Down") {
        self.status = status
        self.ok = ok
        self.notOk = notOk
        self.minimumWidth = frame.width

        super.init(frame: frame)

        self.orientation = .horizontal
        self.distribution = .fill
        self.spacing = 0
        self.wantsLayer = true
        self.layer?.cornerRadius = 4
        self.layer?.backgroundColor = self.color

        self.labelField.autoresizingMask = [.width, .height]
        self.labelField.alignment = .center
        self.labelField.textColor = .white
        self.labelField.stringValue = self.label
        self.labelField.font = NSFont.systemFont(ofSize: 11, weight: .light)

        self.addArrangedSubview(self.labelField)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setStatus(_ value: Bool?) {
        guard self.status != value else { return }
        self.status = value
        self.labelField.stringValue = self.label
        self.invalidateIntrinsicContentSize()
        self.layer?.backgroundColor = self.color
    }
}

public func previewBadgeRow(_ view: NSStackView?, title: String, status: Bool? = nil, ok: String = "Up", notOk: String = "Down") -> StatusBadgeView {
    let row: NSStackView = NSStackView(frame: NSRect.zero)
    row.heightAnchor.constraint(equalToConstant: 22).isActive = true
    row.orientation = .horizontal
    row.distribution = .fill
    row.spacing = 1

    let labelView: LabelField = LabelField(title)
    labelView.font = NSFont.systemFont(ofSize: 11, weight: .regular)

    let badgeView = StatusBadgeView(status, ok: ok, notOk: notOk)

    row.addArrangedSubview(labelView)
    row.addArrangedSubview(NSView())
    row.addArrangedSubview(badgeView)

    if let view {
        view.addArrangedSubview(row)
    }

    return badgeView
}

public func previewRow(_ view: NSStackView?, space: Bool = true, color: NSColor? = nil, title: String = "", value: String = "") -> ValueField {
    let row: NSStackView = NSStackView(frame: NSRect.zero)
    row.heightAnchor.constraint(equalToConstant: 22).isActive = true
    row.orientation = .horizontal
    row.distribution = .fill
    row.spacing = 1

    if let color {
        let colorView: NSView = NSView()
        colorView.widthAnchor.constraint(equalToConstant: 10).isActive = true
        colorView.heightAnchor.constraint(equalToConstant: 10).isActive = true
        colorView.wantsLayer = true
        colorView.layer?.backgroundColor = color.cgColor
        colorView.layer?.cornerRadius = 2

        row.addArrangedSubview(colorView)
    }

    let labelView: LabelField = LabelField(title)
    labelView.font = NSFont.systemFont(ofSize: 11, weight: .regular)
    let valueView: ValueField = ValueField(value)
    valueView.font = NSFont.systemFont(ofSize: 12, weight: .regular)

    row.addArrangedSubview(labelView)
    if space {
        row.addArrangedSubview(NSView())
    }
    row.addArrangedSubview(valueView)

    if let view {
        view.addArrangedSubview(row)
    }

    return valueView
}

/// The settings page reads the same samples as the full preview without
/// creating its views or activating readers for processes and sensors.
public struct PreviewSummary {
    public typealias Portion = (label: String, fraction: Double, color: NSColor)
    public typealias Rate = (value: String, unit: String)
    public typealias Series = (points: [DoubleValue?], color: NSColor)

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

open class PreviewWrapper: NSStackView {
    public let module: ModuleType
    public private(set) var contentLoaded = false
    public let minutes = PreviewMinutes()

    public init(type: ModuleType) {
        self.module = type
        super.init(frame: .zero)
        self.orientation = .vertical
        self.distribution = .gravityAreas
        self.setHuggingPriority(.required, for: .horizontal)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.spacing = Constants.Settings.margin
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setVisible(_ visible: Bool) {
        guard visible != self.contentLoaded else { return }
        self.contentLoaded = visible
        if visible { self.loadContent() } else { self.unloadContent() }
    }

    open func loadContent() {}
    open func unloadContent() {}

    public func summary(hours: Int, at date: Date) -> PreviewSummary? {
        let minute = Int(date.timeIntervalSince1970 / 60)
        let history = hours > 0 ? self.minutes.snapshot(hours: min(hours, 24), minute: minute) : nil
        return self.summary(history: history)
    }

    open func summary(history: PreviewHistory?) -> PreviewSummary? { nil }

    public func summaryColor(_ name: String, _ fallback: SColor) -> NSColor {
        let key = Store.shared.string(key: "\(self.module.stringValue)_\(name)", defaultValue: fallback.key)
        return SColor.fromString(key, defaultValue: fallback).additional as? NSColor ?? .controlAccentColor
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

public final class PreviewHistoryControl: NSSegmentedControl {
    public static let ranges = [0, 1, 6, 12, 24]
    private let key: String
    private let history: PreviewMinutes
    private let callback: (PreviewHistory?) -> Void
    private var displayedMinute: Int?

    public init(_ module: ModuleType, history: PreviewMinutes, callback: @escaping (PreviewHistory?) -> Void) {
        self.key = "\(module.stringValue)_previewRange"
        self.history = history
        self.callback = callback
        super.init(frame: .zero)
        let ranges = Self.ranges
        self.segmentCount = ranges.count
        self.trackingMode = .selectOne
        for (i, hours) in ranges.enumerated() {
            self.setLabel(localizedString(hours == 0 ? "Live" : "\(hours)h"), forSegment: i)
            self.setTag(hours, forSegment: i)
        }
        let range = Store.shared.int(key: self.key, defaultValue: 0)
        self.selectedSegment = ranges.firstIndex(of: range) ?? 0
        self.controlSize = .small
        self.target = self
        self.action = #selector(self.changeRange)
        self.setContentHuggingPriority(.required, for: .horizontal)
        self.setAccessibilityLabel(localizedString("Chart history"))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateHistory(refresh: true)
    }

    @objc private func changeRange() {
        Store.shared.set(key: self.key, value: self.selectedTag())
        if self.selectedTag() == 0 { self.callback(nil) }
        self.updateHistory(refresh: true)
    }

    public func updateHistory(refresh: Bool = false) {
        let hours = self.selectedTag()
        guard hours > 0, self.window != nil else { return }
        let minute = Int(Date().timeIntervalSince1970 / 60)
        guard refresh || self.displayedMinute != minute else { return }
        self.displayedMinute = minute
        self.callback(history.snapshot(hours: hours, minute: minute))
    }
}
