//
//  Chart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 18/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

/// Common presentation and preference keys for the status item charts.
public class ChartWidget: WidgetWrapper {
    private static let counts = [30, 60, 90, 120]
    var count: Int {
        let saved = Store.shared.int(key: key("historyCount"), defaultValue: 60)
        return Self.counts.contains(saved) ? saved : 60
    }
    var width: CGFloat {
        let base: CGFloat = switch count {
        case 30: 24
        case 90: 42
        case 120: 52
        default: 32
        }
        return type == .networkChart ? base - 2 : base
    }
    private var backgroundDefault: Bool { config["Box"] as? Bool ?? (type != .networkChart) }
    var boxed: Bool { flag("box", backgroundDefault) }
    private var bordered: Bool { flag("frame", type == .networkChart) }
    private var defaultScale: Scale { type == .networkChart ? .linear : .none }
    var scale: Scale { Scale.fromString(choice("scale", defaultScale.key), defaultValue: defaultScale) }
    var gradient: Bool { flag("gradientFill", true) }

    func resizeHistory(_ count: Int) {}

    @MainActor var rangeControls: some View {
        MonitorSection("Chart range") {
            MonitorPicker("Sample count", items: Self.counts.map { KeyValue_t(key: String($0), value: String($0)) },
                          selection: Binding(get: { self.count }, set: { number in
                guard Self.counts.contains(number) else { return }
                Store.shared.set(key: self.key("historyCount"), value: number)
                self.resizeHistory(number)
                self.redraw()
            }))
            MonitorPicker("Scaling", items: Scale.allCases.filter { $0 != .fixed },
                          selection: selection("scale", defaultScale.key))
        }
    }

    @MainActor @ViewBuilder var boxControls: some View {
        MonitorToggle("Show background", isOn: toggle("box", backgroundDefault) { enabled in
            if enabled { Store.shared.set(key: self.key("frame"), value: false) }
        })
        MonitorToggle("Show border", isOn: toggle("frame", type == .networkChart) { enabled in
            if enabled { Store.shared.set(key: self.key("box"), value: false) }
        })
    }

    @MainActor func chart<Content: View>(width: CGFloat, value: Text? = nil,
                                         @ViewBuilder content: () -> Content) -> AnyView {
        let shape = RoundedRectangle(cornerRadius: 2)
        return AnyView(HStack(spacing: Constants.Widget.spacing) {
            if flag("label") { VerticalLabel(title: title) }
            VStack(alignment: .trailing, spacing: 0) {
                if let value { value.font(.system(size: 8)).frame(height: 8) }
                content()
                    .padding(1)
                    .background(.primary.opacity(boxed ? 1 : 0), in: shape)
                    .overlay { shape.strokeBorder(.primary.opacity(bordered || boxed ? 1 : 0), lineWidth: 0.6) }
            }
            .frame(width: width, height: Constants.Widget.chartHeight)
        })
    }
}

/// Render each continuous run separately. A missing counter leaves a gap.
struct WidgetSeries: View {
    let samples: [Double?]
    let color: Color
    let scale: Scale
    let gradient: Bool
    var disk = false
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Canvas { context, size in
            let maximum = samples.compactMap { $0 }.max() ?? 0
            let step = size.width / CGFloat(max(1, samples.count - 1))
            let bottom = CGPoint(x: 0, y: size.height)
            let shading: GraphicsContext.Shading = gradient
                ? .linearGradient(Gradient(colors: [color, color.opacity(0.35)]), startPoint: .zero, endPoint: bottom)
                : .color(color)
            var run = Path()
            var first: CGPoint?
            func finish() {
                guard let start = first, let end = run.currentPoint else { return }
                if start == end {
                    context.fill(Path(ellipseIn: CGRect(x: start.x - 0.5, y: start.y - 0.5, width: 1, height: 1)), with: .color(color))
                } else {
                    context.stroke(run, with: .color(color), lineWidth: 1 / displayScale)
                    run.addLine(to: CGPoint(x: end.x, y: size.height))
                    run.addLine(to: CGPoint(x: start.x, y: size.height))
                    run.closeSubpath()
                    context.fill(run, with: shading)
                }
                run = Path()
                first = nil
            }
            for (index, sample) in samples.enumerated() {
                guard let sample, sample.isFinite else { finish(); continue }
                let height = scaleValue(scale: scale, value: sample, maxValue: maximum, zeroValue: disk ? 256 : 0.01,
                                        maxHeight: size.height, limit: 1)
                let point = CGPoint(x: CGFloat(index) * step, y: max(0, size.height - height))
                if first == nil {
                    first = point
                    run.move(to: point)
                } else {
                    run.addLine(to: point)
                }
            }
            finish()
        }
    }
}

public class LineChart: ChartWidget {
    private var value: Double?
    private var pressure = RAMPressure.normal
    private lazy var history = LineChartData(capacity: count)
    private var defaultColor: String {
        SColor.fromString(config["Color"] as? String ?? SColor.systemAccent.key).key
    }
    private var defaultValue: Bool { config["Value"] as? Bool ?? false }

    public init(title: String, config: NSDictionary) {
        super.init(.lineChart, title: title, config: config)
    }

    public func setValue(_ newValue: Double?) {
        value = newValue.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        if let value { history.append(DoubleValue(value)) } else { history.clear() }
        redraw()
    }

    public func setPressure(_ level: RAMPressure) {
        guard pressure != level else { return }
        pressure = level
        if choice("color", defaultColor) == SColor.pressure.key { redraw() }
    }

    override func resizeHistory(_ count: Int) { history.resize(count) }

    override func display() -> AnyView {
        guard let value else { return AnyView(Text("—").frame(width: width)) }
        let key = choice("color", defaultColor)
        let ink = color(key, value: value, pressure: pressure, inverted: boxed)
        let percent = "\(Int((value * 100).rounded()))%"
        let text = Text(percent).foregroundColor(flag("valueColor") ? color(key, value: value, pressure: pressure) : .primary)
        return chart(width: width, value: flag("value", defaultValue) ? text : nil) {
            WidgetSeries(samples: history.snapshot().map { $0?.value }, color: ink, scale: scale, gradient: gradient)
                .accessibilityLabel(percent)
        }
    }

    override func controls() -> AnyView {
        let usage = switch title {
        case "GPU": "GPU utilization"
        case "RAM": "Memory percentage"
        default: "Show CPU usage"
        }
        return AnyView(VStack(spacing: 21) {
            MonitorSection("Line chart widget") {
                MonitorToggle("Show vertical label", isOn: toggle("label"))
                MonitorToggle(usage, isOn: toggle("value", defaultValue))
                boxControls
                MonitorToggle("Gradient fill", isOn: toggle("gradientFill", true))
                MonitorColorPicker("Line color", items: colors, selection: selection("color", defaultColor))
                if flag("value", defaultValue) { MonitorToggle("Colorize value", isOn: toggle("valueColor")) }
            }
            rangeControls
        })
    }
}
