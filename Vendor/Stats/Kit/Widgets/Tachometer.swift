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

public class Tachometer: WidgetWrapper {
    private var segments: [ColorValue] = []

    public init(title: String) { super.init(.tachometer, title: title) }

    public func setValue(_ list: [ColorValue]) {
        segments = list
        redraw()
    }

    override func display() -> AnyView {
        let parts = segments
        let size = Constants.Widget.chartHeight
        return AnyView(HStack(spacing: Constants.Widget.spacing) {
            if flag("label") { VerticalLabel(title: title) }
            if parts.isEmpty {
                Text("—").frame(width: size)
            } else {
                Canvas { context, size in
                    let radius = size.width / 2
                    let center = CGPoint(x: radius, y: radius * 1.5)
                    var start = 0.0
                    for part in parts + [ColorValue(1, color: SColor.lightGray.color.opacity(0.5))]
                        where part.value.isFinite && part.value > 0 {
                        let end = min(start + part.value, 1)
                        var path = Path()
                        path.addArc(center: center, radius: radius / 2, startAngle: .degrees(180 + start * 180),
                                    endAngle: .degrees(180 + end * 180), clockwise: false)
                        context.stroke(path, with: .color(part.color ?? .blue), lineWidth: radius)
                        if end == 1 { break }
                        start = end
                    }
                }
                .frame(width: size, height: size)
                .grayscale(flag("monochrome") ? 1 : 0)
            }
        })
    }

    override func controls() -> AnyView {
        AnyView(MonitorSection("Tachometer widget") {
            MonitorToggle("Show vertical label", isOn: toggle("label"))
            MonitorToggle("Monochrome accent", isOn: toggle("monochrome"))
        })
    }
}
