//
//  Tachometer.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 11/10/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public final class RingChart: RadialChart {
    public init(title: String, config: NSDictionary) {
        super.init(.pieChart, title: title, config: config)
    }
}

public class Tachometer: RadialChart {
    public init(title: String) { super.init(.tachometer, title: title) }
}

/// The ring and gauge use the same usage segments. A zero reading shows
/// an empty track, while a missing reading is displayed as a dash.
public class RadialChart: WidgetWrapper {
    private(set) var segments: [ColorValue] = []

    public func setValue(_ values: [ColorValue]) {
        let parts = values.filter { $0.value.isFinite && $0.value >= 0 }
        guard parts != segments else { return }
        segments = parts
        redraw()
    }

    override func display() -> AnyView {
        let parts = segments
        let size = Constants.Widget.chartHeight
        let ring = type == .pieChart
        let gauge = !ring && title == "CPU"
        let first: Double = ring ? -90 : (gauge ? 135 : 180)
        let span: Double = ring ? 360 : (gauge ? 270 : 180)
        return AnyView(HStack(spacing: Constants.Widget.spacing) {
            if flag("label") { VerticalLabel(title: title) }
            if parts.isEmpty {
                Text("—").frame(width: size)
            } else {
                Canvas { context, size in
                    let radius = size.width / 2
                    // Preserve the original filled semicircle for the GPU.
                    let weight = ring || gauge ? radius / 3 : radius
                    let center = CGPoint(x: radius, y: ring || gauge ? radius : radius * 1.5)
                    var start = 0.0
                    func arc(to end: Double, color: Color) {
                        guard start < end else { return }
                        var path = Path()
                        path.addArc(center: center, radius: radius - weight / 2,
                                    startAngle: .degrees(first + start * span),
                                    endAngle: .degrees(first + end * span), clockwise: false)
                        context.stroke(path, with: .color(color), lineWidth: weight)
                    }
                    for part in parts {
                        let end = min(start + part.value, 1)
                        arc(to: end, color: part.color ?? .accentColor)
                        start = end
                    }
                    arc(to: 1, color: SColor.lightGray.color.opacity(0.5))
                    if gauge {
                        let angle = (first + start * span) * .pi / 180
                        var needle = Path()
                        needle.move(to: center)
                        needle.addLine(to: CGPoint(x: center.x + cos(angle) * radius * 0.65,
                                                   y: center.y + sin(angle) * radius * 0.65))
                        context.stroke(needle, with: .color(.primary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    }
                }
                .frame(width: size, height: size)
                .grayscale(flag("monochrome") ? 1 : 0)
                .accessibilityLabel(title)
                .accessibilityValue(min(1, parts.reduce(0) { $0 + $1.value }).formatted(.percent.precision(.fractionLength(0))))
            }
        })
    }

    override func controls() -> AnyView {
        AnyView(MonitorSection(type == .pieChart ? "Ring chart" : "Tachometer widget") {
            MonitorToggle("Show vertical label", isOn: toggle("label"))
            MonitorToggle("Monochrome accent", isOn: toggle("monochrome"))
        })
    }
}
