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

import Cocoa
import Carbon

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

public class LabelField: NSTextField {
    public init(frame: NSRect = NSRect.zero, _ label: String = "", size: CGFloat = 12) {
        super.init(frame: frame)

        self.isEditable = false
        self.isSelectable = false
        self.isBezeled = false
        self.wantsLayer = true
        self.backgroundColor = .clear
        self.canDrawSubviewsIntoLayer = true

        self.stringValue = label
        self.textColor = .secondaryLabelColor
        self.alignment = .natural
        self.font = NSFont.systemFont(ofSize: size, weight: .regular)

        self.cell?.truncatesLastVisibleLine = true
        self.cell?.usesSingleLineMode = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class ValueField: NSTextField {
    public init(frame: NSRect = NSRect.zero, _ value: String = "", size: CGFloat = 13) {
        super.init(frame: frame)

        self.isEditable = false
        self.isSelectable = false
        self.isBezeled = false
        self.wantsLayer = true
        self.backgroundColor = .clear
        self.canDrawSubviewsIntoLayer = true

        self.stringValue = value
        self.textColor = .textColor
        self.alignment = .trailing
        self.font = NSFont.systemFont(ofSize: size, weight: .medium)

        self.cell?.usesSingleLineMode = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public var isRTL: Bool {
    NSApp.userInterfaceLayoutDirection == .rightToLeft
}

public extension NSTextAlignment {
    static var trailing: NSTextAlignment {
        isRTL ? .left : .right
    }
}

public extension NSBezierPath {
    func addArrow(start: CGPoint, end: CGPoint, pointerLineLength: CGFloat, arrowAngle: CGFloat) {
        self.move(to: start)
        self.line(to: end)

        let startEndAngle = atan((end.y - start.y) / (end.x - start.x)) + ((end.x - start.x) < 0 ? CGFloat(Double.pi) : 0)
        let arrowLine1 = CGPoint(
            x: end.x + pointerLineLength * cos(CGFloat(Double.pi) - startEndAngle + arrowAngle),
            y: end.y - pointerLineLength * sin(CGFloat(Double.pi) - startEndAngle + arrowAngle)
        )
        let arrowLine2 = CGPoint(
            x: end.x + pointerLineLength * cos(CGFloat(Double.pi) - startEndAngle - arrowAngle),
            y: end.y - pointerLineLength * sin(CGFloat(Double.pi) - startEndAngle - arrowAngle)
        )

        self.line(to: arrowLine1)
        self.move(to: end)
        self.line(to: arrowLine2)
    }
}

public func separatorView(_ title: String, origin: NSPoint = NSPoint(x: 0, y: 0), width: CGFloat = 0, rightInset: CGFloat = 0) -> NSView {
    let view: NSView = NSView(frame: NSRect(x: origin.x, y: origin.y, width: width, height: 30))
    view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true

    let labelView = NSTextField(labelWithString: title)
    labelView.translatesAutoresizingMaskIntoConstraints = false
    labelView.alignment = .center
    labelView.font = .systemFont(ofSize: 11)
    labelView.textColor = .secondaryLabelColor
    labelView.alphaValue = 0.65
    labelView.setContentHuggingPriority(.required, for: .horizontal)
    labelView.setContentCompressionResistancePriority(.required, for: .horizontal)

    let leftLine = NSBox()
    leftLine.translatesAutoresizingMaskIntoConstraints = false
    leftLine.boxType = .separator

    let rightLine = NSBox()
    rightLine.translatesAutoresizingMaskIntoConstraints = false
    rightLine.boxType = .separator

    view.addSubview(leftLine)
    view.addSubview(labelView)
    view.addSubview(rightLine)

    let gap: CGFloat = 8
    NSLayoutConstraint.activate([
        labelView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        labelView.centerYAnchor.constraint(equalTo: view.centerYAnchor),

        leftLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
        leftLine.trailingAnchor.constraint(equalTo: labelView.leadingAnchor, constant: -gap),
        leftLine.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        leftLine.heightAnchor.constraint(equalToConstant: 1),

        rightLine.leadingAnchor.constraint(equalTo: labelView.trailingAnchor, constant: gap),
        rightLine.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -rightInset),
        rightLine.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        rightLine.heightAnchor.constraint(equalToConstant: 1)
    ])

    return view
}

public func popupRow(_ view: NSView? = nil, title: String, value: String, multiline: Bool = false) -> (LabelField, ValueField, NSView) {
    let lines: CGFloat = CGFloat(multiline ? value.filter { $0 == "\n" }.count + 1 : 1)
    let width = view?.frame.width ?? 0
    let height = multiline ? ((lines*16) + (22-16)): 22

    let rowView: NSView = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

    let labelWidth = title.widthOfString(usingFont: .systemFont(ofSize: 12, weight: .regular)) + 4
    let labelView: LabelField = LabelField(frame: NSRect(x: isRTL ? width - labelWidth : 0, y: ((22-16)/2) + ((lines-1)*16), width: labelWidth, height: 16), title)
    let valueView: ValueField = ValueField(frame: NSRect(x: isRTL ? 0 : labelWidth, y: (22-16)/2, width: rowView.frame.width - labelWidth, height: multiline ? 16*lines : 16), value)

    if multiline {
        valueView.cell?.usesSingleLineMode = false
    }

    rowView.addSubview(labelView)
    rowView.addSubview(valueView)

    if let view = view as? NSStackView {
        rowView.heightAnchor.constraint(equalToConstant: rowView.bounds.height).isActive = true
        view.addArrangedSubview(rowView)
    } else if let view {
        view.addSubview(rowView)
    }

    return (labelView, valueView, rowView)
}

public func popupWithColorRow(_ view: NSView, color: NSColor, title: String, value: String) -> (ColorBlock, LabelField, ValueField) {
    let rowView: NSView = NSView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: 22))

    let width = rowView.frame.width
    let colorView: ColorBlock = ColorBlock(frame: NSRect(x: isRTL ? width - 13 : 3, y: 6, width: 10, height: 10), color: color)
    let labelWidth = min(180, title.widthOfString(usingFont: .systemFont(ofSize: 13, weight: .regular)) + 5)
    let labelView: LabelField = LabelField(frame: NSRect(x: isRTL ? width - 18 - labelWidth : 18, y: (22-16)/2, width: labelWidth, height: 16), title)
    let valueView: ValueField = ValueField(frame: NSRect(x: isRTL ? 0 : 18 + labelWidth, y: (22-16)/2, width: width - labelWidth - 18, height: 16), value)

    rowView.addSubview(colorView)
    rowView.addSubview(labelView)
    rowView.addSubview(valueView)

    if let view = view as? NSStackView {
        rowView.heightAnchor.constraint(equalToConstant: rowView.bounds.height).isActive = true
        view.addArrangedSubview(rowView)
    } else {
        view.addSubview(rowView)
    }

    return (colorView, labelView, valueView)
}

public extension Array where Element: Hashable {
    func difference(from other: [Element]) -> [Element] {
        let thisSet = Set(self)
        let otherSet = Set(other)
        return Array(thisSet.symmetricDifference(otherSet))
    }
}

public func toggleNSControlState(_ control: NSControl?, state: NSControl.StateValue) {
    if let checkbox = control as? NSSwitch {
        checkbox.state = state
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

public class ColorView: NSView {
    public var inactiveColor: NSColor = NSColor.lightGray.withAlphaComponent(0.75)

    private var color: NSColor
    private var state: Bool

    public init(frame: NSRect = NSRect.zero, color: NSColor, state: Bool = false, radius: CGFloat = 2) {
        self.color = color
        self.state = state

        super.init(frame: frame)

        self.wantsLayer = true
        self.layer?.backgroundColor = (state ? self.color : self.inactiveColor).cgColor
        self.layer?.cornerRadius = radius
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setState(_ newState: Bool) {
        if newState != self.state {
            self.layer?.backgroundColor = (newState ? self.color : self.inactiveColor).cgColor
            self.state = newState
        }
    }

    public func setColor(_ newColor: NSColor) {
        guard self.color != newColor else { return }
        self.color = newColor
        self.layer?.backgroundColor = newColor.cgColor
    }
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

public func process(path: String, arguments: [String], environment: [String: String]? = nil, timeout: TimeInterval? = nil) -> String? {
    guard let data = processData(path: path, arguments: arguments, environment: environment, timeout: timeout) else { return nil }
    return String(data: data, encoding: .utf8)
}

public func processList(path: String, arguments: [String], environment: [String: String]? = nil, timeout: TimeInterval? = nil) -> String? {
    guard let data = processData(path: path, arguments: arguments, environment: environment, timeout: timeout) else { return nil }
    // swiftlint:disable:next optional_data_string_conversion
    return String(decoding: data, as: UTF8.self)
}

private func processData(path: String, arguments: [String], environment: [String: String]?, timeout: TimeInterval?) -> Data? {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: path)
    task.arguments = arguments
    if let environment {
        task.environment = environment
    }

    let outputPipe = Pipe()
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = outputPipe
    task.standardError = FileHandle.nullDevice

    let exited = DispatchSemaphore(value: 0)
    if timeout != nil {
        task.terminationHandler = { _ in exited.signal() }
    }

    do {
        try task.run()
    } catch let err {
        outputPipe.fileHandleForReading.closeFile()
        outputPipe.fileHandleForWriting.closeFile()
        debug("\(path): \(err.localizedDescription)")
        return nil
    }

    func readOutput() -> Data? {
        defer { outputPipe.fileHandleForReading.closeFile() }
        let data = outputPipe.fileHandleForReading.readDataToEndOfFile()
        return data.isEmpty ? nil : data
    }

    guard let timeout else { return readOutput() }

    var outputData: Data?
    let drain = DispatchWorkItem {
        outputData = readOutput()
    }
    DispatchQueue.global().async(execute: drain)

    var timedOut = false
    if exited.wait(timeout: .now() + timeout) == .timedOut {
        timedOut = true
        task.terminate()
        if exited.wait(timeout: .now() + 2) == .timedOut {
            kill(task.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 2)
        }
    }

    guard drain.wait(timeout: .now() + 2) == .success else {
        error("\(path) did not exit within \(Int(timeout))s and could not be killed")
        return nil
    }

    if timedOut {
        error("\(path) did not exit within \(Int(timeout))s, terminated")
        return nil
    }

    return outputData
}

public class SettingsContainerView: NSStackView {
    public init() {
        super.init(frame: NSRect.zero)
        self.translatesAutoresizingMaskIntoConstraints = false
        self.orientation = .vertical
        self.spacing = Constants.Settings.margin
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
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

public func controlState(_ sender: NSControl) -> Bool {
    let state: NSControl.StateValue = sender is NSSwitch ? (sender as! NSSwitch).state : .off
    return state == .on
}

public enum IconScale {
    case small, medium, large, xlarge
}

public func iconFromSymbol(name: String, scale: IconScale) -> NSImage {
    let config: NSImage.SymbolConfiguration
    switch scale {
    case .small:
        config = NSImage.SymbolConfiguration(textStyle: .body, scale: .small)
    case .medium:
        config = NSImage.SymbolConfiguration(textStyle: .body, scale: .medium)
    case .large:
        config = NSImage.SymbolConfiguration(textStyle: .body, scale: .large)
    case .xlarge:
        config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular, scale: .large)
    }
    if let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil), let icon = symbol.withSymbolConfiguration(config) {
        return icon
    }
    return NSImage()
}

var isDarkMode: Bool {
    switch NSAppearance.currentDrawing().name {
    case .darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastVibrantDark:
        return true
    default:
        return false
    }
}

public class PreferencesSection: NSStackView {
    private let container: NSStackView = NSStackView()
    private var subtitleField: NSTextField?
    private var footerField: NSTextField?
    private var isSettingsGroup = false

    /// Use Cat's grouped form layout for settings, keeping preview cards compact.
    public convenience init(group title: String, _ rows: [PreferencesRow] = []) {
        self.init()
        self.isSettingsGroup = true
        self.alignment = .leading
        self.distribution = .fill
        self.spacing = 9
        self.setHuggingPriority(.defaultLow, for: .horizontal)

        let heading = NSTextField(labelWithString: localizedString(title))
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
        self.insertArrangedSubview(heading, at: 0)

        self.container.alignment = .leading
        self.container.distribution = .fill
        self.container.setHuggingPriority(.defaultLow, for: .horizontal)
        self.container.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        self.container.widthAnchor.constraint(equalTo: self.widthAnchor).isActive = true
        self.container.spacing = 0
        self.container.layer?.cornerRadius = 12
        self.container.layer?.borderWidth = 1
        self.updateLayer()
        for row in rows { self.add(row) }
    }

    public func setFooter(_ text: String) {
        if let field = self.footerField {
            field.stringValue = text
            return
        }
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .preferredFont(forTextStyle: .callout)
        field.textColor = .secondaryLabelColor
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.addArrangedSubview(field)
        field.widthAnchor.constraint(equalTo: self.widthAnchor).isActive = true
        self.footerField = field
    }

    public init(title: String = "", subtitle: String = "", accessory: NSView? = nil, id: String? = nil, _ components: [NSView] = []) {
        super.init(frame: .zero)

        self.orientation = .vertical
        self.setHuggingPriority(.required, for: .horizontal)
        self.spacing = 0
        if let id {
            self.identifier = NSUserInterfaceItemIdentifier(id)
        }

        if !title.isEmpty || !subtitle.isEmpty || accessory != nil {
            self.addHeader(title: title, subtitle: subtitle, accessory: accessory)
        }

        self.container.orientation = .vertical
        self.container.setHuggingPriority(.required, for: .horizontal)
        self.container.wantsLayer = true
        self.container.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.025).cgColor
        self.container.layer?.cornerRadius = Constants.Settings.margin
        self.container.edgeInsets = NSEdgeInsets(
            top: Constants.Settings.margin/1.25,
            left: Constants.Settings.margin,
            bottom: Constants.Settings.margin/1.25,
            right: Constants.Settings.margin
        )
        self.container.spacing = Constants.Settings.margin/1.25
        self.addArrangedSubview(self.container)

        for item in components {
            self.add(item)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func updateLayer() {
        if self.isSettingsGroup {
            self.container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            self.container.layer?.borderColor = NSColor.separatorColor.cgColor
        } else {
            self.container.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.025).cgColor
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        self.effectiveAppearance.performAsCurrentDrawingAppearance { self.updateLayer() }
    }

    private func addHeader(title: String, subtitle: String, accessory: NSView?) {
        let view = NSStackView()
        view.heightAnchor.constraint(equalToConstant: 26).isActive = true

        let space = NSView()
        space.widthAnchor.constraint(equalToConstant: 4).isActive = true

        let firstField: NSTextField = TextView()
        firstField.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        firstField.stringValue = title

        let secondField: NSTextField = TextView()
        secondField.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        secondField.textColor = .placeholderTextColor
        secondField.stringValue = subtitle
        self.subtitleField = secondField

        view.addArrangedSubview(space)
        view.addArrangedSubview(firstField)
        view.addArrangedSubview(NSView())
        view.addArrangedSubview(secondField)
        if let accessory {
            view.addArrangedSubview(accessory)
        }

        self.addArrangedSubview(view)
    }

    public func setSubtitle(_ value: String) {
        self.subtitleField?.stringValue = value
    }

    public func add(_ view: NSView) {
        if !self.container.arrangedSubviews.isEmpty {
            self.append(PreferencesSeparator())
        }
        self.append(view)
        self.superview?.invalidateIntrinsicContentSize()
    }

    private func append(_ view: NSView) {
        self.container.addArrangedSubview(view)
        if self.isSettingsGroup {
            let insets = self.container.edgeInsets
            view.widthAnchor.constraint(equalTo: self.container.widthAnchor, constant: -insets.left - insets.right).isActive = true
        }
    }

    public func delete(_ id: String) {
        let views = self.container.arrangedSubviews
        guard let index = views.firstIndex(where: { $0.identifier?.rawValue == id }) else { return }
        if views.count > 1 {
            views[index == 0 ? 1 : index - 1].removeFromSuperview()
        }
        views[index].removeFromSuperview()
        self.superview?.invalidateIntrinsicContentSize()
    }

    public func contains(_ id: String) -> Bool {
        self.container.subviews.contains(where: { $0.identifier?.rawValue == id })
    }

    public func setRowVisibility(_ at: Int, newState: Bool) {
        // Arranged subviews retain their indices while hidden views are detached.
        let views = self.container.arrangedSubviews
        let index = at * 2
        guard views.indices.contains(index), views[index].isHidden == newState else { return }
        views[index].isHidden = !newState
        if views.count > 1 {
            views[index == 0 ? 1 : index - 1].isHidden = !newState
        }
        self.superview?.invalidateIntrinsicContentSize()
    }
    public func setRowVisibility(_ id: String, newState: Bool) {
        guard let at = self.container.arrangedSubviews.firstIndex(where: { $0.identifier?.rawValue == id }) else { return }
        self.setRowVisibility(at/2, newState: newState)
    }
    public func setRowVisibility(_ row: PreferencesRow, newState: Bool) {
        guard let at = self.container.arrangedSubviews.firstIndex(where: { $0 == row }) else { return }
        self.setRowVisibility(at/2, newState: newState)
    }

    public func findRow(_ id: String) -> PreferencesRow? {
        let rows: [PreferencesRow] = self.container.subviews.filter({ $0 is PreferencesRow }).compactMap({ $0 as? PreferencesRow })
        return rows.first(where: { $0.identifier?.rawValue == id })
    }
}

private class PreferencesSeparator: NSView {
    public init() {
        super.init(frame: .zero)
        self.heightAnchor.constraint(equalToConstant: 1).isActive = true
        self.identifier = NSUserInterfaceItemIdentifier("PreferencesSeparator")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        self.bounds.fill()
    }
}

public class PreferencesRow: NSStackView {
    private var helpCallback: (() -> Void)?

    public init(_ title: String? = nil, _ description: String? = nil, id: String? = nil, component: NSView, help: (() -> Void)? = nil) {
        self.helpCallback = help

        super.init(frame: .zero)

        self.orientation = .horizontal
        self.distribution = .fill
        self.alignment = .centerY
        self.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        self.spacing = 0
        if let id {
            self.identifier = NSUserInterfaceItemIdentifier(id)
        }

        self.addArrangedSubview(self.text(title, description))
        if help != nil {
            let helpBtn = NSButton()
            helpBtn.bezelStyle = .helpButton
            helpBtn.controlSize = .small
            helpBtn.title = ""
            helpBtn.action = #selector(self.help)
            helpBtn.target = self
            let space = NSView()
            space.widthAnchor.constraint(equalToConstant: 5).isActive = true
            self.addArrangedSubview(space)
            self.addArrangedSubview(helpBtn)
        }
        let spacer = NSView()
        spacer.widthAnchor.constraint(greaterThanOrEqualToConstant: 12).isActive = true
        self.addArrangedSubview(spacer)
        self.addArrangedSubview(component)
        if let title { component.setAccessibilityLabel(title) }
        if let menu = component as? NSPopUpButton {
            menu.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
            // Long volume names and network interfaces should not expand the form.
            menu.widthAnchor.constraint(lessThanOrEqualToConstant: 300).isActive = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func replaceComponent(with view: NSView) {
        self.subviews.removeLast()
        self.addArrangedSubview(view)
    }

    fileprivate func text(_ title: String? = nil, _ description: String? = nil) -> NSView {
        let view: NSStackView = NSStackView()
        view.orientation = .vertical
        view.spacing = 0

        if let title {
            let field: NSTextField = TextView()
            field.font = NSFont.preferredFont(forTextStyle: .body)
            field.lineBreakMode = .byTruncatingTail
            field.stringValue = title
            view.addArrangedSubview(field)
        }

        if let description {
            let field: NSTextField = TextView()
            field.font = NSFont.systemFont(ofSize: 12, weight: .regular)
            field.textColor = .secondaryLabelColor
            field.stringValue = description
            view.addArrangedSubview(field)
            view.addArrangedSubview(NSView())
            view.alignment = .leading
        }

        return view
    }

    @objc private func help() {
        self.helpCallback?()
    }
}

public class StepperInput: NSStackView, NSTextFieldDelegate, PreferencesSwitchWith_p {
    private var callback: ((Int) -> Void)
    private var unitCallback: ((KeyValue_p) -> Void)

    private let valueView: NSTextField = NSTextField()
    private let stepperView: NSStepper = NSStepper()
    private var symbolView: NSTextField? = nil
    private var unitsView: NSPopUpButton? = nil

    private let range: NSRange?
    private var units: [KeyValue_p]? = nil

    private var _isEnabled: Bool = true
    public var isEnabled: Bool {
        get { self._isEnabled }
        set {
            self.valueView.isEnabled = newValue
            self.stepperView.isEnabled = newValue
            self.symbolView?.isEnabled = newValue
            self.unitsView?.isEnabled = newValue
            self._isEnabled = newValue
        }
    }

    public init(
        _ value: Int,
        range: NSRange = NSRange(location: 1, length: 99),
        unit: String = "%",
        visibileUnit: Bool = true,
        units: [KeyValue_p]? = nil,
        callback: @escaping (Int) -> Void = {_ in },
        unitCallback: @escaping (KeyValue_p) -> Void = {_ in }
    ) {
        self.range = range
        self.callback = callback
        self.unitCallback = unitCallback

        super.init(frame: .zero)

        self.orientation = .horizontal
        self.spacing = 2

        self.valueView.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        self.valueView.textColor = .textColor
        self.valueView.isEditable = true
        self.valueView.isSelectable = true
        self.valueView.usesSingleLineMode = true
        self.valueView.maximumNumberOfLines = 1
        self.valueView.focusRingType = .none
        self.valueView.delegate = self
        self.valueView.stringValue = "\(value)"
        self.valueView.translatesAutoresizingMaskIntoConstraints = false
        self.valueView.widthAnchor.constraint(greaterThanOrEqualToConstant: 35).isActive = true

        self.stepperView.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        self.stepperView.doubleValue = Double(value)/100
        self.stepperView.minValue = Double(range.lowerBound)/100
        self.stepperView.maxValue = Double(range.upperBound)/100
        self.stepperView.increment = 0.01
        self.stepperView.valueWraps = false
        self.stepperView.target = self
        self.stepperView.action = #selector(self.onStepperChange)

        self.addArrangedSubview(self.valueView)
        self.addArrangedSubview(self.stepperView)

        if units == nil {
            if unit == "%" {
                self.widthAnchor.constraint(equalToConstant: 80).isActive = true
            }
            if visibileUnit {
                let symbol: NSTextField = LabelField(unit)
                symbol.textColor = .textColor
                self.addArrangedSubview(symbol)
                self.symbolView = symbol
            }
        } else if let units {
            self.units = units
            self.unitsView = self.selectView(
                action: #selector(self.onUnitChange),
                items: units,
                selected: unit
            )
            self.addArrangedSubview(self.unitsView!)
            self.widthAnchor.constraint(greaterThanOrEqualToConstant: 124).isActive = true
            self.valueView.widthAnchor.constraint(equalToConstant: 50).isActive = true
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        let filtered = field.stringValue.filter{"0123456789".contains($0)}
        if filtered != field.stringValue {
            field.stringValue = filtered
        }
        guard var v = Int(field.stringValue) else { return }

        if let range = self.range {
            if v > range.upperBound {
                field.stringValue = "\(range.upperBound)"
                v = range.upperBound
            } else if v < range.lowerBound {
                field.stringValue = "\(range.lowerBound)"
                v = range.lowerBound
            }
        }

        self.callback(v)
    }

    @objc private func onStepperChange(_ sender: NSStepper) {
        let value = Int((sender.doubleValue*100).rounded())
        self.valueView.stringValue = "\(value)"
        self.callback(value)
    }

    @objc private func onUnitChange(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let units = self.units,
              let value = units.first(where: { $0.key == key }) else { return }
        self.unitCallback(value)
    }
}

public protocol PreferencesSwitchWith_p: NSView {
    var isEnabled: Bool { get set }
}
extension NSPopUpButton: PreferencesSwitchWith_p {}
extension NSTextField: PreferencesSwitchWith_p {}
public class PreferencesSwitch: NSStackView {
    private let action: (_ sender: NSControl) -> Void
    private let with: PreferencesSwitchWith_p

    public init(action: @escaping (_ sender: NSControl) -> Void, state: Bool, with: PreferencesSwitchWith_p) {
        self.action = action
        self.with = with

        super.init(frame: .zero)

        self.orientation = .horizontal
        self.alignment = .centerY
        self.spacing = Constants.Settings.margin

        let btn = self.switchView(action: #selector(self.callback), state: state)
        with.isEnabled = state

        self.addArrangedSubview(NSView())
        self.addArrangedSubview(btn)
        self.addArrangedSubview(with)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc func callback(_ sender: NSControl) {
        self.action(sender)
        self.with.isEnabled = controlState(sender)
    }
}

public func countryFlag(_ code: String) -> String? {
    let uppercased = code.uppercased()
    guard uppercased.count == 2 else { return nil }
    let scalars = uppercased.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }
    return scalars.count == 2 ? String(String.UnicodeScalarView(scalars)) : nil
}

public class ColorBlock: NSView {
    public init(frame: CGRect? = nil, toolTip: String? = nil, color: NSColor? = nil) {
        super.init(frame: frame != nil ? frame! : NSRect(x: 0, y: 0, width: 10, height: 10))

        self.wantsLayer = true
        self.layer?.backgroundColor = (color != nil ? color! : NSColor.lightGray.withAlphaComponent(0.75)).cgColor
        self.layer?.cornerRadius = 3

        if let toolTip {
            self.toolTip = toolTip
        }

        self.widthAnchor.constraint(equalToConstant: 10).isActive = true
        self.heightAnchor.constraint(equalToConstant: 10).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func set(color: NSColor? = nil) {
        let resolved = color ?? .lightGray.withAlphaComponent(0.75)
        self.effectiveAppearance.performAsCurrentDrawingAppearance {
            self.layer?.backgroundColor = resolved.cgColor
        }
    }

    public func set(toolTip: String? = nil) {
        self.toolTip = toolTip
    }
}

public class PopupButton: NSButton {
    private var callback: (() -> Void)?

    public var currentState: Bool? = nil

    public init(toolTip: String? = nil, state: Bool? = nil, icon: String = "slider.horizontal.3", action: (() -> Void)? = nil) {
        self.callback = action
        self.currentState = state

        super.init(frame: NSRect(x: 0, y: 0, width: 20, height: 16))

        self.translatesAutoresizingMaskIntoConstraints = false
        self.wantsLayer = true
        self.layer?.cornerRadius = Constants.Popup.radius
        self.contentTintColor = .lightGray
        self.layer?.backgroundColor = NSColor.clear.cgColor

        self.bezelStyle = .regularSquare
        self.isBordered = false
        self.imageScaling = .scaleProportionallyDown
        self.image = iconFromSymbol(name: icon, scale: .medium)

        self.action = #selector(self.click)
        self.target = self
        if let toolTip {
            self.toolTip = toolTip
        }

        self.updateAppearance()

        self.widthAnchor.constraint(equalToConstant: self.frame.width).isActive = true
        self.heightAnchor.constraint(equalToConstant: self.frame.height).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func click() {
        self.callback?()
        if self.currentState != nil {
            self.currentState = !self.currentState!
        }
        self.updateAppearance()
    }

    private func updateAppearance() {
        guard let currentState else { return }

        if currentState {
            self.contentTintColor = .white
            self.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        } else {
            self.contentTintColor = .lightGray
            self.layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

public class SeparatorView: NSStackView {
    public init(label: String, button: NSView? = nil) {
        super.init(frame: NSRect(x: 0, y: 0, width: 0, height: Constants.Popup.separatorHeight))

        self.orientation = .horizontal
        self.alignment = .centerY
        self.distribution = .fill
        self.spacing = Constants.Popup.margins
        self.translatesAutoresizingMaskIntoConstraints = false

        let labelView: NSTextField = NSTextField(labelWithString: label)
        labelView.alignment = .center
        labelView.font = .systemFont(ofSize: 11)
        labelView.textColor = .secondaryLabelColor
        labelView.alphaValue = 0.65
        labelView.setContentHuggingPriority(.required, for: .horizontal)
        labelView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let leftLine = self.line()
        let rightLine = self.line()

        self.addArrangedSubview(leftLine)
        self.addArrangedSubview(labelView)
        self.addArrangedSubview(rightLine)

        if let button {
            self.addArrangedSubview(button)
        }

        NSLayoutConstraint.activate([
            self.heightAnchor.constraint(equalToConstant: Constants.Popup.separatorHeight),
            labelView.centerXAnchor.constraint(equalTo: self.centerXAnchor),
            labelView.centerYAnchor.constraint(equalTo: self.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func line() -> NSView {
        let view: NSView = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return view
    }
}

public class PopupDashboardDetailsRow: NSStackView {
    public let valueView: NSTextField

    public init(icon: String? = nil, title: String? = nil, dafaultValue: String = "") {
        self.valueView = NSTextField(labelWithString: dafaultValue)
        super.init(frame: NSRect.zero)

        self.orientation = .horizontal
        self.alignment = .centerY
        self.spacing = Constants.Popup.margins

        if let icon, let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil) {
            let image = NSImageView(image: symbol)
            image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            image.contentTintColor = .secondaryLabelColor
            image.widthAnchor.constraint(equalToConstant: 17).isActive = true
            self.addArrangedSubview(image)
        }

        let labels = NSStackView()
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 0

        self.valueView.font = .systemFont(ofSize: 12, weight: .semibold)
        labels.addArrangedSubview(self.valueView)

        if let title {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 8)
            label.textColor = .secondaryLabelColor
            labels.addArrangedSubview(label)
        }

        self.addArrangedSubview(labels)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class PopupValuesBlocks: NSStackView {
    public init() {
        super.init(frame: .zero)

        self.orientation = .horizontal
        self.alignment = .centerY
        self.distribution = .fillEqually
        self.spacing = Constants.Popup.spacing
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func addBlock(title: String, value: String = "", color: NSColor? = nil) -> NSTextField {
        let block = NSStackView()
        block.orientation = .vertical
        block.alignment = .centerX
        block.spacing = Constants.Popup.spacing

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 4
        header.setHuggingPriority(.required, for: .horizontal)
        if let color {
            header.addArrangedSubview(ColorBlock(color: color))
        }

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 10)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = title
        header.addArrangedSubview(label)
        block.addArrangedSubview(header)

        let field = NSTextField(labelWithString: value)
        field.font = .systemFont(ofSize: 16, weight: .semibold)
        field.alignment = .center
        field.lineBreakMode = .byTruncatingTail
        field.setAccessibilityLabel(title)
        block.addArrangedSubview(field)
        let first = self.arrangedSubviews.first
        self.addArrangedSubview(block)
        if let first {
            block.widthAnchor.constraint(equalTo: first.widthAnchor).isActive = true
        }

        header.widthAnchor.constraint(lessThanOrEqualTo: block.widthAnchor).isActive = true
        field.widthAnchor.constraint(equalTo: block.widthAnchor).isActive = true
        return field
    }
}
