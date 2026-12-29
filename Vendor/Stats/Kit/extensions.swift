//
//  extensions.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import SwiftUI

internal final class RegexCache {
    static let shared = RegexCache()

    private var cache: [String: NSRegularExpression] = [:]
    private let lock = NSLock()

    func regex(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        let key = "\(options.rawValue):\(pattern)"

        self.lock.lock()
        defer { self.lock.unlock() }

        if let cached = self.cache[key] {
            return cached
        }

        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        self.cache[key] = regex
        return regex
    }
}

internal final class FormatterCache {
    static let shared = FormatterCache()

    private var byteCount: [ByteCountFormatter.CountStyle: ByteCountFormatter] = [:]
    private var number: [Int: NumberFormatter] = [:]
    private var measurement: [Int: MeasurementFormatter] = [:]
    private let lock = NSLock()

    func readableMemory(_ bytes: Int64, style: ByteCountFormatter.CountStyle) -> String {
        if bytes == 0 {
            return "0 KB"
        }

        self.lock.lock()
        defer { self.lock.unlock() }

        let formatter: ByteCountFormatter
        if let cached = self.byteCount[style] {
            formatter = cached
        } else {
            formatter = ByteCountFormatter()
            formatter.countStyle = style
            formatter.includesUnit = true
            formatter.isAdaptive = true
            self.byteCount[style] = formatter
        }
        return formatter.string(fromByteCount: bytes)
    }

    func decimal(_ value: Double, fractionDigits: Int) -> String? {
        self.lock.lock()
        defer { self.lock.unlock() }

        let formatter: NumberFormatter
        if let cached = self.number[fractionDigits] {
            formatter = cached
        } else {
            formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.decimalSeparator = "."
            formatter.usesGroupingSeparator = false
            formatter.minimumFractionDigits = fractionDigits
            formatter.maximumFractionDigits = fractionDigits

            self.number[fractionDigits] = formatter
        }
        return formatter.string(from: NSNumber(value: value))
    }

    func temperature(_ measurement: Measurement<UnitTemperature>, fractionDigits: Int) -> String {
        self.lock.lock()
        defer { self.lock.unlock() }

        let formatter: MeasurementFormatter
        if let cached = self.measurement[fractionDigits] {
            formatter = cached
        } else {
            formatter = MeasurementFormatter()
            formatter.locale = Locale(identifier: "en_US")
            formatter.numberFormatter.maximumFractionDigits = fractionDigits
            if fractionDigits != 0 {
                formatter.numberFormatter.minimumFractionDigits = fractionDigits
            }
            formatter.unitOptions = .providedUnit
            self.measurement[fractionDigits] = formatter
        }
        return formatter.string(from: measurement)
    }
}

public final class ProcessIconCache {
    public static let shared = ProcessIconCache()

    private let cache = NSCache<NSString, NSImage>()

    init() {
        self.cache.countLimit = 256
    }

    public func icon(for pid: Int, startTime: UInt64?) -> NSImage {
        guard let processID = pid_t(exactly: pid), processID > 0 else { return Constants.defaultProcessIcon }
        let key = "\(pid)-\(startTime ?? 0)" as NSString
        if let cached = self.cache.object(forKey: key) {
            return cached
        }
        let icon = NSRunningApplication(processIdentifier: processID)?.icon ?? Constants.defaultProcessIcon
        self.cache.setObject(icon, forKey: key)
        return icon
    }
}

extension String: @retroactive LocalizedError {
    public var errorDescription: String? { return self }

    public var digits: String {
        return self.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
    }

    public func condenseWhitespace() -> String {
        let components = self.components(separatedBy: .whitespacesAndNewlines)
        return components.filter { !$0.isEmpty }.joined(separator: " ")
    }

    public func findAndCrop(pattern: String) -> (cropped: String, remain: String) {
        guard let regex = RegexCache.shared.regex(pattern) else {
            return ("", self)
        }
        let range = NSRange(self.startIndex..., in: self)

        if let match = regex.firstMatch(in: self, options: [], range: range) {
            if let range = Range(match.range, in: self) {
                let cropped = String(self[range]).trimmingCharacters(in: .whitespaces)
                var remaining = self
                remaining.removeSubrange(range)
                return (cropped, remaining.trimmingCharacters(in: .whitespaces))
            }
        }

        return ("", self)
    }

    public func find(pattern: String) -> String {
        guard let regex = RegexCache.shared.regex(pattern) else {
            return ""
        }
        let stringRange = NSRange(self.startIndex..., in: self)

        if let searchRange = regex.firstMatch(in: self, options: [], range: stringRange),
           let matchRange = Range(searchRange.range, in: self) {
            return String(self[matchRange]).trimmingCharacters(in: .whitespaces)
        }

        return ""
    }

    public var trimmed: String {
        var buf = [UInt8]()
        var trimming = true
        for c in self.utf8 {
            if trimming && c < 33 { continue }
            trimming = false
            buf.append(c)
        }

        while let last = buf.last, last < 33 {
            buf.removeLast()
        }

        buf.append(0)
        return String(cString: buf)
    }

    public func matches(_ regex: String) -> Bool {
        return self.range(of: regex, options: .regularExpression, range: nil, locale: nil) != nil
    }

    public func removedRegexMatches(pattern: String, replaceWith: String = "") -> String {
        guard let regex = RegexCache.shared.regex(pattern, options: .caseInsensitive) else {
            return self
        }
        let range = NSRange(location: 0, length: self.count)
        return regex.stringByReplacingMatches(in: self, options: [], range: range, withTemplate: replaceWith)
    }

    func removingWhitespaces() -> String {
        return self.components(separatedBy: .whitespaces).joined()
    }
}

public extension Double {
    func roundTo(decimalPlaces: Int) -> String {
        return NSString(format: "%.\(decimalPlaces)f" as NSString, self) as String
    }

    func rounded(toPlaces places: Int) -> Double {
        let divisor = pow(10.0, Double(places))
        return (self * divisor).rounded() / divisor
    }

    func usageColor(zones: colorZones = (0.6, 0.8), reversed: Bool = false) -> Color {
        let firstColor = Color.blue
        let secondColor = SColor.orange.color
        let thirdColor = SColor.red.color

        if reversed {
            switch self {
            case 0...zones.orange:
                return thirdColor
            case zones.orange...zones.red:
                return secondColor
            default:
                return firstColor
            }
        } else {
            switch self {
            case 0...zones.orange:
                return firstColor
            case zones.orange...zones.red:
                return secondColor
            default:
                return thirdColor
            }
        }
    }

    func secondsToHoursMinutesSeconds() -> (Int, Int) {
        let mins = (self.truncatingRemainder(dividingBy: 3600)) / 60
        return (Int(self / 3600), Int(mins))
    }

    func printSecondsToHoursMinutesSeconds(short: Bool = false) -> String {
        let (h, m) = self.secondsToHoursMinutesSeconds()

        if self == 0 || h < 0 || m < 0 {
            return "n/a"
        }

        let minutes = m > 9 ? "\(m)" : "0\(m)"

        if short {
            return "\(h):\(minutes)"
        }

        if h == 0 {
            return "\(minutes)min"
        } else if m == 0 {
            return "\(h)h"
        }

        return "\(h)h \(minutes)min"
    }

    /// Convert cumulative IOReport energy to joules before computing a rate.
    /// Treat unsupported units as missing data, even for an idle device.
    func joules(_ unit: String) -> Double? {
        guard isFinite, self >= 0 else { return nil }
        switch unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "j": return self
        case "mj": return self / 1e3
        case "uj", "µj", "μj": return self / 1e6
        case "nj": return self / 1e9
        case "pj": return self / 1e12
        default: return nil
        }
    }
}

public extension OperatingSystemVersion {
    func getFullVersion(separator: String = ".") -> String {
        return "\(self.majorVersion)\(separator)\(self.minorVersion)\(separator)\(self.patchVersion)"
    }
}

extension URL {
    func checkFileExist() -> Bool {
        return FileManager.default.fileExists(atPath: self.path)
    }
}

public extension Data {
    var socketAddress: sockaddr {
        return self.withUnsafeBytes { $0.load(as: sockaddr.self) }
    }
}

public extension Date {
    func convertToTimeZone(_ timeZone: TimeZone) -> Date {
        return self.addingTimeInterval(TimeInterval(timeZone.secondsFromGMT(for: self) - TimeZone.current.secondsFromGMT(for: self)))
    }

    func currentTimeSeconds() -> Int {
        return Int(self.timeIntervalSince1970)
    }
}

public extension TimeZone {
    init(from: String) {
        if let tz = TimeZone(identifier: from) {
            self = tz
            return
        }

        if from == "local" {
            self = TimeZone.current
            return
        }

        let arr = from.split(separator: ":")
        guard !arr.isEmpty else {
            self = TimeZone.current
            return
        }

        var secondsFromGMT = 0
        if arr.indices.contains(0), let h = Int(arr[0]) {
            secondsFromGMT += h*3600
        }
        if arr.indices.contains(1), let m = Int(arr[1]) {
            if secondsFromGMT < 0 {
                secondsFromGMT -= m*60
            } else {
                secondsFromGMT += m*60
            }
        }

        if let tz = TimeZone(secondsFromGMT: secondsFromGMT) {
            self = tz
        } else {
            self = TimeZone.current
        }
    }
}
