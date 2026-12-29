//
//  readers.swift
//  Sensors
//
//  Created by Serhiy Mytrovtsiy on 17/06/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import AppKit
import Kit

/// All hardware discovery and sampling runs on Reader's serial worker. The
/// callback hands the views a value snapshot, never the mutable sensor catalog.
final class SensorsReader: Reader<[Sensor]> {
    private var catalog: [Sensor]?
    private var systemEnergy = SystemEnergy()
    private var roster: [Sensor] = []
    private let resetLock = NSLock()
    private var needsReset = true
    #if arch(arm64)
    private var energyModel: EnergyModel?
    #endif

    static var hidEnabled: Bool {
        Store.shared.bool(key: "Sensors_hid", defaultValue: SystemKit.shared.device.platform == .m1)
    }

    override func setup() {
        defaultInterval = 3
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(resetSampling), name: NSWorkspace.didWakeNotification, object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override func stop() {
        super.stop()
        resetSampling()
    }

    @objc private func resetSampling() {
        resetLock.withLock { needsReset = true }
        AppleSiliconSensorsReset()
    }

    override func read() {
        let reset = resetLock.withLock {
            defer { needsReset = false }
            return needsReset
        }
        if reset {
            catalog = nil
            roster = []
            systemEnergy.pause()
            #if arch(arm64)
            energyModel = EnergyModel()
            #endif
        }
        if catalog == nil { catalog = discoverSMC() }
        let showHID = Self.hidEnabled
        let showUnknown = Store.shared.bool(key: "Sensors_unknown", defaultValue: false)
        var sensors = (catalog ?? []).compactMap { sensor -> Sensor? in
            guard showUnknown || sensor.group != .unknown else { return nil }
            var sample = sensor
            guard let raw = SMC.shared.getValue(sensor.key), sensor.accepts(raw) else {
                // M1 Pro GPUs report 9.2 °C when asleep. Keep the selectable
                // core, but never mix this sentinel into temperature averages.
                guard sensor.group == .GPU && sensor.average else { return nil }
                sample.isAvailable = false
                return sample
            }
            sample.value = raw
            if sensor.key == "VD0R", raw < 0.4 { sample.value = 0 }
            if sensor.key == "ID0R", raw < 0.05 { sample.value = 0 }
            return sample
        }
        let power = sensors.first { $0.key == "PSTR" }?.value
        systemEnergy.update(watts: power, time: ProcessInfo.processInfo.systemUptime)

        #if arch(arm64)
        if showHID {
            sensors += readHID()
        } else {
            AppleSiliconSensorsReset()
        }
        if let model = energyModel {
            sensors += model.sample()
        }
        #endif
        guard active else {
            AppleSiliconSensorsReset()
            return
        }
        var seen = Set<String>()
        sensors = sensors.filter { seen.insert($0.key).inserted }
        sensors += calculated(sensors).filter { seen.insert($0.key).inserted }
        // A transient read failure must not tear down the open chart, remove
        // a selected sensor or rebuild hundreds of settings controls.
        var incoming = Dictionary(uniqueKeysWithValues: sensors.map { ($0.key, $0) })
        roster.removeAll { ($0.group == .unknown && !showUnknown) || ($0.group == .hid && !showHID) }
        for index in roster.indices {
            if let sample = incoming.removeValue(forKey: roster[index].key) {
                roster[index] = sample
            } else {
                roster[index].isAvailable = false
            }
        }
        roster += sensors.filter { incoming[$0.key] != nil }
        callback(roster)
    }

    private func discoverSMC() -> [Sensor] {
        var keys = Set(SMC.shared.getAllKeys())
        var list: [Sensor] = []
        if let count = SMC.shared.getValue("FNum"), count.isFinite, (1...10).contains(count) {
            for index in 0..<Int(count) {
                let name = SMC.shared.getStringValue("F\(index)ID") ?? (count == 2
                    ? localizedString(index == 0 ? "Left fan" : "Right fan")
                    : "\(localizedString("Fan")) #\(index)")
                list.append(Sensor(key: "F\(index)Ac", name: name, group: .sensor, type: .fan,
                                   maxSpeed: SMC.shared.getValue("F\(index)Mx")))
            }
        }

        let platform = SystemKit.shared.device.platform
        let definitions = SensorsList.filter { sensor in
            platform.map(sensor.platforms.contains) ?? (sensor.platforms == Platform.all)
        }
        for sensor in definitions where keys.remove(sensor.key) != nil {
            list.append(sensor)
        }
        for sensor in definitions where sensor.key.contains("%") {
            var index = 1
            for digit in 0..<10 {
                let key = sensor.key.replacingOccurrences(of: "%", with: String(digit))
                guard keys.remove(key) != nil else { continue }
                var match = sensor
                match.key = key
                match.name = sensor.name.replacingOccurrences(of: "%", with: String(index))
                list.append(match)
                index += 1
            }
        }
        let types: [Character: SensorType] = ["T": .temperature, "V": .voltage, "P": .power, "I": .current]
        for key in keys.sorted() {
            if let first = key.first, let type = types[first] {
                list.append(Sensor(key: key, name: key, group: .unknown, type: type))
            }
        }
        return list
    }

    private func calculated(_ sensors: [Sensor]) -> [Sensor] {
        var result: [Sensor] = []
        let temperatures = sensors.filter { $0.type == .temperature }
        func append(_ key: String, _ value: Double?, _ group: SensorGroup, _ type: SensorType) {
            result.append(Sensor(key: key, name: key, value: value ?? 0, group: group, type: type,
                                 isComputed: true, isAvailable: value != nil))
        }
        func temperaturesFor(_ name: String, group: SensorGroup, hidPrefixes: [String]) {
            let matching = temperatures.filter { sensor in
                (sensor.group == group && sensor.average) ||
                (sensor.group == .hid && hidPrefixes.contains(where: sensor.key.hasPrefix))
            }
            guard !matching.isEmpty else { return }
            let values = matching.filter(\.isAvailable).map(\.value)
            let mean = values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            append("Average " + name, mean, group, .temperature)
            append("Hottest " + name, values.max(), group, .temperature)
        }
        temperaturesFor("CPU", group: .CPU, hidPrefixes: ["pACC MTR Temp", "eACC MTR Temp"])
        temperaturesFor("GPU", group: .GPU, hidPrefixes: ["GPU MTR Temp"])
        temperaturesFor("SOC", group: .hid, hidPrefixes: ["SOC MTR Temp"])

        if let fastest = Self.fastestFan(sensors) { result.append(fastest) }
        if let average = systemEnergy.average {
            append("Total System Consumption", systemEnergy.wattHours, .sensor, .energy)
            append("Average System Total", average, .sensor, .power)
        }
        return result.sorted { $0.key < $1.key }
    }

    static func fastestFan(_ sensors: [Sensor]) -> Sensor? {
        let fans = sensors.filter { $0.type == .fan && !$0.isComputed && $0.isAvailable }
        guard fans.count > 1, var fastest = fans.max(by: { $0.value < $1.value }) else { return nil }
        fastest.key = "Fastest fan"
        fastest.name = fastest.key
        fastest.isComputed = true
        // The highest RPM and highest fraction of rated speed can come from different fans.
        fastest.maxPercentage = fans.compactMap(\.speedPercentage).max()
        return fastest
    }

    #if arch(arm64)
    private static let hidNames: [String: String] = {
        var result: [String: String] = [:]
        for sensor in HIDSensorsList {
            if sensor.key.contains("%") {
                for index in 0..<64 {
                    let key = sensor.key.replacingOccurrences(of: "%", with: String(index))
                    result[key] = sensor.name.replacingOccurrences(of: "%", with: String(index + 1))
                }
            } else {
                result[sensor.key] = sensor.name
            }
        }
        return result
    }()

    private func readHID() -> [Sensor] {
        var result: [Sensor] = []
        let presets: [(Int32, Int32, Int32, SensorType)] = [
            (0xff00, 0x0005, kIOHIDEventTypeTemperature, .temperature),
            (0xff08, 0x0003, kIOHIDEventTypePower, .voltage)
        ]
        for (page, usage, event, type) in presets {
            guard let values = AppleSiliconSensors(page, usage, event) as? [String: Double] else { continue }
            for (key, value) in values {
                let sensor = Sensor(key: key, name: Self.hidNames[key] ?? key, value: value, group: .hid, type: type)
                if sensor.accepts(value) { result.append(sensor) }
            }
        }
        return result.sorted { $0.key < $1.key }
    }
    #endif
}

private extension Sensor {
    func accepts(_ sample: Double) -> Bool {
        guard sample.isFinite else { return false }
        switch type {
        case .temperature:
            // Broken core sensors can intermittently return 0 or a sentinel.
            let core = group == .CPU || group == .GPU || (group == .hid && key.contains("MTR Temp"))
            return sample >= (core ? 10 : 1) && sample <= 120
        case .voltage: return (0..<300).contains(sample)
        case .current: return abs(sample) < 100
        case .power: return abs(sample) < 2_000 && (key != "PSTR" || sample >= 0)
        case .fan: return (0..<100_000).contains(sample) && sample != 1
        case .energy: return sample >= 0
        }
    }
}

/// Only integrate intervals with a valid reading at both ends. Skipping a
/// disabled, sleeping or unavailable interval must not bill it at the next load.
struct SystemEnergy {
    private var previous: (watts: Double, time: TimeInterval)?
    private var joules: Double = 0
    private var duration: TimeInterval = 0
    var wattHours: Double { joules / 3600 }
    var average: Double? {
        guard let previous else { return nil }
        return duration > 0 ? joules / duration : previous.watts
    }

    mutating func pause() { previous = nil }

    mutating func update(watts: Double?, time: TimeInterval) {
        guard let watts, watts.isFinite, watts >= 0 else { return pause() }
        if let previous, time > previous.time {
            let elapsed = time - previous.time
            joules += (watts + previous.watts) * 0.5 * elapsed
            duration += elapsed
        }
        previous = (watts, time)
    }
}

#if arch(arm64)
/// IOReport exposes cumulative energy counters in different units. Missing or
/// reset counters are unavailable until two comparable samples have arrived.
private final class EnergyModel {
    private enum Rail: String, CaseIterable {
        case cpu = "CPU Power", gpu = "GPU Power", ane = "ANE Power", ram = "RAM Power", pci = "PCI Power"

        init?(channel: String) {
            if channel.hasSuffix("CPU Energy") { self = .cpu }
            else if channel.hasSuffix("GPU Energy") { self = .gpu }
            else if channel.hasPrefix("ANE") { self = .ane }
            else if channel.hasPrefix("DRAM") { self = .ram }
            else if channel.hasPrefix("PCI") && channel.hasSuffix("Energy") { self = .pci }
            else { return nil }
        }
    }

    private let channels: CFMutableDictionary
    private let subscription: IOReportSubscription
    private var previous: [Rail: Double] = [:]
    private var lastRead: TimeInterval = 0

    init?() {
        guard let source = IOReportCopyChannelsInGroup("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue(),
              let channels = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, source),
              (channels as? [String: Any])?["IOReportChannels"] != nil else { return nil }
        var subscribed: Unmanaged<CFMutableDictionary>?
        defer { subscribed?.release() }
        guard let subscription = IOReportCreateSubscription(nil, channels, &subscribed, 0, nil)?.takeRetainedValue() else { return nil }
        self.channels = channels
        self.subscription = subscription
        previous = energies()
        lastRead = ProcessInfo.processInfo.systemUptime
    }

    private func energies() -> [Rail: Double] {
        guard let sample = IOReportCreateSamples(subscription, channels, nil)?.takeRetainedValue(),
              let items = (sample as? [String: Any])?["IOReportChannels"] as? [NSDictionary] else { return [:] }
        var energies: [Rail: Double] = [:]
        for item in items {
            let entry = item as CFDictionary
            guard let channel = IOReportChannelGetChannelName(entry)?.takeUnretainedValue() as String?,
                  let rail = Rail(channel: channel),
                  let unit = IOReportChannelGetUnitLabel(entry)?.takeUnretainedValue() as String?,
                  let energy = Double(IOReportSimpleGetIntegerValue(entry, 0)).joules(unit),
                  energy >= 0 else { continue }
            energies[rail, default: 0] += energy
        }
        return energies
    }

    func sample() -> [Sensor] {
        // Warm up once on the reader queue so even a 60 s interval gets a
        // real first power reading. Avoid unstable deltas on rapid refreshes.
        let wait = 0.25 - (ProcessInfo.processInfo.systemUptime - lastRead)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let current = energies()
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastRead
        defer {
            previous = current
            lastRead = now
        }
        return Rail.allCases.compactMap { rail in
            guard let start = previous[rail], let end = current[rail], end >= start, elapsed > 0 else { return nil }
            // CPU and DRAM counters may be frozen by macOS even on an
            // active system. An unchanged counter here is not a 0 W sample.
            if rail == .cpu || rail == .ram, start == end { return nil }
            let group: SensorGroup = rail == .cpu ? .CPU : rail == .gpu ? .GPU : .system
            return Sensor(key: rail.rawValue, name: rail.rawValue, value: (end - start) / elapsed,
                          group: group, type: .power, isComputed: true)
        }
    }
}
#endif
