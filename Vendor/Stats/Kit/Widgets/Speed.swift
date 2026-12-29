//
//  Speed.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public class SpeedWidget: WidgetWrapper {

    private var symbols: (input: String, output: String) = ("I", "O")
    private var words: (input: String, output: String) = ("Input", "Output")
    // The status item and its settings preview use the same reading.
    // Format it once and keep the icon threshold independent of rounding.
    struct Reading: Equatable {
        let number: String
        let unit: String
        let active: Bool

        init(_ value: Int64?, base: DataSizeBase, unit: String) {
            guard let value else {
                number = "—"
                self.unit = ""
                active = false
                return
            }
            let bytes = Int64(clamping: value.magnitude)
            (number, self.unit) = Units(bytes: bytes).getReadableTuple(base: base, unit: unit)
            active = bytes >= 1024
        }

        func text(showUnits: Bool) -> String {
            showUnits && !unit.isEmpty ? "\(number) \(unit)" : number
        }
    }
    private lazy var inputValue = Reading(title == "SSD" ? nil : 0, base: base, unit: speedUnit)
    private lazy var outputValue = Reading(title == "SSD" ? nil : 0, base: base, unit: speedUnit)
    private var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.title)_base", defaultValue: "byte")) ?? .byte
    }
    private var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.title)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }

    public init(title: String, config: NSDictionary) {
        if let symbols = config["Symbols"] as? [String: String] {
            self.symbols = (symbols["Input"] ?? "I", symbols["Output"] ?? "O")
        }
        if let words = config["Words"] as? [String: String] {
            self.words = (words["Input"] ?? "Input", words["Output"] ?? "Output")
        }
        super.init(.speed, title: title, config: config)
    }

    private var defaultIcon: String { config["Icon"] as? String ?? "dots" }
    private var icon: String { choice("icon", defaultIcon) }
    private var showsValue: Bool { icon == "none" || flag("value", true) }
    private var directions: String { choice("displayValue", "oi") }
    private var stacked: Bool { directions.count > 1 && choice("mode", "twoRows") == "twoRows" }

    public func setValue(input: Int64?, output: Int64?) {
        let base = self.base, unit = speedUnit
        let input = Reading(input, base: base, unit: unit)
        let output = Reading(output, base: base, unit: unit)
        guard input != inputValue || output != outputValue else { return }
        let activityChanged = input.active != inputValue.active || output.active != outputValue.active
        inputValue = input
        outputValue = output
        if showsValue || activityChanged { redraw() }
    }

    private func ink(input: Bool, style: String) -> Color {
        if style == "none" || style == "0" { return .primary }
        if !(input ? inputValue : outputValue).active {
            if style == "transparent" { return .clear }
            if style == "default" { return .primary }
        }
        if flag("monochrome") { return input ? MonochromeColor.blue : MonochromeColor.red }
        return color(input ? choice("downloadColor", SColor.secondBlue.key) : choice("uploadColor", SColor.secondRed.key))
    }

    @MainActor @ViewBuilder private func pictogram(input: Bool) -> some View {
        Group {
            switch icon {
            case "arrows": Image(systemName: input ? "arrow.down" : "arrow.up").font(.system(size: stacked ? 8 : 12, weight: .semibold))
            case "chars": Text(input ? symbols.input : symbols.output)
            case "none": EmptyView()
            default: Circle().frame(width: stacked ? 6 : 8, height: stacked ? 6 : 8)
            }
        }
        .foregroundStyle(ink(input: input, style: choice("iconColor", "default")))
    }

    @MainActor private func reading(input: Bool) -> some View {
        let units = flag("units", true)
        let alignment: Alignment = switch choice("valueAlignment", "right") {
        case "left": .leading
        case "right": .trailing
        default: .center
        }
        let right = choice("iconAlignment", "left") == "right"
        let value = (input ? inputValue : outputValue).text(showUnits: units)
        return HStack(spacing: 2) {
            if !right { pictogram(input: input) }
            if showsValue {
                Text(value).monospacedDigit()
                    .foregroundStyle(ink(input: input, style: choice("valueColor", "none")))
                    .frame(minWidth: stacked ? (units ? 48 : 30) : (units ? 58 : 32), alignment: alignment)
            }
            if right { pictogram(input: input) }
        }
        .font(.system(size: stacked ? 9 : 11, weight: stacked ? .light : .regular))
        .frame(height: Constants.Widget.chartHeight / (stacked ? 2 : 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(localizedString(input ? words.input : words.output))
        .accessibilityValue(value)
    }

    override func display() -> AnyView {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return AnyView(layout {
            reading(input: directions.first == "i")
            if directions.count > 1 { reading(input: directions.last == "i") }
        })
    }

    // Always keep at least one of speed or pictogram visible.
    public var iconBinding: Binding<String> {
        selection("icon", defaultIcon) { icon in
            if icon == "none" { Store.shared.set(key: self.key("value"), value: true) }
        }
    }

    public var speedBinding: Binding<Bool> {
        Binding(get: { self.showsValue }, set: { enabled in
            if !enabled && self.icon == "none" { Store.shared.set(key: self.key("icon"), value: "dots") }
            self.toggle("value", true).wrappedValue = enabled
        })
    }

    override func controls() -> AnyView {
        let disk = title == "SSD"
        let options = SpeedWidgetValue.map { option in
            KeyValue_t(key: option.key, value: option.value
                .replacingOccurrences(of: "input", with: localizedString(words.input))
                .replacingOccurrences(of: "output", with: localizedString(words.output)))
        }
        return AnyView(VStack(spacing: 21) {
            MonitorSection(disk ? "Read/write speeds" : "Upload and download speeds") {
                MonitorPicker("Display content", items: options, selection: selection("displayValue", "oi") { key in
                    if key.count == 1 { Store.shared.set(key: self.key("mode"), value: "oneRow") }
                })
                if directions.count > 1 {
                    MonitorPicker("Display mode", items: SpeedWidgetMode, selection: selection("mode", "twoRows"))
                }
                MonitorPicker("Pictogram", items: SpeedPictogram, selection: iconBinding)
                if icon != "none" {
                    MonitorPicker("Icon color", items: SpeedPictogramColor.filter { $0.key != "none" },
                                  selection: selection("iconColor", "default"))
                    MonitorPicker("Icon position", items: Alignments.filter { $0.key != "center" },
                                  selection: selection("iconAlignment", "left"))
                }
            }
            MonitorSection("Value") {
                MonitorToggle("Show speed", isOn: speedBinding)
                if showsValue {
                    MonitorPicker("Value color", items: SpeedPictogramColor, selection: selection("valueColor", "none"))
                    MonitorPicker("Value alignment", items: Alignments, selection: selection("valueAlignment", "right"))
                    MonitorToggle("Show units", isOn: toggle("units", true))
                }
            }
            MonitorSection("Colors") {
                MonitorToggle("Monochrome accent", isOn: toggle("monochrome"))
                MonitorColorPicker(disk ? "Read color" : "Color of download", selection: selection("downloadColor", SColor.secondBlue.key))
                MonitorColorPicker(disk ? "Write color" : "Color of upload", selection: selection("uploadColor", SColor.secondRed.key))
            }
        })
    }
}
