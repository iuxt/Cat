import Kit
import SwiftUI

/// The compact preview uses existing samples without starting the detail readers.
struct ResourceMonitorPreview: View {
    let kind: ResourceMonitorKind
    let module: any ResourceMonitorModule
    @State private var hours = 0
    @Environment(\.isSettingsWindowVisible) private var windowVisible

    private var rangeKey: String { "\(kind.rawValue)_previewRange" }
    private let previewHeight: CGFloat = 124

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
        if let source = (module as? Kit.Module)?.preview {
            GeometryReader { geometry in
                if windowVisible {
                    let width = geometry.size.width
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        if let summary = source.summary(hours: hours, at: tick.date) {
                            HStack(spacing: min(22, width * 0.03)) {
                                reading(summary)
                                    .frame(width: min(188, max(150, width * 0.25)))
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
            .frame(height: previewHeight)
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
            .frame(maxWidth: .infinity, minHeight: previewHeight)
    }

    @ViewBuilder private func reading(_ summary: PreviewSummary) -> some View {
        switch summary.reading {
        case let .usage(fraction, portions):
            VStack(spacing: 0) {
                metric(caption, value: percent(fraction)) {
                    usageRing(portions)
                }
                Divider()
                if portions.count == 2, kind == .disk || kind == .gpu {
                    // The first portion is already shown as the main reading.
                    let remaining = portions[1]
                    metric(remaining.label, value: percent(remaining.fraction)) {
                        badge(kind == .gpu ? "moon.fill" : "circle.dashed", color: .secondary)
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(portions.indices, id: \.self) { index in
                            let part = portions[index]
                            detail(part.label, value: percent(part.fraction), color: part.color)
                        }
                    }
                    .frame(minHeight: CGFloat(portions.count) * 17)
                    .padding(.top, 4)
                }
            }
        case let .traffic(upload, download):
            let up = metric(Kit.localizedString("Uploading"), value: upload.value, unit: upload.unit) {
                badge("arrow.up", color: summary.primary.color)
            }
            let down = metric(Kit.localizedString("Downloading"), value: download.value, unit: download.unit) {
                badge("arrow.down", color: summary.secondary?.color ?? .blue)
            }
            VStack(spacing: 0) {
                summary.reversed ? down : up
                Divider()
                summary.reversed ? up : down
            }
        case let .sensors(readings):
            if let first = readings.first {
                VStack(spacing: 0) {
                    metric(first.label, value: first.value) {
                        badge("gauge.with.dots.needle.67percent", color: summary.primary.color)
                    }
                    if readings.count > 1 {
                        Divider()
                        VStack(spacing: 0) {
                            ForEach(readings.indices.dropFirst(), id: \.self) { index in
                                detail(readings[index].label, value: readings[index].value)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
            }
        case nil:
            Text(appLocalized: "Waiting…").foregroundStyle(.secondary)
        }
    }

    private func percent(_ value: Double) -> String {
        value.formatted(.percent.precision(.fractionLength(0)))
    }

    private func usageRing(_ portions: [PreviewSummary.Portion]) -> some View {
        ZStack {
            ForEach(portions.indices, id: \.self) { index in
                let start = portions.prefix(index).reduce(0) { $0 + $1.fraction }
                Circle()
                    .trim(from: start, to: start + portions[index].fraction)
                    .stroke(portions[index].color, lineWidth: 4)
                    .rotationEffect(.degrees(-90))
                    .padding(2)
            }
            Image(systemName: kind.symbol).font(.system(size: 14, weight: .medium))
        }
        .frame(width: 34, height: 34)
    }

    private func badge(_ icon: String, color: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 34, height: 34)
            .background(color.opacity(0.12), in: Circle())
    }

    private func metric(_ label: String, value: String, unit: String? = nil, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 11) {
            icon().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .help(label)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value).font(.system(size: 23, weight: .semibold, design: .rounded))
                    if let unit {
                        Text(unit).foregroundStyle(.secondary).fixedSize()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ label: String, value: String, color: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let color {
                Circle().fill(color).frame(width: 7, height: 7).accessibilityHidden(true)
            }
            Text(label).foregroundStyle(.secondary)
                .lineLimit(kind == .sensors ? 2 : 1)
                .help(label)
            Spacer(minLength: 0)
            Text(value).fontWeight(.medium).layoutPriority(1)
        }
        .frame(maxHeight: .infinity)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .accessibilityElement(children: .combine)
    }

    private var rangeMenu: some View {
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

    private var midpoint: DateComponents {
        switch hours {
        case 0: DateComponents(second: -30)
        case 1: DateComponents(minute: -30)
        default: DateComponents(hour: -hours / 2)
        }
    }

    private func historyHeader(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8).help(title)
            Spacer(minLength: 0)
            control()
        }
    }

    private func history(_ summary: PreviewSummary, date: Date) -> some View {
        let elapsed = hours == 0 ? DateComponents(second: -60) : DateComponents(hour: -hours)
        let formatter = RelativeDateTimeFormatter()
        let heading = title(for: summary)
        return VStack(spacing: 5) {
            ViewThatFits(in: .horizontal) {
                historyHeader(heading) { PreviewHistoryControl(hours: $hours).fixedSize() }
                historyHeader(heading) { rangeMenu }
            }
            if summary.hasHistory(at: date, live: hours == 0) {
                MonitorHistoryChart(summary: summary, date: date, live: hours == 0)
            } else {
                Text(appLocalized: "Waiting…").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text(formatter.localizedString(from: elapsed))
                Spacer()
                Text(appLocalized: "Now")
            }
            .overlay {
                Text(formatter.localizedString(from: midpoint))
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
        let color = series.color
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
