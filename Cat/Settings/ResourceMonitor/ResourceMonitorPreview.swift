import AppKit
import Kit
import SwiftUI

/// The compact preview uses existing samples without starting the detail readers.
struct ResourceMonitorPreview: View {
    let kind: ResourceMonitorKind
    let module: any ResourceMonitorModule
    @State private var hours = 0
    @Environment(\.isSettingsWindowVisible) private var windowVisible

    private var rangeKey: String { "\(kind.rawValue)_previewRange" }

    private func title(for summary: PreviewSummary) -> String {
        switch kind {
        case .cpu: AppLocalization.localized("Usage history")
        case .gpu: Kit.localizedString("GPU utilization")
        case .sensors:
            if case .sensors(let readings) = summary.reading, let first = readings.first {
                first.label
            } else {
                Kit.localizedString("History")
            }
        case .memory: Kit.localizedString("Memory usage history")
        case .network: AppLocalization.localized("Traffic history")
        case .disk: AppLocalization.localized("Read / Write history")
        }
    }

    private var caption: String {
        switch kind {
        case .cpu, .gpu: AppLocalization.localized("Usage")
        case .disk: AppLocalization.localized("Used space")
        default: Kit.localizedString("Used")
        }
    }

    var body: some View {
        if let source = module.previewView as? Kit.PreviewWrapper {
            GeometryReader { geometry in
                if windowVisible {
                    let width = geometry.size.width
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        if let summary = source.summary(hours: hours, at: tick.date) {
                            HStack(spacing: min(22, width * 0.03)) {
                                reading(summary, diameter: min(108, width * 0.16))
                                    .frame(width: max(218, width * 0.36))
                                Divider()
                                history(summary, date: tick.date)
                            }
                            .frame(maxHeight: .infinity)
                            .font(.callout)
                            .monospacedDigit()
                        } else {
                            unavailable
                        }
                    }
                }
            }
            .frame(height: 138)
            .onAppear {
                let saved = Kit.Store.shared.int(key: rangeKey, defaultValue: 0)
                hours = PreviewHistoryControl.ranges.contains(saved) ? saved : 0
            }
            .onChange(of: hours) { Kit.Store.shared.set(key: rangeKey, value: hours) }
        } else {
            unavailable
        }
    }

    private var unavailable: some View {
        Text(appLocalized: "Unavailable")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 138)
    }

    @ViewBuilder private func reading(_ summary: PreviewSummary, diameter: CGFloat) -> some View {
        switch summary.reading {
        case let .usage(fraction, portions):
            HStack(spacing: 12) {
                ZStack {
                    ForEach(portions.indices, id: \.self) { index in
                        let start = portions.prefix(index).reduce(0) { $0 + $1.fraction }
                        Circle()
                            .trim(from: start, to: start + portions[index].fraction)
                            .stroke(Color(nsColor: portions[index].color), lineWidth: diameter * 0.095)
                            .rotationEffect(.degrees(-90))
                            .padding(diameter * 0.048)
                    }
                    VStack(spacing: 0) {
                        Text(fraction, format: .percent.precision(.fractionLength(0)))
                            .font(.system(size: min(25, diameter * 0.24), weight: .semibold))
                        Text(caption).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: diameter * 0.74)
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
                }
                .frame(width: diameter, height: diameter)
                .accessibilityElement(children: .combine)

                Grid(horizontalSpacing: 7, verticalSpacing: 8) {
                    ForEach(portions.indices, id: \.self) { index in
                        let part = portions[index]
                        GridRow {
                            Circle().fill(Color(nsColor: part.color)).frame(width: 8, height: 8)
                            Text(part.label).foregroundStyle(.secondary).gridColumnAlignment(.leading)
                                .lineLimit(2)
                            Text(part.fraction, format: .percent.precision(.fractionLength(0)))
                                .fontWeight(.medium)
                                .gridColumnAlignment(.trailing)
                                .fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
        case let .traffic(upload, download):
            VStack(spacing: 12) {
                rate(upload, name: "Uploading", icon: "arrow.up", color: summary.primary.color)
                rate(download, name: "Downloading", icon: "arrow.down", color: summary.secondary?.color ?? .systemBlue)
            }
        case let .sensors(readings):
            VStack(spacing: 9) {
                ForEach(readings.indices, id: \.self) { index in
                    HStack(spacing: 7) {
                        if index == 0 {
                            Circle().fill(Color(nsColor: summary.primary.color)).frame(width: 8, height: 8)
                        }
                        Text(readings[index].label).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(readings[index].value)
                            .font(index == 0 ? .title2.weight(.semibold) : .body.weight(.medium))
                            .layoutPriority(1)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        case nil:
            Text(appLocalized: "Waiting…").foregroundStyle(.secondary)
        }
    }

    private func rate(_ rate: PreviewSummary.Rate, name: String, icon: String, color: NSColor) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(Color(nsColor: color)).font(.headline)
                .accessibilityHidden(true)
            Text(Kit.localizedString(name)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(rate.value).font(.title2.weight(.semibold))
            Text(rate.unit).font(.caption)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func history(_ summary: PreviewSummary, date: Date) -> some View {
        let elapsed = hours == 0 ? DateComponents(second: -60) : DateComponents(hour: -hours)
        return VStack(spacing: 5) {
            HStack {
                Text(title(for: summary)).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Picker(Kit.localizedString("Chart history"), selection: $hours) {
                    ForEach(PreviewHistoryControl.ranges, id: \.self) { range in
                        let label = range == 0 ? Kit.localizedString("Live")
                            : Duration.seconds(range * 3600).formatted(.units(allowed: [.hours], width: .wide))
                        Text(label).tag(range)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            if summary.hasHistory(at: date, live: hours == 0) {
                MonitorHistoryChart(summary: summary, date: date, live: hours == 0)
            } else {
                Text(appLocalized: "Waiting…").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text(RelativeDateTimeFormatter().localizedString(from: elapsed))
                Spacer()
                Text(appLocalized: "Now")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

extension PreviewSummary {
    func hasHistory(at date: Date, live: Bool) -> Bool {
        func hasSamples(_ series: Series) -> Bool {
            series.points.reversed().contains { point in
                guard let point, point.value.isFinite else { return false }
                return !live || date.timeIntervalSince(point.ts) <= 60
            }
        }
        return hasSamples(primary) || secondary.map(hasSamples) == true
    }
}

private struct MonitorHistoryChart: View {
    let summary: PreviewSummary
    let date: Date
    let live: Bool

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 4)
            let divisions = summary.secondary == nil ? 3 : 4
            var grid = Path()
            for i in 0...divisions {
                let y = bounds.minY + CGFloat(i) * bounds.height / CGFloat(divisions)
                grid.move(to: CGPoint(x: bounds.minX, y: y))
                grid.addLine(to: CGPoint(x: bounds.maxX, y: y))
            }
            context.stroke(grid, with: .color(.secondary.opacity(0.24)), lineWidth: 0.65)
            draw(summary.primary, down: summary.reversed, in: bounds, context: &context)
            if let secondary = summary.secondary {
                draw(secondary, down: !summary.reversed, in: bounds, context: &context)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ series: PreviewSummary.Series, down: Bool, in bounds: CGRect, context: inout GraphicsContext) {
        // Live samples have variable intervals. Historical samples occupy
        // equally spaced one-minute buckets, including gaps while asleep.
        let start = date.addingTimeInterval(-60)
        let points = series.points.drop { live && ($0?.ts ?? .distantPast) < start }
        let dual = summary.secondary != nil
        // Sensors can exceed 100 (e.g. watts) or dip below zero (battery current).
        // Keep zero in view without applying the utilization chart's 0...1 clamp.
        let lower: Double
        let upper: Double
        if case .sensors = summary.reading {
            let values = points.compactMap { $0?.value }.filter(\.isFinite)
            lower = min(0, values.min() ?? 0)
            upper = max(0, values.max() ?? 0)
        } else {
            lower = 0
            upper = dual ? max(1, points.compactMap { $0?.value }.max() ?? 0) : 1
        }
        let span = upper > lower ? upper - lower : 1
        let origin = dual ? bounds.midY : bounds.maxY
        let height = (down ? 1 : -1) * (dual ? bounds.height / 2 : bounds.height)
        let baseline = origin + height * (-lower / span)
        let color = Color(nsColor: series.color)
        var stroke = Path()
        var fill = Path()
        var first: CGPoint?
        var last: CGPoint?
        var latest: CGPoint?

        func finishSegment() {
            guard let first, let last else { return }
            fill.addLine(to: CGPoint(x: last.x, y: baseline))
            fill.addLine(to: CGPoint(x: first.x, y: baseline))
            fill.closeSubpath()
            if first == last {
                stroke.addEllipse(in: CGRect(x: last.x - 0.75, y: last.y - 0.75, width: 1.5, height: 1.5))
            }
        }

        for (i, sample) in points.enumerated() {
            guard let sample, sample.value.isFinite else {
                finishSegment()
                first = nil
                last = nil
                continue
            }
            let position = live ? sample.ts.timeIntervalSince(start) / 60 : Double(i) / Double(max(1, points.count - 1))
            let point = CGPoint(
                x: bounds.minX + bounds.width * min(1, position),
                y: origin + height * min(1, max(0, (sample.value - lower) / span))
            )
            if first == nil {
                first = point
                stroke.move(to: point)
                fill.move(to: point)
            } else {
                stroke.addLine(to: point)
                fill.addLine(to: point)
            }
            last = point
            latest = point
        }
        finishSegment()
        guard let latest else { return }
        context.fill(fill, with: .linearGradient(
            Gradient(colors: [color.opacity(0.045), color.opacity(0.36)]),
            startPoint: CGPoint(x: 0, y: origin), endPoint: CGPoint(x: 0, y: origin + height)
        ))
        context.stroke(stroke, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        let marker = Path(ellipseIn: CGRect(x: latest.x - 3, y: latest.y - 3, width: 6, height: 6))
        context.fill(marker, with: .color(color))
        context.stroke(marker, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 1.2)
    }
}
