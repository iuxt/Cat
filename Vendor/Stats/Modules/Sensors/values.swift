//
//  values.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import Foundation

public enum SensorGroup: String, Codable {
    case CPU = "CPU"
    case GPU = "GPU"
    case system = "Systems"
    case sensor = "Sensors"
    case hid = "HID"
    case unknown = "Unknown"
}

public enum SensorType: String, Codable {
    case temperature = "Temperature"
    case voltage = "Voltage"
    case current = "Current"
    case power = "Power"
    case energy = "Energy"
    case fan = "Fans"
}

enum FanValue: String {
    case rpm
    case percentage

    static var preferred: FanValue {
        FanValue(rawValue: Store.shared.string(key: "Sensors_fanValue", defaultValue: "percentage")) ?? .percentage
    }
}

let FanValues = [
    KeyValue_t(key: "rpm", value: "RPM"),
    KeyValue_t(key: "percentage", value: "Percentage")
]

/// A snapshot of one read-only sensor. Raw temperatures are always Celsius,
/// power is in Watts, accumulated energy in Wh and fan speeds in RPM.
public struct Sensor: Codable {
    public var key: String
    public var name: String
    public var value: Double = 0
    public var group: SensorGroup
    public var type: SensorType
    var platforms: [Platform] = Platform.all
    var isComputed = false
    var average = false
    var maxSpeed: Double?
    var maxPercentage: Int?
    // Unavailable samples preserve the row and its selection, never a value.
    var isAvailable = true

    /// Translate the label only. The original key and name remain stable for
    /// settings, chart history and searches using a hardware identifier.
    public var displayName: String {
        if group == .unknown { return key }
        switch name {
        case "Left" where type == .fan: return localizedString("Left fan")
        case "Right" where type == .fan: return localizedString("Right fan")
        case "Thunderbolt left": return localizedString("Thunderbolt Left")
        case "Thunderbolt right": return localizedString("Thunderbolt Right")
        default: break
        }
        guard let split = name.lastIndex(of: " "), let number = Int(name[name.index(after: split)...]) else {
            return localizedString(name)
        }
        let prefix = String(name[..<split])
        let label: String
        switch prefix {
        case "CPU efficiency core": label = "CPU " + localizedString("Efficiency core")
        case "CPU performance core": label = "CPU " + localizedString("Performance core")
        case "CPU super core": label = "CPU " + localizedString("Super core")
        case "CPU core", "CPU Core": label = "CPU " + localizedString("Core")
        case "GPU core": label = "GPU " + localizedString("Core")
        case "SOC core": label = "SoC " + localizedString("Core")
        default: label = localizedString(prefix)
        }
        return "\(label) \(number)"
    }

    var speedPercentage: Int? {
        guard type == .fan else { return nil }
        if let maxPercentage { return maxPercentage }
        guard let maxSpeed, maxSpeed.isFinite, maxSpeed > 1 else { return nil }
        return Int(min(100, max(0, 100 * value / maxSpeed)))
    }

    public var previewValue: Double {
        speedPercentage.map(Double.init) ?? value
    }

    public var unit: String {
        switch type {
        case .temperature: return UnitTemperature.current.symbol
        case .voltage: return "V"
        case .power: return "W"
        case .energy: return "Wh"
        case .current: return "A"
        case .fan: return "RPM"
        }
    }

    var miniUnit: String {
        switch type {
        case .temperature: return "°"
        case .fan: return ""
        default: return unit
        }
    }

    public var formattedPopupValue: String {
        guard isAvailable, value.isFinite else { return "—" }
        switch type {
        case .temperature: return temperature(value, fractionDigits: 1)
        case .fan: return "\(Int(value)) RPM"
        default:
            let format = value >= 100 ? "%.0f" : type == .voltage ? "%.3f" : "%.2f"
            return String(format: format, value) + unit
        }
    }

    func miniReading(fanValue: FanValue, temperatureUnit: UnitTemperature) -> (level: Double?, text: String)? {
        guard isAvailable, value.isFinite else { return nil }
        // Only the text follows the display unit. Keep the color thresholds in
        // Celsius and percent of rated speed, as in the sensor history.
        let speed = speedPercentage
        let level = type == .fan ? speed.map { Double($0) / 100 } : value / 100
        if fanValue == .percentage, let speed {
            return (level, "\(speed)%")
        }
        let displayed = type == .temperature
            ? Measurement(value: value, unit: UnitTemperature.celsius).converted(to: temperatureUnit).value
            : value
        let format = abs(displayed) >= 9.95 || type == .temperature || type == .fan ? "%.0f" : "%.1f"
        return (level, String(format: format, displayed) + miniUnit)
    }

    var popupState: Bool {
        Store.shared.bool(key: "sensor_\(key)_popup", defaultValue: true)
    }

    var stackState: Bool {
        Store.shared.bool(key: "sensor_\(key)", defaultValue: key == "Average CPU" || key == "Average GPU")
    }

    var barState: Bool {
        Store.shared.bool(key: "sensor_\(key)_bar", defaultValue: !isComputed)
    }
}

// List of keys: https://github.com/acidanthera/VirtualSMC/blob/master/Docs/SMCSensorKeys.txt
internal let SensorsList: [Sensor] = [
    // Temperature
    Sensor(key: "TA%P", name: "Ambient %", group: .sensor, type: .temperature, platforms: Platform.all),
    Sensor(key: "Th%H", name: "Heatpipe %", group: .sensor, type: .temperature, platforms: [.intel]),
    Sensor(key: "TZ%C", name: "Thermal zone %", group: .sensor, type: .temperature, platforms: Platform.all),

    Sensor(key: "TC0D", name: "CPU diode", group: .CPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TC0E", name: "CPU diode virtual", group: .CPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TC0F", name: "CPU diode filtered", group: .CPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TC0H", name: "CPU heatsink", group: .CPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TC0P", name: "CPU proximity", group: .CPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TCAD", name: "CPU package", group: .CPU, type: .temperature, platforms: Platform.all),

    Sensor(key: "TCAC", name: "CPU A core die", group: .CPU, type: .temperature, platforms: [.intel], average: true),
    Sensor(key: "TCBC", name: "CPU B core die", group: .CPU, type: .temperature, platforms: [.intel], average: true),
    Sensor(key: "TCAH", name: "CPU A heatsink", group: .CPU, type: .temperature, platforms: [.intel]),
    Sensor(key: "TCBH", name: "CPU B heatsink", group: .CPU, type: .temperature, platforms: [.intel]),

    Sensor(key: "TC%c", name: "CPU core %", group: .CPU, type: .temperature, platforms: Platform.all, average: true),
    Sensor(key: "TC%C", name: "CPU Core %", group: .CPU, type: .temperature, platforms: Platform.all, average: true),

    Sensor(key: "TCGC", name: "GPU Intel Graphics", group: .GPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TG0D", name: "GPU diode", group: .GPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TGDD", name: "GPU AMD Radeon", group: .GPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TG0H", name: "GPU heatsink", group: .GPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "TG0P", name: "GPU proximity", group: .GPU, type: .temperature, platforms: Platform.all),

    Sensor(key: "Tm0P", name: "Mainboard", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "Tp0P", name: "Powerboard", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TB1T", name: "Battery", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TW0P", name: "Airport", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TL0P", name: "Display", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TI%P", name: "Thunderbolt %", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TH%A", name: "Disk % (A)", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TH%B", name: "Disk % (B)", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TH%C", name: "Disk % (C)", group: .system, type: .temperature, platforms: Platform.all),

    Sensor(key: "TTLD", name: "Thunderbolt left", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TTRD", name: "Thunderbolt right", group: .system, type: .temperature, platforms: Platform.all),

    Sensor(key: "TN0D", name: "Northbridge diode", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TN0H", name: "Northbridge heatsink", group: .system, type: .temperature, platforms: Platform.all),
    Sensor(key: "TN0P", name: "Northbridge proximity", group: .system, type: .temperature, platforms: Platform.all),

    Sensor(key: "TMA1", name: "Memory riser A slot 1", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMA2", name: "Memory riser A slot 2", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMA3", name: "Memory riser A slot 3", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMA4", name: "Memory riser A slot 4", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMB1", name: "Memory riser B slot 1", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMB2", name: "Memory riser B slot 2", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMB3", name: "Memory riser B slot 3", group: .system, type: .temperature, platforms: [.intel]),
    Sensor(key: "TMB4", name: "Memory riser B slot 4", group: .system, type: .temperature, platforms: [.intel]),

    // Apple Silicon
    Sensor(key: "Tp09", name: "CPU efficiency core 1", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0T", name: "CPU efficiency core 2", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp01", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp05", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0D", name: "CPU performance core 3", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0H", name: "CPU performance core 4", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0L", name: "CPU performance core 5", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0P", name: "CPU performance core 6", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0X", name: "CPU performance core 7", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tp0b", name: "CPU performance core 8", group: .CPU, type: .temperature, platforms: Platform.m1Gen, average: true),

    Sensor(key: "Tg05", name: "GPU 1", group: .GPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tg0D", name: "GPU 2", group: .GPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tg0L", name: "GPU 3", group: .GPU, type: .temperature, platforms: Platform.m1Gen, average: true),
    Sensor(key: "Tg0T", name: "GPU 4", group: .GPU, type: .temperature, platforms: Platform.m1Gen, average: true),

    Sensor(key: "Tm02", name: "Memory 1", group: .sensor, type: .temperature, platforms: Platform.m1Gen),
    Sensor(key: "Tm06", name: "Memory 2", group: .sensor, type: .temperature, platforms: Platform.m1Gen),
    Sensor(key: "Tm08", name: "Memory 3", group: .sensor, type: .temperature, platforms: Platform.m1Gen),
    Sensor(key: "Tm09", name: "Memory 4", group: .sensor, type: .temperature, platforms: Platform.m1Gen),

    // M2
    Sensor(key: "Tp1h", name: "CPU efficiency core 1", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp1t", name: "CPU efficiency core 2", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp1p", name: "CPU efficiency core 3", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp1l", name: "CPU efficiency core 4", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),

    Sensor(key: "Tp01", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp05", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp09", name: "CPU performance core 3", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp0D", name: "CPU performance core 4", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp0X", name: "CPU performance core 5", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp0b", name: "CPU performance core 6", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp0f", name: "CPU performance core 7", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tp0j", name: "CPU performance core 8", group: .CPU, type: .temperature, platforms: Platform.m2Gen, average: true),

    Sensor(key: "Tg0f", name: "GPU 1", group: .GPU, type: .temperature, platforms: Platform.m2Gen, average: true),
    Sensor(key: "Tg0j", name: "GPU 2", group: .GPU, type: .temperature, platforms: Platform.m2Gen, average: true),

    // M3
    Sensor(key: "Te05", name: "CPU efficiency core 1", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Te0L", name: "CPU efficiency core 2", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Te0P", name: "CPU efficiency core 3", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Te0S", name: "CPU efficiency core 4", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),

    Sensor(key: "Tf04", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf09", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf0A", name: "CPU performance core 3", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf0B", name: "CPU performance core 4", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf0D", name: "CPU performance core 5", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf0E", name: "CPU performance core 6", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf44", name: "CPU performance core 7", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf49", name: "CPU performance core 8", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf4A", name: "CPU performance core 9", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf4B", name: "CPU performance core 10", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf4D", name: "CPU performance core 11", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf4E", name: "CPU performance core 12", group: .CPU, type: .temperature, platforms: Platform.m3Gen, average: true),

    Sensor(key: "Tf14", name: "GPU 1", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf18", name: "GPU 2", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf19", name: "GPU 3", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf1A", name: "GPU 4", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf24", name: "GPU 5", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf28", name: "GPU 6", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf29", name: "GPU 7", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),
    Sensor(key: "Tf2A", name: "GPU 8", group: .GPU, type: .temperature, platforms: Platform.m3Gen, average: true),

    // M4
    Sensor(key: "Te05", name: "CPU efficiency core 1", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Te0S", name: "CPU efficiency core 2", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Te09", name: "CPU efficiency core 3", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Te0H", name: "CPU efficiency core 4", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),

    Sensor(key: "Tp01", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp05", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp09", name: "CPU performance core 3", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp0D", name: "CPU performance core 4", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp0V", name: "CPU performance core 5", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp0Y", name: "CPU performance core 6", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp0b", name: "CPU performance core 7", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tp0e", name: "CPU performance core 8", group: .CPU, type: .temperature, platforms: Platform.m4Gen, average: true),

    Sensor(key: "Tg0G", name: "GPU 1", group: .GPU, type: .temperature, platforms: [.m4], average: true),
    Sensor(key: "Tg0H", name: "GPU 2", group: .GPU, type: .temperature, platforms: [.m4], average: true),
    Sensor(key: "Tg1U", name: "GPU 1", group: .GPU, type: .temperature, platforms: [.m4Pro, .m4Max], average: true),
    Sensor(key: "Tg1k", name: "GPU 2", group: .GPU, type: .temperature, platforms: [.m4Pro, .m4Max], average: true),

    Sensor(key: "Tg0K", name: "GPU 3", group: .GPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tg0L", name: "GPU 4", group: .GPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tg0d", name: "GPU 5", group: .GPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tg0e", name: "GPU 6", group: .GPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tg0j", name: "GPU 7", group: .GPU, type: .temperature, platforms: Platform.m4Gen, average: true),
    Sensor(key: "Tg0k", name: "GPU 8", group: .GPU, type: .temperature, platforms: Platform.m4Gen, average: true),

    Sensor(key: "Tm0p", name: "Memory Proximity 1", group: .sensor, type: .temperature, platforms: Platform.m4Gen),
    Sensor(key: "Tm1p", name: "Memory Proximity 2", group: .sensor, type: .temperature, platforms: Platform.m4Gen),
    Sensor(key: "Tm2p", name: "Memory Proximity 3", group: .sensor, type: .temperature, platforms: Platform.m4Gen),

    // M5
    Sensor(key: "Tp00", name: "CPU super core 1", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp04", name: "CPU super core 2", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp08", name: "CPU super core 3", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0C", name: "CPU super core 4", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0G", name: "CPU super core 5", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0K", name: "CPU super core 6", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),

    Sensor(key: "Tp0O", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0R", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0U", name: "CPU performance core 3", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0X", name: "CPU performance core 4", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0a", name: "CPU performance core 5", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0d", name: "CPU performance core 6", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0g", name: "CPU performance core 7", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0j", name: "CPU performance core 8", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0m", name: "CPU performance core 9", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0p", name: "CPU performance core 10", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0u", name: "CPU performance core 11", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tp0y", name: "CPU performance core 12", group: .CPU, type: .temperature, platforms: Platform.m5Gen, average: true),

    Sensor(key: "Tg0U", name: "GPU 1", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg0X", name: "GPU 2", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg0d", name: "GPU 3", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg0g", name: "GPU 4", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg0j", name: "GPU 5", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg1Y", name: "GPU 6", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg1c", name: "GPU 7", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),
    Sensor(key: "Tg1g", name: "GPU 8", group: .GPU, type: .temperature, platforms: Platform.m5Gen, average: true),

    // M6

    Sensor(key: "Tp0j", name: "CPU super core 1", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0g", name: "CPU super core 2", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp09", name: "CPU super core 3", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp07", name: "CPU super core 4", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),

    Sensor(key: "Tp0m", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0L", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0I", name: "CPU performance core 3", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0d", name: "CPU performance core 4", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0E", name: "CPU performance core 5", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0G", name: "CPU performance core 6", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp0b", name: "CPU performance core 7", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tp05", name: "CPU performance core 8", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),

    Sensor(key: "Te07", name: "CPU efficiency core 1", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Te08", name: "CPU efficiency core 2", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Te09", name: "CPU efficiency core 3", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Te0c", name: "CPU efficiency core 4", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Te0h", name: "CPU efficiency core 5", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Te0i", name: "CPU efficiency core 6", group: .CPU, type: .temperature, platforms: Platform.m6Gen, average: true),

    Sensor(key: "Tg1e", name: "GPU 1", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg0d", name: "GPU 2", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg0c", name: "GPU 3", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg0b", name: "GPU 4", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg1c", name: "GPU 5", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg1d", name: "GPU 6", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg07", name: "GPU 7", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg1f", name: "GPU 8", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg09", name: "GPU 9", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg0a", name: "GPU 10", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg1g", name: "GPU 11", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),
    Sensor(key: "Tg1h", name: "GPU 12", group: .GPU, type: .temperature, platforms: Platform.m6Gen, average: true),

    // A18 Pro
    Sensor(key: "Te05", name: "CPU efficiency core 1", group: .CPU, type: .temperature, platforms: [Platform.a18Pro], average: true),
    Sensor(key: "Te0S", name: "CPU efficiency core 2", group: .CPU, type: .temperature, platforms: [Platform.a18Pro], average: true),

    Sensor(key: "Tp05", name: "CPU performance core 1", group: .CPU, type: .temperature, platforms: [Platform.a18Pro], average: true),
    Sensor(key: "Tp0D", name: "CPU performance core 2", group: .CPU, type: .temperature, platforms: [Platform.a18Pro], average: true),

    Sensor(key: "Tg05", name: "GPU 1", group: .GPU, type: .temperature, platforms: [Platform.a18Pro], average: true),
    Sensor(key: "Tg0D", name: "GPU 2", group: .GPU, type: .temperature, platforms: [Platform.a18Pro], average: true),
    Sensor(key: "Tg0L", name: "GPU 3", group: .GPU, type: .temperature, platforms: [Platform.a18Pro], average: true),
    Sensor(key: "Tg0e", name: "GPU 4", group: .GPU, type: .temperature, platforms: [Platform.a18Pro], average: true),

    // Apple Silicon
    Sensor(key: "TaLP", name: "Airflow left", group: .sensor, type: .temperature, platforms: Platform.apple),
    Sensor(key: "TaRF", name: "Airflow right", group: .sensor, type: .temperature, platforms: Platform.apple),

    Sensor(key: "TH0x", name: "NAND", group: .system, type: .temperature, platforms: Platform.apple),
    Sensor(key: "TB1T", name: "Battery 1", group: .system, type: .temperature, platforms: Platform.apple),
    Sensor(key: "TB2T", name: "Battery 2", group: .system, type: .temperature, platforms: Platform.apple),
    Sensor(key: "TW0P", name: "Airport", group: .system, type: .temperature, platforms: Platform.apple),

    // Voltage
    Sensor(key: "VCAC", name: "CPU IA", group: .CPU, type: .voltage, platforms: Platform.all),
    Sensor(key: "VCSC", name: "CPU System Agent", group: .CPU, type: .voltage, platforms: Platform.all),
    Sensor(key: "VC%C", name: "CPU Core %", group: .CPU, type: .voltage, platforms: Platform.all),

    Sensor(key: "VCTC", name: "GPU Intel Graphics", group: .GPU, type: .voltage, platforms: Platform.all),
    Sensor(key: "VG0C", name: "GPU", group: .GPU, type: .voltage, platforms: Platform.all),

    Sensor(key: "VM0R", name: "Memory", group: .system, type: .voltage, platforms: Platform.all),
    Sensor(key: "Vb0R", name: "CMOS", group: .system, type: .voltage, platforms: Platform.all),

    Sensor(key: "VD0R", name: "DC In", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "VP0R", name: "12V rail", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "Vp0C", name: "12V vcc", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "VV2S", name: "3V", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "VR3R", name: "3.3V", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "VV1S", name: "5V", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "VV9S", name: "12V", group: .sensor, type: .voltage, platforms: Platform.all),
    Sensor(key: "VeES", name: "PCI 12V", group: .sensor, type: .voltage, platforms: Platform.all),

    // Current
    Sensor(key: "IC0R", name: "CPU High side", group: .sensor, type: .current, platforms: Platform.all),
    Sensor(key: "IG0R", name: "GPU High side", group: .sensor, type: .current, platforms: Platform.all),
    Sensor(key: "ID0R", name: "DC In", group: .sensor, type: .current, platforms: Platform.all),
    Sensor(key: "IBAC", name: "Battery", group: .sensor, type: .current, platforms: Platform.all),
    Sensor(key: "IDBR", name: "Brightness", group: .sensor, type: .current, platforms: Platform.all),
    Sensor(key: "IU1R", name: "Thunderbolt Left", group: .sensor, type: .current, platforms: Platform.all),
    Sensor(key: "IU2R", name: "Thunderbolt Right", group: .sensor, type: .current, platforms: Platform.all),

    // Power
    Sensor(key: "PC0C", name: "CPU Core", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCAB", name: "CPU A core power (PCAB)", group: .CPU, type: .power, platforms: [.intel]),
    Sensor(key: "PCAC", name: "CPU A core power (PCAC)", group: .CPU, type: .power, platforms: [.intel]),
    Sensor(key: "PCBB", name: "CPU B core power (PCBB)", group: .CPU, type: .power, platforms: [.intel]),
    Sensor(key: "PCBC", name: "CPU B core power (PCBC)", group: .CPU, type: .power, platforms: [.intel]),
    Sensor(key: "PCAM", name: "CPU Core (IMON)", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCPC", name: "CPU Package", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCTR", name: "CPU Total", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCPT", name: "CPU Package total", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCPR", name: "CPU Package total (SMC)", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PC0R", name: "CPU Computing high side", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PC0G", name: "CPU GFX", group: .CPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCEC", name: "CPU VccEDRAM", group: .CPU, type: .power, platforms: Platform.all),

    Sensor(key: "PCPG", name: "GPU Intel Graphics", group: .GPU, type: .power, platforms: Platform.all),
    Sensor(key: "PG0C", name: "GPU", group: .GPU, type: .power, platforms: Platform.all),
    Sensor(key: "PG0R", name: "GPU 1", group: .GPU, type: .power, platforms: Platform.all),
    Sensor(key: "PG1R", name: "GPU 2", group: .GPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCGC", name: "Intel GPU", group: .GPU, type: .power, platforms: Platform.all),
    Sensor(key: "PCGM", name: "Intel GPU (IMON)", group: .GPU, type: .power, platforms: Platform.all),

    Sensor(key: "PC3C", name: "RAM", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PPBR", name: "Battery", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PD0R", name: "DC In Rail Power", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PDTR", name: "DC In", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PMTR", name: "Memory Total", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PSTR", name: "System Total", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PN0C", name: "Northbridge", group: .system, type: .power, platforms: [.intel]),

    Sensor(key: "PU1R", name: "Thunderbolt Left", group: .sensor, type: .power, platforms: Platform.all),
    Sensor(key: "PU2R", name: "Thunderbolt Right", group: .sensor, type: .power, platforms: Platform.all),

    Sensor(key: "PDBR", name: "Power Delivery Brightness", group: .sensor, type: .power, platforms: Platform.m1Gen + Platform.m4Gen),
    Sensor(key: "PBwo", name: "Display Backlight", group: .sensor, type: .power, platforms: Platform.m5Gen + [Platform.a18Pro]),
    Sensor(key: "PBLR", name: "Display Backlight", group: .sensor, type: .power, platforms: Platform.m6Gen)
]

internal let HIDSensorsList: [Sensor] = [
    Sensor(key: "pACC MTR Temp Sensor%", name: "CPU performance core %", group: .CPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "eACC MTR Temp Sensor%", name: "CPU efficiency core %", group: .CPU, type: .temperature, platforms: Platform.all),

    Sensor(key: "GPU MTR Temp Sensor%", name: "GPU core %", group: .GPU, type: .temperature, platforms: Platform.all),
    Sensor(key: "SOC MTR Temp Sensor%", name: "SOC core %", group: .sensor, type: .temperature, platforms: Platform.all),
    Sensor(key: "ANE MTR Temp Sensor%", name: "Neural engine %", group: .sensor, type: .temperature, platforms: Platform.all),
    Sensor(key: "ISP MTR Temp Sensor%", name: "Image Signal Processor %", group: .sensor, type: .temperature, platforms: Platform.all),

    Sensor(key: "PMGR SOC Die Temp Sensor%", name: "Power manager die %", group: .sensor, type: .temperature, platforms: Platform.all),
    Sensor(key: "PMU tdev%", name: "Power management unit dev %", group: .sensor, type: .temperature, platforms: Platform.all),
    Sensor(key: "PMU tdie%", name: "Power management unit die %", group: .sensor, type: .temperature, platforms: Platform.all),

    Sensor(key: "gas gauge battery", name: "Battery", group: .sensor, type: .temperature, platforms: Platform.all),
    Sensor(key: "NAND CH% temp", name: "Disk %", group: .system, type: .temperature, platforms: Platform.all)
]
