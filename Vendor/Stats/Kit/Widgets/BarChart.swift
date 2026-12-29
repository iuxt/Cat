//
//  BarChart.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 26/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public class BarChart: ChartWidget {
    private(set) var columns: [[ColorValue]] = []
    private var pressure = RAMPressure.normal

    public init(title: String, config: NSDictionary) {
        super.init(.barChart, title: title, config: config)
    }

    public func setValue(_ newValue: [[ColorValue]], pressure: RAMPressure = .normal) {
        guard newValue != columns || self.pressure != pressure else { return }
        self.pressure = pressure
        columns = newValue
        redraw()
    }

    override var width: CGFloat {
        switch columns.count {
        case 0...1: 11
        case 2: 22
        case 3...4: 30
        case 5...8: 40
        case 9...12: 50
        case 13...16: 76
        case 17...32: 84
        default: 118
        }
    }

    override func display() -> AnyView {
        guard !columns.isEmpty else { return AnyView(Image(systemName: "nosign")) }
        let key = choice("color", SColor.systemAccent.key)
        let track = !boxed
        let columns = self.columns.map { column in
            column.filter { $0.value > 0 && $0.value.isFinite }.map { part in
                (part.value, part.color ?? color(key, value: part.value, pressure: pressure, inverted: boxed))
            }
        }
        return chart(width: width) {
            Canvas { context, size in
                let step = size.width / CGFloat(columns.count)
                let gap = min(1, step / 3)
                for (index, column) in columns.enumerated() {
                    let x = step * CGFloat(index) + gap / 2
                    if track {
                        let rect = CGRect(x: x, y: 0, width: step - gap, height: size.height)
                        context.fill(Path(rect), with: .color(.primary.opacity(0.09)))
                    }
                    var y = size.height
                    for (fraction, ink) in column {
                        let height = min(y, size.height * fraction)
                        y -= height
                        let rect = CGRect(x: x, y: y, width: step - gap, height: height)
                        context.fill(Path(rect), with: .color(ink))
                    }
                }
            }
        }
    }

    override func controls() -> AnyView {
        let hint = title == "FAN" ? localizedString("Choose the fans available on this Mac in the Module tab.") : nil
        return AnyView(MonitorSection("Bar chart widget", footer: hint) {
            MonitorToggle("Show vertical label", isOn: toggle("label"))
            if columns.isEmpty || columns.contains(where: { $0.contains { $0.color == nil } }) {
                MonitorColorPicker("Color", items: colors, selection: selection("color", SColor.systemAccent.key))
            }
            boxControls
        })
    }
}
