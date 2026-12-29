//
//  helpers.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 29/09/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//
// swiftlint:disable file_length

import Foundation
import IOKit

public let machHostPort: mach_port_t = mach_host_self()

public protocol KeyValue_p {
    var key: String { get }
    var value: String { get }
}

public struct KeyValue_t: KeyValue_p, Codable {
    public let key: String
    public let value: String
    public let additional: Any?

    private enum CodingKeys: String, CodingKey {
        case key, value
    }

    public init(key: String, value: String, additional: Any? = nil) {
        self.key = key
        self.value = value
        self.additional = additional
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decode(String.self, forKey: .key)
        self.value = try container.decode(String.self, forKey: .value)
        self.additional = nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.key, forKey: .key)
        try container.encode(self.value, forKey: .value)
    }
}

public struct Units {
    public let bytes: Int64

    public init(bytes: Int64) {
        self.bytes = bytes
    }

    public var kilobytes: Double {
        return Double(self.bytes) / 1_000
    }
    public var megabytes: Double {
        return self.kilobytes / 1_000
    }
    public var gigabytes: Double {
        return self.megabytes / 1_000
    }
    public var terabytes: Double {
        return self.gigabytes / 1_000
    }

    public func getReadableTuple(base: DataSizeBase = .byte, unit: String = NetworkSpeedUnitAuto) -> (String, String) {
        let stringBase = base == .byte ? "B" : "b"
        let multiplier: Double = base == .byte ? 1 : 8

        if let fixedUnit = networkSpeedSizeUnit(from: unit), let speedPrefix = networkSpeedPrefix(from: unit) {
            let value = self.toUnit(fixedUnit) * multiplier
            return (self.formatSpeedValue(value), "\(speedPrefix)\(stringBase)/s")
        }

        let value: Double = Double(self.bytes) * multiplier
        switch value {
        case ..<1_000:
            return ("0", "K\(stringBase)/s")
        case 1_000..<1_000_000:
            return (String(format: "%.0f", value/1_000), "K\(stringBase)/s")
        case 1_000_000..<100_000_000:
            return (String(format: "%.1f", value/1_000_000), "M\(stringBase)/s")
        case 100_000_000..<1_000_000_000:
            return (String(format: "%.0f", value/1_000_000), "M\(stringBase)/s")
        case 1_000_000_000..<1_000_000_000_000:
            return (String(format: "%.1f", value/1_000_000_000), "G\(stringBase)/s")
        default:
            return (String(format: "%.1f", value/1_000_000_000_000), "T\(stringBase)/s")
        }
    }

    public func getReadableSpeed(base: DataSizeBase = .byte, unit: String = NetworkSpeedUnitAuto, omitUnits: Bool = false) -> String {
        let readable = self.getReadableTuple(base: base, unit: unit)
        return omitUnits ? readable.0 : "\(readable.0) \(readable.1)"
    }

    public func getReadableMemory(style: ByteCountFormatter.CountStyle = .file) -> String {
        return FormatterCache.shared.readableMemory(Int64(self.bytes), style: style)
    }

    public func toUnit(_ unit: SizeUnit) -> Double {
        switch unit {
        case .KB: return self.kilobytes
        case .MB: return self.megabytes
        case .GB: return self.gigabytes
        case .TB: return self.terabytes
        default: return Double(self.bytes)
        }
    }

    private func formatSpeedValue(_ value: Double) -> String {
        return FormatterCache.shared.decimal(value, fractionDigits: 2) ?? String(format: "%.2f", value)
    }
}

public struct DiskSize {
    public let value: Int64

    public init(_ size: Int64) {
        self.value = size
    }

    public var kilobytes: Double {
        return Double(self.value) / 1_000
    }
    public var megabytes: Double {
        return self.kilobytes / 1_000
    }
    public var gigabytes: Double {
        return self.megabytes / 1_000
    }
    public var terabytes: Double {
        return self.gigabytes / 1_000
    }

    public func getReadableMemory() -> String {
        switch self.value {
        case 0..<1_000:
            return "0 KB"
        case 1_000..<(1_000 * 1_000):
            return String(format: "%.0f KB", self.kilobytes)
        case 1_000..<(1_000 * 1_000 * 1_000):
            return String(format: "%.0f MB", self.megabytes)
        case 1_000..<(1_000 * 1_000 * 1_000 * 1_000):
            return String(format: "%.1f GB", self.gigabytes)
        case (1_000 * 1_000 * 1_000 * 1_000)...Int64.max:
            return String(format: "%.1f TB", self.terabytes)
        default:
            return String(format: "%.0f KB", self.kilobytes)
        }
    }
}

public extension Array where Element: Hashable {
    func difference(from other: [Element]) -> [Element] {
        let thisSet = Set(self)
        let otherSet = Set(other)
        return Array(thisSet.symmetricDifference(otherSet))
    }
}

public struct TopProcess: Codable, Process_p {
    public var pid: Int
    public var name: String
    public var usage: Double
    public var startTime: UInt64?

    public init(pid: Int, name: String, usage: Double) {
        self.pid = pid
        self.name = name
        self.usage = usage
    }
}

public func fetchIOService(_ name: String) -> [NSDictionary]? {
    var iterator: io_iterator_t = io_iterator_t()
    var obj: io_registry_entry_t = 1
    var list: [NSDictionary] = []

    let result = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator)
    if result != kIOReturnSuccess {
        print("Error IOServiceGetMatchingServices(): " + (String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error"))
        return nil
    }

    while obj != 0 {
        obj = IOIteratorNext(iterator)
        if let props = getIOProperties(obj) {
            list.append(props)
        }
        IOObjectRelease(obj)
    }
    IOObjectRelease(iterator)

    return list.isEmpty ? nil : list
}

public func getIOProperties(_ entry: io_registry_entry_t) -> NSDictionary? {
    var properties: Unmanaged<CFMutableDictionary>? = nil

    if IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) != kIOReturnSuccess {
        return nil
    }

    defer {
        properties?.release()
    }

    return properties?.takeUnretainedValue()
}

internal func getIOName(_ entry: io_registry_entry_t) -> String? {
    let pointer = UnsafeMutablePointer<io_name_t>.allocate(capacity: 1)
    defer { pointer.deallocate() }

    let result = IORegistryEntryGetName(entry, pointer)
    if result != kIOReturnSuccess {
        print("Error IORegistryEntryGetName(): " + (String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error"))
        return nil
    }

    return String(cString: UnsafeRawPointer(pointer).assumingMemoryBound(to: CChar.self))
}

internal func convertCFDataToArr(_ data: CFData, _ isM4OrLater: Bool = false) -> [Int32] {
    let length = CFDataGetLength(data)
    var bytes = [UInt8](repeating: 0, count: length)
    CFDataGetBytes(data, CFRange(location: 0, length: length), &bytes)

    var multiplier: UInt32 = 1000 * 1000
    if isM4OrLater {
        multiplier = 1000
    }

    var arr: [Int32] = []
    var chunks = stride(from: 0, to: bytes.count, by: 8).map { Array(bytes[$0..<min($0 + 8, bytes.count)])}
    for chunk in chunks {
        let v = UInt32(chunk[0]) | UInt32(chunk[1]) << 8 | UInt32(chunk[2]) << 16 | UInt32(chunk[3]) << 24
        arr.append(Int32(v / multiplier))
    }
    bytes.removeAll()
    chunks.removeAll()

    return arr
}

public func localizedString(_ key: String, _ params: String..., comment: String = "") -> String {
    var string = NSLocalizedString(key, bundle: Bundle(for: Store.self), comment: comment)
    if !params.isEmpty {
        for (index, param) in params.enumerated() {
            string = string.replacingOccurrences(of: "%\(index)", with: param)
        }
    }
    return string
}

public extension UnitTemperature {
    private static let systemLock = NSLock()
    private static var systemCache: UnitTemperature? = nil
    private static let localeObserver: NSObjectProtocol = NotificationCenter.default.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil) { _ in
        UnitTemperature.systemLock.lock()
        UnitTemperature.systemCache = nil
        UnitTemperature.systemLock.unlock()
    }

    static var system: UnitTemperature {
        _ = self.localeObserver
        self.systemLock.lock()
        defer { self.systemLock.unlock() }
        if let cached = self.systemCache {
            return cached
        }
        let unit = systemUnit(for: .current)
        self.systemCache = unit
        return unit
    }

    internal static func systemUnit(for locale: Locale) -> UnitTemperature {
        if #available(macOS 13, *) {
            return UnitTemperature(forLocale: locale)
        }
        // Kit also targets macOS 12. Compare like-for-like localized strings
        // because the Celsius symbol is not always written with a Latin C.
        let formatter = MeasurementFormatter()
        formatter.locale = locale
        let zero = Measurement(value: 0, unit: UnitTemperature.celsius)
        let preferred = formatter.string(from: zero)
        formatter.unitOptions = .providedUnit
        return preferred == formatter.string(from: zero) ? .celsius : .fahrenheit
    }

    static var current: UnitTemperature {
        let stringUnit: String = Store.shared.string(key: "temperature_units", defaultValue: "system")
        var unit = UnitTemperature.system
        if stringUnit != "system" {
            if let value = TemperatureUnits.first(where: { $0.key == stringUnit }), let temperatureUnit = value.additional as? UnitTemperature {
                unit = temperatureUnit
            }
        }
        return unit
    }
}

public func temperature(_ value: Double, defaultUnit: UnitTemperature = UnitTemperature.celsius, fractionDigits: Int = 0) -> String {
    var measurement = Measurement(value: value, unit: defaultUnit)
    measurement.convert(to: UnitTemperature.current)

    return FormatterCache.shared.temperature(measurement, fractionDigits: fractionDigits)
}

public func sysctlByName(_ name: String) -> Int64 {
    var num: Int64 = 0
    var size = MemoryLayout<Int64>.size

    if sysctlbyname(name, &num, &size, nil, 0) != 0 {
        print(POSIXError.Code(rawValue: errno).map { POSIXError($0) } ?? CocoaError(.fileReadUnknown))
    }

    return num
}

internal func saveNSStatusItemPosition(id: String) {
    guard let position = UserDefaults.standard.object(forKey: "NSStatusItem Preferred Position \(id)") as? NSNumber else { return }
    Store.shared.set(key: "NSStatusItem Restore Position \(id)", value: position.intValue)
}
internal func restoreNSStatusItemPosition(id: String) {
    let prevPosition = Store.shared.int(key: "NSStatusItem Restore Position \(id)", defaultValue: -1)
    if prevPosition != -1 {
        UserDefaults.standard.set(prevPosition, forKey: "NSStatusItem Preferred Position \(id)")
        Store.shared.remove("NSStatusItem Restore Position \(id)")
    }
}

public func countryFlag(_ code: String) -> String? {
    let uppercased = code.uppercased()
    guard uppercased.count == 2 else { return nil }
    let scalars = uppercased.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }
    return scalars.count == 2 ? String(String.UnicodeScalarView(scalars)) : nil
}
