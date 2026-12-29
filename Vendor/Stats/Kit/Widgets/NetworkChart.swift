//
//  NetworkChart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 19/01/2021.
//  Using Swift 5.0.
//  Running on macOS 11.1.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public class NetworkChart: ChartWidget {
    private var points: [(Double?, Double?)] = []

    public init(title: String, config: NSDictionary) {
        super.init(.networkChart, title: title, config: config)
        resizeHistory(count)
    }

    override func resizeHistory(_ count: Int) {
        points = Array(repeating: (nil, nil), count: max(0, count - points.count)) + points.suffix(count)
    }

    public func clear() {
        points = Array(repeating: (nil, nil), count: count)
        redraw()
    }

    public func setValue(upload: Double?, download: Double?) {
        // A repeated reading still scrolls a spike out of the visible history.
        guard points.contains(where: { $0.0 != upload || $0.1 != download }) else { return }
        points.removeFirst()
        points.append((upload, download))
        redraw()
    }

    override func display() -> AnyView {
        let write = WidgetSeries(samples: points.map(\.0), color: color(choice("uploadColor", SColor.secondRed.key), inverted: boxed),
                                 scale: scale, gradient: gradient, disk: true)
        let read = WidgetSeries(samples: points.map(\.1), color: color(choice("downloadColor", SColor.secondBlue.key), inverted: boxed),
                                scale: scale, gradient: gradient, disk: true)
        let swap = flag("reverseOrder")
        return chart(width: width) {
            VStack(spacing: 0) {
                swap ? read : write
                (swap ? write : read).scaleEffect(x: 1, y: -1)
            }
        }
    }

    override func controls() -> AnyView {
        let disk = title == "SSD"
        return AnyView(VStack(spacing: 21) {
            MonitorSection(disk ? "Read/write chart" : "Network chart widget") {
                MonitorToggle("Show vertical label", isOn: toggle("label"))
                boxControls
                MonitorToggle(disk ? "Swap reads and writes" : "Swap upload and download", isOn: toggle("reverseOrder"))
                MonitorColorPicker(disk ? "Read color" : "Color of download", items: colors, selection: selection("downloadColor", SColor.secondBlue.key))
                MonitorColorPicker(disk ? "Write color" : "Color of upload", items: colors, selection: selection("uploadColor", SColor.secondRed.key))
                MonitorToggle("Gradient fill", isOn: toggle("gradientFill", true))
            }
            rangeControls
        })
    }
}
