//
//  Mini.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public class Mini: WidgetWrapper {
    private var value: Double?
    private var text = "—"
    private var label: String?
    private var pressure = RAMPressure.normal
    private var colorKey: String { choice("color", SColor.monochrome.key) }

    public init(title: String, config: NSDictionary) {
        super.init(.mini, title: title, config: config)
    }

    override func display() -> AnyView {
        let labeled = flag("label", true)
        let alignment: HorizontalAlignment = labeled ? self.alignment : .center
        return AnyView(VStack(alignment: alignment, spacing: 0) {
            if labeled {
                Text(label ?? title)
                    .font(.system(size: 7, weight: .light))
                    .frame(width: 31, height: 7, alignment: Alignment(horizontal: alignment, vertical: .center))
            }
            Text(text)
                .font(.system(size: labeled ? 12 : 14))
                .foregroundStyle(color(colorKey, value: value, pressure: pressure))
                .frame(height: labeled ? 11 : 16)
        }
        .frame(minWidth: labeled ? 31 : 36, alignment: Alignment(horizontal: alignment, vertical: .center)))
    }

    public func setValue(_ newValue: Double?, text: String? = nil) {
        let next = newValue?.isFinite == true ? newValue : nil
        let display = text ?? next.flatMap { Int(exactly: ($0 * 100).rounded()) }.map { "\($0)%" } ?? "—"
        let changed = self.text != display ||
            (colorKey == SColor.utilization.key && value?.usageColor() != next?.usageColor())
        value = next
        self.text = display
        if changed { redraw() }
    }

    public func setTitle(_ title: String?) {
        guard label != title else { return }
        label = title
        redraw()
    }

    public func setPressure(_ level: RAMPressure) {
        guard pressure != level else { return }
        pressure = level
        if colorKey == SColor.pressure.key { redraw() }
    }

    override func controls() -> AnyView {
        let section = switch title {
        case "RAM": "Memory percentage"
        case "SSD": "Used space"
        default: "Mini widget"
        }
        return AnyView(MonitorSection(section) {
            MonitorToggle(title == "RAM" ? "Show RAM label" : "Label", isOn: toggle("label", true))
            MonitorColorPicker("Value color", items: colors, selection: selection("color", SColor.monochrome.key))
            if flag("label", true) {
                MonitorPicker("Alignment", items: Alignments, selection: selection("alignment", "left"))
            }
        })
    }
}
