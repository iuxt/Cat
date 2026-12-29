//
//  types.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

public struct DoubleValue {
    public var ts: Date = Date()
    public let value: Double

    public init(_ value: Double = 0, at date: Date = Date()) {
        self.value = value
        self.ts = date
    }
}

public struct ColorValue: Equatable {
    public var ts: Date = Date()
    public let value: Double
    public var color: Color?

    public init(_ value: Double, color: Color? = nil) {
        self.value = value
        self.color = color
    }

    // swiftlint:disable function_name_whitespace
    public static func ==(lhs: ColorValue, rhs: ColorValue) -> Bool {
        return lhs.value == rhs.value
    }
    // swiftlint:enable function_name_whitespace
}

public enum AppUpdateInterval: String {
    case silent = "Silent"
    case atStart = "At start"
    case separator1 = "separator_1"
    case oncePerDay = "Once per day"
    case oncePerWeek = "Once per week"
    case oncePerMonth = "Once per month"
    case separator2 = "separator_2"
    case never = "Never"
}
public let AppUpdateIntervals: [KeyValue_t] = [
    KeyValue_t(key: "Silent", value: AppUpdateInterval.silent.rawValue),
    KeyValue_t(key: "At start", value: AppUpdateInterval.atStart.rawValue),
    KeyValue_t(key: "separator_1", value: "separator_1"),
    KeyValue_t(key: "Once per day", value: AppUpdateInterval.oncePerDay.rawValue),
    KeyValue_t(key: "Once per week", value: AppUpdateInterval.oncePerWeek.rawValue),
    KeyValue_t(key: "Once per month", value: AppUpdateInterval.oncePerMonth.rawValue),
    KeyValue_t(key: "separator_2", value: "separator_2"),
    KeyValue_t(key: "Never", value: AppUpdateInterval.never.rawValue)
]

public let TemperatureUnits: [KeyValue_t] = [
    KeyValue_t(key: "system", value: "System"),
    KeyValue_t(key: "separator", value: "separator"),
    KeyValue_t(key: "celsius", value: "Celsius", additional: UnitTemperature.celsius),
    KeyValue_t(key: "fahrenheit", value: "Fahrenheit", additional: UnitTemperature.fahrenheit)
]

public let PublicIPAddressRefreshIntervals: [KeyValue_t] = [
    KeyValue_t(key: "never", value: "Never"),
    KeyValue_t(key: "separator", value: "separator"),
    KeyValue_t(key: "hour", value: "Every hour"),
    KeyValue_t(key: "12", value: "Every 12 hours"),
    KeyValue_t(key: "24", value: "Every 24 hours")
]

public enum DataSizeBase: String {
    case bit
    case byte
}
public let SpeedBase: [KeyValue_t] = [
    KeyValue_t(key: "bit", value: "Bit", additional: DataSizeBase.bit),
    KeyValue_t(key: "byte", value: "Byte", additional: DataSizeBase.byte)
]

public let NetworkSpeedUnitAuto = "auto"
public let NetworkSpeedUnits: [KeyValue_t] = [
    KeyValue_t(key: NetworkSpeedUnitAuto, value: "Auto"),
    KeyValue_t(key: SizeUnit.KB.key, value: "KB/Kb"),
    KeyValue_t(key: SizeUnit.MB.key, value: "MB/Mb"),
    KeyValue_t(key: SizeUnit.GB.key, value: "GB/Gb"),
    KeyValue_t(key: SizeUnit.TB.key, value: "TB/Tb")
]

public func networkSpeedUnit(from key: String) -> KeyValue_t {
    NetworkSpeedUnits.first(where: { $0.key.lowercased() == key.lowercased() }) ?? NetworkSpeedUnits[0]
}

public func networkSpeedSizeUnit(from key: String) -> SizeUnit? {
    let unit = networkSpeedUnit(from: key)
    return unit.key == NetworkSpeedUnitAuto ? nil : SizeUnit.fromString(unit.key)
}

public func networkSpeedPrefix(from key: String) -> String? {
    let unit = networkSpeedUnit(from: key)
    return unit.key == NetworkSpeedUnitAuto ? nil : String(unit.key.prefix(1))
}

public let ReaderUpdateIntervals: [KeyValue_t] = [
    KeyValue_t(key: "1", value: "1 sec"),
    KeyValue_t(key: "2", value: "2 sec"),
    KeyValue_t(key: "3", value: "3 sec"),
    KeyValue_t(key: "5", value: "5 sec"),
    KeyValue_t(key: "10", value: "10 sec"),
    KeyValue_t(key: "15", value: "15 sec"),
    KeyValue_t(key: "30", value: "30 sec"),
    KeyValue_t(key: "60", value: "60 sec")
]
public let NumbersOfProcesses: [Int] = [0, 3, 5, 8, 10, 15]

public let NetworkReaders: [KeyValue_t] = [
    KeyValue_t(key: "interface", value: "Interface based"),
    KeyValue_t(key: "process", value: "Processes based")
]

internal let SpeedWidgetValue: [KeyValue_t] = [
    KeyValue_t(key: "oi", value: "output/input"),
    KeyValue_t(key: "io", value: "input/output"),
    KeyValue_t(key: "separator", value: "separator"),
    KeyValue_t(key: "i", value: "input"),
    KeyValue_t(key: "o", value: "output")
]

internal let SpeedWidgetMode: [KeyValue_t] = [
    KeyValue_t(key: "oneRow", value: "One row"),
    KeyValue_t(key: "twoRows", value: "Two rows")
]

internal enum StackMode: String {
    case auto = "automatic"
    case oneRow
    case twoRows
}

internal let SensorsWidgetMode: [KeyValue_t] = [
    KeyValue_t(key: StackMode.auto.rawValue, value: "Automatic"),
    KeyValue_t(key: "separator", value: "separator")
] + SpeedWidgetMode

internal let SpeedPictogram: [KeyValue_t] = [
    KeyValue_t(key: "none", value: "None"),
    KeyValue_t(key: "separator", value: "separator"),
    KeyValue_t(key: "dots", value: "Dots"),
    KeyValue_t(key: "arrows", value: "Arrows"),
    KeyValue_t(key: "chars", value: "Characters")
]
internal let SpeedPictogramColor: [KeyValue_t] = [
    KeyValue_t(key: "none", value: "None"),
    KeyValue_t(key: "separator", value: "separator"),
    KeyValue_t(key: "default", value: "Default color"),
    KeyValue_t(key: "transparent", value: "Transparent when no activity"),
    KeyValue_t(key: "constant", value: "Constant color")
]

internal let Alignments: [KeyValue_t] = [
    KeyValue_t(key: "left", value: "Left alignment"),
    KeyValue_t(key: "center", value: "Center alignment"),
    KeyValue_t(key: "right", value: "Right alignment")
]

public struct SColor: KeyValue_p, Equatable {
    public let key: String
    public let value: String
    public let color: Color

    private static let customPrefix = "custom:"

    public static func == (lhs: SColor, rhs: SColor) -> Bool {
        return lhs.key == rhs.key
    }

    // Preserve Stats' device RGB encoding, including the optional trailing alpha.
    private static let deviceRGB = CGColorSpaceCreateDeviceRGB()

    public static func custom(_ color: Color, in environment: EnvironmentValues) -> SColor {
        let resolved = color.resolve(in: environment).cgColor
        let channels = resolved.converted(to: deviceRGB, intent: .defaultIntent, options: nil)?.components ?? [0, 0, 0, 1]
        let hex = channels.map { component in
            String(format: "%02X", Int((min(1, max(0, component)) * 255).rounded()))
        }.joined()
        return SColor(key: customPrefix + "#" + hex, value: "Custom...", color: color)
    }

    private static func custom(hex: String) -> SColor? {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        if value.count == 6 { value += "FF" }
        guard value.count == 8, let rgba = UInt32(value, radix: 16) else { return nil }
        let channels = [24, 16, 8, 0].map { CGFloat((rgba >> $0) & 0xFF) / 255 }
        guard let color = CGColor(colorSpace: deviceRGB, components: channels) else { return nil }
        let key = customPrefix + String(format: "#%08X", rgba)
        return SColor(key: key, value: "Custom...", color: Color(cgColor: color))
    }

    public var isCustom: Bool {
        return self.key.hasPrefix(SColor.customPrefix)
    }
}

extension SColor: CaseIterable {
    public static let utilization = SColor(key: "utilization", value: "Based on utilization", color: .black)
    public static let pressure = SColor(key: "pressure", value: "Based on pressure", color: .black)
    public static let cluster = SColor(key: "cluster", value: "Based on cluster", color: systemAccent.color)

    public static let separator1 = SColor(key: "separator_1", value: "separator_1", color: .black)

    // macOS control accent and opaque text differ from the app tint and primary label.
    public static let systemAccent = SColor(key: "system", value: "System accent", color: Color(nsColor: .controlAccentColor))
    public static let monochrome = SColor(key: "monochrome", value: "Monochrome accent", color: Color(nsColor: .textColor))

    public static let separator2 = SColor(key: "separator_2", value: "separator_2", color: .black)

    public static let clear = SColor(key: "clear", value: "Clear", color: .clear)
    public static let white = SColor(key: "white", value: "White", color: .white)
    public static let black = SColor(key: "black", value: "Black", color: .black)
    // Preserve the fixed RGB presets separately from their adaptive system counterparts.
    public static let gray = SColor(key: "gray", value: "Gray", color: Color(white: 0.5))
    public static let secondGray = SColor(key: "secondGray", value: "Second gray", color: .gray)
    public static let darkGray = SColor(key: "darkGray", value: "Dark gray", color: Color(white: 1.0 / 3))
    public static let lightGray = SColor(key: "lightGray", value: "Light gray", color: Color(white: 2.0 / 3))
    public static let red = SColor(key: "red", value: "Red", color: Color(red: 1, green: 0, blue: 0))
    public static let secondRed = SColor(key: "secondRed", value: "Second red", color: .red)
    public static let green = SColor(key: "green", value: "Green", color: Color(red: 0, green: 1, blue: 0))
    public static let secondGreen = SColor(key: "secondGreen", value: "Second green", color: .green)
    public static let blue = SColor(key: "blue", value: "Blue", color: Color(red: 0, green: 0, blue: 1))
    public static let secondBlue = SColor(key: "secondBlue", value: "Second blue", color: .blue)
    public static let yellow = SColor(key: "yellow", value: "Yellow", color: Color(red: 1, green: 1, blue: 0))
    public static let secondYellow = SColor(key: "secondYellow", value: "Second yellow", color: .yellow)
    public static let orange = SColor(key: "orange", value: "Orange", color: Color(red: 1, green: 0.5, blue: 0))
    public static let secondOrange = SColor(key: "secondOrange", value: "Second orange", color: .orange)
    public static let purple = SColor(key: "purple", value: "Purple", color: Color(red: 0.5, green: 0, blue: 0.5))
    public static let secondPurple = SColor(key: "secondPurple", value: "Second purple", color: .purple)
    public static let brown = SColor(key: "brown", value: "Brown", color: Color(red: 0.6, green: 0.4, blue: 0.2))
    public static let secondBrown = SColor(key: "secondBrown", value: "Second brown", color: .brown)
    public static let cyan = SColor(key: "cyan", value: "Cyan", color: Color(red: 0, green: 1, blue: 1))
    public static let magenta = SColor(key: "magenta", value: "Magenta", color: Color(red: 1, green: 0, blue: 1))
    public static let pink = SColor(key: "pink", value: "Pink", color: .pink)
    public static let teal = SColor(key: "teal", value: "Teal", color: .teal)
    public static let indigo = SColor(key: "indigo", value: "Indigo", color: .indigo)

    public static let allColors: [SColor] = [
        .systemAccent, .monochrome, .separator2, .clear, .white, .black, .gray, .secondGray, .darkGray, .lightGray,
        .red, .secondRed, .green, .secondGreen, .blue, .secondBlue, .yellow, .secondYellow,
        .orange, .secondOrange, .purple, .secondPurple, .brown, .secondBrown,
        .cyan, .magenta, .pink, .teal, .indigo
    ]
    public static let allCases: [SColor] = [.utilization, .pressure, .cluster, .separator1] + allColors

    public static func fromString(_ key: String, defaultValue: SColor = .systemAccent) -> SColor {
        if let color = SColor.allCases.first(where: { $0.key == key }) {
            return color
        }
        if key.hasPrefix(customPrefix) {
            return custom(hex: String(key.dropFirst(customPrefix.count))) ?? defaultValue
        }
        return defaultValue
    }
}

enum MonochromeColor {
    static let red = Color(white: 145 / 255)
    static let blue = Color(white: 113 / 255)
}

public typealias colorZones = (orange: Double, red: Double)

public extension Notification.Name {
    static let toggleSettings = Notification.Name("Cat.Monitor.toggleSettings")
    static let togglePopup = Notification.Name("Cat.Monitor.togglePopup")
    static let popupVisibilityChanged = Notification.Name("Cat.Monitor.popupVisibilityChanged")
    static let refreshPublicIP = Notification.Name("Cat.Monitor.refreshPublicIP")
    static let resetTotalNetworkUsage = Notification.Name("Cat.Monitor.resetTotalNetworkUsage")
}

public var isARM: Bool {
    SystemKit.shared.device.platform != .intel
}

public struct Scale: KeyValue_p, Equatable {
    public let key: String
    public let value: String

    public static func == (lhs: Scale, rhs: Scale) -> Bool {
        return lhs.key == rhs.key
    }
}

extension Scale: CaseIterable {
    public static var none: Scale { return Scale(key: "none", value: "None") }
    public static var separator: Scale { return Scale(key: "separator", value: "separator") }
    public static var linear: Scale { return Scale(key: "linear", value: "Linear") }
    public static var square: Scale { return Scale(key: "square", value: "Square") }
    public static var cube: Scale { return Scale(key: "cube", value: "Cube") }
    public static var logarithmic: Scale { return Scale(key: "logarithmic", value: "Logarithmic") }
    public static var separator2: Scale { return Scale(key: "separator", value: "separator") }
    public static var fixed: Scale { return Scale(key: "fixed", value: "Fixed scale") }

    public static var allCases: [Scale] {
        return [.none, .separator, .linear, .square, .cube, .logarithmic, .separator2, .fixed]
    }

    public static func fromString(_ key: String, defaultValue: Scale = .linear) -> Scale {
        return Scale.allCases.first{ $0.key == key } ?? defaultValue
    }
}

public var LineChartHistory: [KeyValue_p] = [
    KeyValue_t(key: "60", value: "1 minute"),
    KeyValue_t(key: "120", value: "2 minutes"),
    KeyValue_t(key: "180", value: "3 minutes"),
    KeyValue_t(key: "300", value: "5 minutes"),
    KeyValue_t(key: "600", value: "10 minutes")
]

public struct SizeUnit: KeyValue_p, Equatable {
    public let key: String
    public let value: String

    public static func == (lhs: SizeUnit, rhs: SizeUnit) -> Bool {
        return lhs.key == rhs.key
    }
}

extension SizeUnit: CaseIterable {
    public static var byte: SizeUnit { return SizeUnit(key: "byte", value: "Bytes") }
    public static var KB: SizeUnit { return SizeUnit(key: "KB", value: "KB") }
    public static var MB: SizeUnit { return SizeUnit(key: "MB", value: "MB") }
    public static var GB: SizeUnit { return SizeUnit(key: "GB", value: "GB") }
    public static var TB: SizeUnit { return SizeUnit(key: "TB", value: "TB") }

    public static var allCases: [SizeUnit] {
        [.byte, .KB, .MB, .GB, .TB]
    }

    public static func fromString(_ key: String, defaultValue: SizeUnit = .byte) -> SizeUnit {
        return SizeUnit.allCases.first{ $0.key == key } ?? defaultValue
    }

    public func toBytes(_ value: Int) -> Int {
        switch self {
        case .KB:
            return value * 1_000
        case .MB:
            return value * 1_000 * 1_000
        case .GB:
            return value * 1_000 * 1_000 * 1_000
        case .TB:
            return value * 1_000 * 1_000 * 1_000 * 1_000
        default:
            return value
        }
    }
}

public enum RAMPressure: String, Codable {
    case normal
    case warning
    case critical

    public func pressureColor() -> Color {
        switch self {
        case .normal:
            return .green
        case .warning:
            return .orange
        case .critical:
            return .red
        }
    }

    public func number() -> Int {
        switch self {
        case .normal:
            return 0
        case .warning:
            return 1
        case .critical:
            return 2
        }
    }

    public init(from: Int) {
        switch from {
        case 1:
            self = .warning
        case 2:
            self = .critical
        default:
            self = .normal
        }
    }
}
