//
//  Chart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 17/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

internal func scaleValue(scale: Scale = .linear, value: Double, maxValue: Double, zeroValue: Double, maxHeight: CGFloat, limit: Double) -> CGFloat {
    var value = value
    // All points in the series must share the same denominator, including
    // FPS and temperature curves that cross the 100 mark.
    if scale == .none { return max(0, value) / max(1, maxValue) * maxHeight }
    var localMaxValue = maxValue

    switch scale {
    case .square:
        if value > 0 {
            value = sqrt(value)
        }
        if localMaxValue > 0 {
            localMaxValue = sqrt(maxValue)
        }
    case .cube:
        if value > 0 {
            value = cbrt(value)
        }
        if localMaxValue > 0 {
            localMaxValue = cbrt(maxValue)
        }
    case .logarithmic:
        if value > 0 {
            value = log(value/zeroValue)
        }
        if localMaxValue > 0 {
            localMaxValue = log(maxValue/zeroValue)
        }
    case .fixed:
        if value > limit {
            value = limit
        }
        localMaxValue = limit
    default: break
    }

    if value < 0 {
        value = 0
    }
    if localMaxValue <= 0 {
        localMaxValue = 1
    }

    return (maxHeight * value) / localMaxValue
}

public final class LineChartData {
    private let lock = NSLock()
    private var points: [DoubleValue?] = []
    private var limit: Int
    private var head: Int = 0
    private var minimumInterval: TimeInterval = .infinity

    public init(capacity: Int) {
        self.limit = max(capacity, 2)
    }

    public var capacity: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.limit
    }

    public func snapshot() -> [DoubleValue?] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.orderedPointsLocked()
    }

    public func append(_ value: DoubleValue?) {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard limit > 0 else { return }

        // The smallest observed interval bounds the median from below.
        // A normal three-second sensor tick need not sort hundreds of deltas.
        if let value, !points.isEmpty, let last = points[head == 0 ? points.count - 1 : head - 1] {
            let gap = value.ts.timeIntervalSince(last.ts)
            if gap >= 2.0, gap > minimumInterval * 1.5,
               let typical = typicalIntervalLocked(), gap > typical * 1.5 {
                let missing = min(Int((gap / typical).rounded()) - 1, limit - 1)
                for _ in 0..<missing { writeLocked(nil) }
            } else if gap > 0 {
                minimumInterval = min(minimumInterval, gap)
            }
        }

        writeLocked(value?.value.isFinite == true ? value : nil)
    }

    // Do not allocate 600 empty slots up front for every sensor and disk.
    // Stop geometric array growth before it would overshoot the ring size.
    private func writeLocked(_ value: DoubleValue?) {
        if points.count < limit {
            if points.count == limit / 2 { points.reserveCapacity(limit) }
            points.append(value)
        } else {
            points[head] = value
            head = (head + 1) % limit
        }
    }

    public func clear() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.points = []
        self.minimumInterval = .infinity
        self.head = 0
    }

    public func resize(_ capacity: Int) {
        let capacity = max(capacity, 2)
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.limit != capacity else { return }
        self.points = Array(orderedPointsLocked().suffix(min(capacity, points.count)))
        self.limit = capacity
        self.head = 0
    }

    public func setPoints(_ points: [DoubleValue?]) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.points = points
        self.limit = points.count
        self.minimumInterval = 0
        self.head = 0
    }

    private func orderedPointsLocked() -> [DoubleValue?] {
        let n = self.points.count
        if n < limit { return Array(repeating: nil, count: limit - n) + points }
        var result: [DoubleValue?] = []
        result.reserveCapacity(n)
        for i in 0..<n {
            result.append(self.points[(self.head + i) % n])
        }
        return result
    }

    private func typicalIntervalLocked() -> TimeInterval? {
        var deltas: [TimeInterval] = []
        var prev: Date?
        let n = self.points.count
        for i in 0..<n {
            let p = self.points[(self.head + i) % n]
            if let p {
                if let prev {
                    let d = p.ts.timeIntervalSince(prev)
                    if d > 0 { deltas.append(d) }
                }
                prev = p.ts
            } else {
                prev = nil
            }
        }
        deltas.sort()
        minimumInterval = deltas.first ?? .infinity
        guard deltas.count >= 2 else { return nil }
        return deltas[deltas.count / 2]
    }

}

public final class NetworkChartData {
    let input: LineChartData
    let output: LineChartData

    public init(capacity: Int) {
        self.input = LineChartData(capacity: capacity)
        self.output = LineChartData(capacity: capacity)
    }

    public func append(upload: Double?, download: Double?, at date: Date = Date()) {
        self.input.append(download.map { DoubleValue($0, at: date) })
        self.output.append(upload.map { DoubleValue($0, at: date) })
    }

    public func snapshot() -> (upload: [DoubleValue?], download: [DoubleValue?]) {
        (self.output.snapshot(), self.input.snapshot())
    }

    public func clear() {
        self.input.clear()
        self.output.clear()
    }

    public func resize(_ capacity: Int) {
        self.input.resize(capacity)
        self.output.resize(capacity)
    }
}

public final class GridChartData {
    private let lock = NSLock()
    private var values: [DoubleValue?]

    public init(capacity: Int) {
        self.values = Array(repeating: nil, count: max(capacity, 1))
    }

    public func snapshot() -> [DoubleValue?] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values
    }

    public func reset() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.values = Array(repeating: nil, count: self.values.count)
    }

    public func append(_ value: Bool, at date: Date = Date()) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.values.removeFirst()
        self.values.append(DoubleValue(value ? 1 : 0, at: date))
    }
}

public func readingPercent(_ value: Double) -> String {
    value.isFinite ? String(format: "%.0f%%", value * 100) : "—"
}

public struct UsageRing: View {
    private let summary: PreviewSummary?

    public init(_ summary: PreviewSummary?) {
        self.summary = summary
    }

    public var body: some View {
        if case let .usage(usage, parts) = summary?.reading {
            Canvas { context, size in
                var start = -90.0
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for part in parts where part.fraction.isFinite && part.fraction > 0 {
                    let end = min(270, start + 360 * part.fraction)
                    var arc = Path()
                    arc.addArc(center: center, radius: size.width * 0.43,
                               startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
                    context.stroke(arc, with: .color(part.color), lineWidth: size.width * 0.13)
                    start = end
                }
            }
            .frame(width: 94, height: 94)
            .overlay { Text(readingPercent(usage)).font(.title2.weight(.medium)) }
            .help(parts.map { "\($0.label) \(readingPercent($0.fraction))" }.joined(separator: "\n"))
        }
    }
}

/// A nil sample ends the current path so missing readings remain visible as
/// gaps. Mirrored series use the same scale, sample count and cursor.
public struct ReadingChart: View {
    private let first: PreviewSummary.Series
    private let second: PreviewSummary.Series?
    private let scale: Scale
    private let limit: Double
    private let format: (Double) -> String
    private let legend: Bool
    @State private var cursor: CGFloat?
    @State private var paused: [PreviewSummary.Series]?

    public init(_ points: [DoubleValue?], color: Color = SColor.systemAccent.color, secondary: PreviewSummary.Series? = nil,
                scale: Scale = .none, limit: Double = 1, legend: Bool = true,
                format: @escaping (Double) -> String = readingPercent) {
        first = (points, color)
        second = secondary
        self.scale = scale
        self.limit = limit
        self.legend = legend
        self.format = format
    }

    private var series: [PreviewSummary.Series] {
        if let paused { return paused }
        return second.map { [first, $0] } ?? [first]
    }

    public var body: some View {
        let samples = series
        let maximum = samples.reduce(0.0) { largest, series in
            series.points.reduce(largest) { max($0, $1?.value ?? 0) }
        }
        VStack(spacing: 3) {
            GeometryReader { proxy in
                Canvas { context, size in
                    for row in 0...4 {
                        let y = size.height * CGFloat(row) / 4
                        let rect = CGRect(x: 0, y: y, width: size.width, height: 1)
                        context.fill(Path(rect), with: .color(.secondary.opacity(0.13)))
                    }
                    for (index, series) in samples.enumerated() {
                        draw(series, in: &context, size: size, maximum: maximum, flipped: index > 0)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let cursor {
                        let x = cursor * proxy.size.width
                        Rectangle().fill(.secondary).frame(width: 1).offset(x: x)
                        tooltip(samples, at: cursor)
                            .frame(maxWidth: .infinity, alignment: cursor < 0.5 ? .trailing : .leading)
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location): cursor = min(1, max(0, location.x / max(1, proxy.size.width)))
                    case .ended: cursor = nil
                    }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    if paused == nil { paused = samples }
                    cursor = min(1, max(0, value.location.x / max(1, proxy.size.width)))
                }.onEnded { _ in paused = nil })
            }
            if legend {
                HStack {
                    if let date = samples[0].points.lazy.compactMap({ $0?.ts }).first {
                        Text(date, style: .time)
                    }
                    Spacer()
                    Text(format(maximum))
                    Spacer()
                    if let date = samples[0].points.lazy.compactMap({ $0?.ts }).last {
                        Text(date, style: .time)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func draw(_ series: PreviewSummary.Series, in context: inout GraphicsContext, size: CGSize,
                      maximum: Double, flipped: Bool) {
        let points = series.points
        let color = series.color
        let base = second == nil ? size.height : size.height / 2
        let step = size.width / CGFloat(max(1, points.count - 1))
        var path = Path()
        var start: CGPoint?
        var last = CGPoint.zero
        func finish() {
            guard let start else { return }
            if start == last {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 2, y: last.y - 2, width: 4, height: 4)), with: .color(color))
                return
            }
            context.stroke(path, with: .color(color), lineWidth: 1.5)
            path.addLine(to: CGPoint(x: last.x, y: base))
            path.addLine(to: CGPoint(x: start.x, y: base))
            path.closeSubpath()
            context.fill(path, with: .color(color.opacity(0.17)))
        }
        for (i, sample) in points.enumerated() {
            guard let sample, sample.value.isFinite else {
                if start != nil { finish(); start = nil; path = Path() }
                continue
            }
            let height = scaleValue(scale: scale, value: sample.value, maxValue: maximum,
                                    zeroValue: second == nil ? 0.01 : 256, maxHeight: base, limit: limit)
            let point = CGPoint(x: step * CGFloat(i), y: base + (flipped ? height : -height))
            if start == nil { start = point; path.move(to: point) } else { path.addLine(to: point) }
            last = point
        }
        finish()
    }

    @ViewBuilder private func tooltip(_ data: [PreviewSummary.Series], at position: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(data.indices, id: \.self) { index in
                let points = data[index].points
                let i = Int((position * CGFloat(max(0, points.count - 1))).rounded())
                if points.indices.contains(i), let point = points[i] {
                    HStack(spacing: 4) {
                        Circle().fill(data[index].color).frame(width: 7, height: 7)
                        Text(format(point.value))
                        Text(point.ts, format: .dateTime.hour().minute().second()).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .font(.caption)
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
        .allowsHitTesting(false)
    }
}

public extension PreviewWrapper {
    @MainActor @ViewBuilder func historyChart(_ summary: PreviewSummary?,
                                             format: @escaping (Double) -> String = readingPercent) -> some View {
        if let summary {
            let count = 1440
            let first = summary.reversed ? summary.secondary ?? summary.primary : summary.primary
            let second = summary.reversed ? summary.primary : summary.secondary
            let other: PreviewSummary.Series? = second.map { (Array($0.points.suffix(count)), $0.color) }
            ReadingChart(Array(first.points.suffix(count)), color: first.color, secondary: other, format: format)
                .frame(height: 140)
        }
    }
}
