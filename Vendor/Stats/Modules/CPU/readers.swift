//
//  readers.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal class LoadReader: Reader<CPU_Load> {
    private let sampleLock = NSLock()
    private var previous: [integer_t] = []
    private var hasHyperthreadingCores = false
    private var cores: [core_s]? = nil

    public override func setup() {
        self.hasHyperthreadingCores = sysctlByName("hw.physicalcpu") != sysctlByName("hw.logicalcpu")
        self.cores = SystemKit.shared.device.info.cpu?.cores
    }

    public override func stop() {
        super.stop()
        self.sampleLock.withLock { self.previous = [] }
    }

    public override func read() {
        var count: mach_msg_type_number_t = 0
        var cores: natural_t = 0
        var buffer: processor_info_array_t?
        let result = host_processor_info(machHostPort, PROCESSOR_CPU_LOAD_INFO, &cores, &buffer, &count)
        guard result == KERN_SUCCESS, let buffer else {
            error("host_processor_info(): \(String(cString: mach_error_string(result), encoding: .ascii) ?? "unknown error")", log: self.log)
            return
        }
        defer {
            let size = MemoryLayout<integer_t>.stride * Int(count)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: buffer), vm_size_t(size))
        }
        guard count == cores * UInt32(CPU_STATE_MAX), count > 0 else { return }
        let current = Array(UnsafeBufferPointer(start: buffer, count: Int(count)))
        let previous = self.sampleLock.withLock {
            defer { if self.active { self.previous = current } }
            return self.previous
        }
        guard previous.count == current.count else {
            // Mach counters start at boot. Take a short first interval even if
            // the user chose a one-minute refresh interval.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.refresh()
            }
            return
        }
        guard var load = Self.load(current, since: previous) else { return }
        if self.hasHyperthreadingCores && !Store.shared.bool(key: "CPU_hyperhreading", defaultValue: false) {
            load.usagePerCore = stride(from: 0, to: load.usagePerCore.count - 1, by: 2).map {
                (load.usagePerCore[$0] + load.usagePerCore[$0 + 1]) / 2
            }
        }

        if let cores = self.cores {
            func average(_ type: coreType) -> Double? {
                let values = cores.compactMap { core -> Double? in
                    let index = Int(core.id)
                    guard core.type == type, load.usagePerCore.indices.contains(index) else { return nil }
                    return load.usagePerCore[index]
                }
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            load.usageECores = average(.efficiency)
            load.usagePCores = average(.performance)
            load.usageSCores = average(.super)
        }
        self.callback(load)
    }

    // Compute aggregate and per-core utilization from the same ticks. The
    // separate HOST_CPU_LOAD_INFO sample can be cached across short intervals.
    static func load(_ current: [integer_t], since previous: [integer_t]) -> CPU_Load? {
        guard previous.count == current.count, current.count % Int(CPU_STATE_MAX) == 0 else { return nil }
        var load = CPU_Load()
        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        for base in stride(from: 0, to: current.count, by: Int(CPU_STATE_MAX)) {
            func delta(_ state: Int32) -> UInt64 {
                let index = base + Int(state)
                return UInt64(UInt32(bitPattern: current[index]) &- UInt32(bitPattern: previous[index]))
            }
            let userTicks = delta(CPU_STATE_USER) + delta(CPU_STATE_NICE)
            let systemTicks = delta(CPU_STATE_SYSTEM)
            let idleTicks = delta(CPU_STATE_IDLE)
            let total = userTicks + systemTicks + idleTicks
            // Keep the core's index even if it did not tick during the sample.
            load.usagePerCore.append(total == 0 ? 0 : Double(userTicks + systemTicks) / Double(total))
            user += userTicks
            system += systemTicks
            idle += idleTicks
        }
        let total = Double(user + system + idle)
        guard total > 0 else { return nil }
        load.systemLoad = Double(system) / total
        load.userLoad = Double(user) / total
        load.idleLoad = Double(idle) / total
        load.totalUsage = Double(user + system) / total
        return load
    }
}

struct CPUProcessSample {
    let start: UInt64
    let user: UInt64
    let system: UInt64

    // Both rusage CPU times and mach_absolute_time use Mach ticks. A process
    // using multiple cores can legitimately exceed 100 percent.
    func percent(since old: Self, ticks: UInt64) -> Double? {
        guard start == old.start, ticks > 0, user >= old.user, system >= old.system else { return nil }
        let busy = Double(user - old.user) + Double(system - old.system)
        return (busy * 1000 / Double(ticks)).rounded() / 10
    }
}

public class ProcessReader: Reader<[TopProcess]> {
    private let title: String = "CPU"

    private var numberOfProcesses: Int {
        get { Store.shared.int(key: "\(self.title)_processes", defaultValue: 8) }
    }

    public override func setup() {
        self.popup = true
        self.setInterval(Store.shared.int(key: "\(self.title)_updateTopInterval", defaultValue: 1))
    }

    private var previous: (time: UInt64, uptime: TimeInterval, samples: [pid_t: CPUProcessSample])?

    public override func resetSamples() { previous = nil }

    public override func read() {
        let limit = numberOfProcesses
        guard limit > 0 else { resetSamples(); return }
        let now = mach_absolute_time()
        let uptime = ProcessInfo.processInfo.systemUptime
        let old = previous
        var samples: [pid_t: CPUProcessSample] = [:]
        for pid in ProcessMetrics.processIDs() where pid > 0 {
            guard let usage = ProcessMetrics.usage(of: pid, at: now) else { continue }
            samples[pid] = CPUProcessSample(start: usage.ri_proc_start_abstime,
                                            user: usage.ri_user_time, system: usage.ri_system_time)
        }
        previous = (now, uptime, samples)
        guard let old, now > old.time, uptime - old.uptime <= 3 * (interval ?? 1) else {
            callback([])
            return
        }
        var ranked: [(pid: pid_t, usage: Double)] = []
        for (pid, sample) in samples {
            guard let prior = old.samples[pid],
                  let percent = sample.percent(since: prior, ticks: now - old.time) else { continue }
            ranked.append((pid, percent))
        }
        ranked.sort { $0.usage == $1.usage ? $0.pid < $1.pid : $0.usage > $1.usage }
        callback(ranked.prefix(limit).map { pid, percent in
            var row = TopProcess(pid: Int(pid), name: ProcessMetrics.name(pid), usage: percent)
            row.startTime = samples[pid]?.start
            return row
        })
    }
}

public class TemperatureReader: Reader<Double> {
    var list: [String] = []

    public override func setup() {
        self.popup = true
        switch SystemKit.shared.device.platform {
        case .m1, .m1Pro, .m1Max, .m1Ultra:
            self.list = ["Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"]
        case .m2, .m2Pro, .m2Max, .m2Ultra:
        self.list = ["Tp1h", "Tp1t", "Tp1p", "Tp1l", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j"]
        case .m3, .m3Pro, .m3Max, .m3Ultra:
            self.list = ["Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
        case .m4, .m4Pro, .m4Max:
            self.list = ["Te05", "Te09", "Te0H", "Te0S", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"]
        case .m5, .m5Pro, .m5Max, .m5Ultra:
            self.list = ["Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0X", "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y"]
        case .m6, .m6Pro, .m6Max:
            self.list = ["Tp0j", "Tp0g", "Tp09", "Tp07", "Tp0m", "Tp0L", "Tp0I", "Tp0d", "Tp0E", "Tp0G", "Tp0b", "Tp05", "Te07", "Te08", "Te09", "Te0c", "Te0h", "Te0i"]
        default: break
        }
    }

    public override func read() {
        var temperature: Double? = nil

        if let value = SMC.shared.getValue("TC0D"), value > 0, value < 110 {
            temperature = value
        } else if let value = SMC.shared.getValue("TC0E"), value > 0, value < 110 {
            temperature = value
        } else if let value = SMC.shared.getValue("TC0F"), value > 0, value < 110 {
            temperature = value
        } else if let value = SMC.shared.getValue("TC0P"), value > 0, value < 110 {
            temperature = value
        } else if let value = SMC.shared.getValue("TC0H"), value > 0, value < 110 {
            temperature = value
        } else {
            var total: Double = 0
            var counter: Double = 0
            self.list.forEach { (key: String) in
                if let value = SMC.shared.getValue(key), value >= 10 && value <= 120 {
                    total += value
                    counter += 1
                }
            }
            if counter != 0 {
                temperature = total / counter
            }
        }

        self.callback(temperature)
    }
}

// inspired by https://github.com/shank03/StatsBar/blob/e175aa71c914ce882ce2e90163f3eb18262a8e25/StatsBar/Service/IOReport.swift
public class FrequencyReader: Reader<CPU_Frequency> {
    private var eCoreFreqs: [Int32] = []
    private var pCoreFreqs: [Int32] = []
    private var sCoreFreqs: [Int32] = []
    private var eCoreCount: Double = 0
    private var pCoreCount: Double = 0
    private var sCoreCount: Double = 0

    private var channels: CFMutableDictionary? = nil
    private var subscription: IOReportSubscription? = nil
    private var prev: (samples: CFDictionary, time: TimeInterval)? = nil

    private let measurementCount: Int = 4
    private let readLock = NSLock()
    private var isReading = false

    var isSupported: Bool {
        self.channels != nil && self.subscription != nil &&
            (!self.eCoreFreqs.isEmpty || !self.pCoreFreqs.isEmpty || !self.sCoreFreqs.isEmpty)
    }

    private struct IOSample {
        let group: String
        let subGroup: String
        let channel: String
        let unit: String
        let delta: CFDictionary
    }

    public override func setup() {
        self.popup = true
        self.eCoreFreqs = SystemKit.shared.device.info.cpu?.eCoreFrequencies ?? []
        self.pCoreFreqs = SystemKit.shared.device.info.cpu?.pCoreFrequencies ?? []
        self.sCoreFreqs = SystemKit.shared.device.info.cpu?.sCoreFrequencies ?? []
        self.eCoreCount = Double(SystemKit.shared.device.info.cpu?.eCores ?? 0)
        self.pCoreCount = Double(SystemKit.shared.device.info.cpu?.pCores ?? 0)
        self.sCoreCount = Double(SystemKit.shared.device.info.cpu?.sCores ?? 0)
        guard let channels = self.getChannels() else { return }
        self.channels = channels
        var dict: Unmanaged<CFMutableDictionary>?
        self.subscription = IOReportCreateSubscription(nil, self.channels, &dict, 0, nil)?.takeRetainedValue()
        dict?.release()
    }

    public override func read() {
        guard self.isSupported else { return }
        // A first click can overlap the initial sample. Only one task can
        // advance the IOReport baseline at a time.
        let started = self.readLock.withLock {
            guard !self.isReading else { return false }
            self.isReading = true
            return true
        }
        guard started else { return }
        let minECoreFreq = Double(self.eCoreFreqs.min() ?? 0)
        let minPCoreFreq = Double(self.pCoreFreqs.min() ?? 0)
        let minSCoreFreq = Double(self.sCoreFreqs.min() ?? 0)

        Task {
            defer { self.readLock.withLock { self.isReading = false } }
            var eCores: [Double] = []
            var sCores: [Double] = []
            var pCores: [Double] = []

            for (samples, _) in await self.getSamples() {
                var eCore: [Double] = []
                var pCore: [Double] = []
                var sCore: [Double] = []

                for sample in samples {
                    guard sample.group == "CPU Stats" else { continue }
                    if sample.channel.contains("ECPU"), let frequency = self.calculateFrequencies(dict: sample.delta, freqs: self.eCoreFreqs) {
                        eCore.append(frequency)
                    }
                    if sample.channel.contains(self.sCoreCount == 0 ? "PCPU" : "MCPU"), let frequency = self.calculateFrequencies(dict: sample.delta, freqs: self.pCoreFreqs) {
                        pCore.append(frequency)
                    }
                    if self.sCoreCount != 0 {
                        if sample.channel.contains("PCPU"), let frequency = self.calculateFrequencies(dict: sample.delta, freqs: self.sCoreFreqs) {
                            sCore.append(frequency)
                        }
                    }
                }

                if !eCore.isEmpty {
                    eCores.append(max(eCore.reduce(0.0, +) / Double(eCore.count), minECoreFreq))
                }
                if !pCore.isEmpty {
                    pCores.append(max(pCore.reduce(0.0, +) / Double(pCore.count), minPCoreFreq))
                }
                if !sCore.isEmpty {
                    sCores.append(max(sCore.reduce(0.0, +) / Double(sCore.count), minSCoreFreq))
                }
            }

            let eFreq: Double? = eCores.isEmpty ? nil : eCores.reduce(0, +) / Double(eCores.count)
            let pFreq: Double? = pCores.isEmpty ? nil : pCores.reduce(0, +) / Double(pCores.count)
            let sFreq: Double? = sCores.isEmpty ? nil : sCores.reduce(0, +) / Double(sCores.count)

            var activeCores: Double = 0
            var totalFreq: Double = 0

            if let freq = eFreq {
                activeCores += self.eCoreCount
                totalFreq += freq * self.eCoreCount
            }
            if let freq = pFreq {
                activeCores += self.pCoreCount
                totalFreq += freq * self.pCoreCount
            }
            if let freq = sFreq {
                activeCores += self.sCoreCount
                totalFreq += freq * self.sCoreCount
            }
            let value: Double? = activeCores > 0 ? totalFreq / activeCores : nil

            self.callback(CPU_Frequency(value: value, eCore: eFreq, pCore: pFreq, sCore: sFreq))
        }
    }

    private func calculateFrequencies(dict: CFDictionary, freqs: [Int32]) -> Double? {
        guard !freqs.isEmpty else { return nil }
        let items = self.getResidencies(dict: dict)
        guard let offset = items.firstIndex(where: { $0.0 != "IDLE" && $0.0 != "DOWN" && $0.0 != "OFF" }), items.count - offset == freqs.count else { return nil }
        let usage = items.dropFirst(offset).reduce(0.0) { $0 + Double($1.f) }
        let count = freqs.count
        var avgFreq: Double = 0

        for i in 0..<count {
            let key = i + offset
            if !items.indices.contains(key) { continue }
            let percent = usage == 0 ? 0 : Double(items[key].f) / usage
            avgFreq += percent * Double(freqs[i])
        }

        return avgFreq
    }

    func getResidencies(dict: CFDictionary) -> [(ns: String, f: Int64)] {
        let count = IOReportStateGetCount(dict)
        var res: [(String, Int64)] = []

        for i in 0..<count {
            let name = IOReportStateGetNameForIndex(dict, i)?.takeUnretainedValue() ?? ("" as CFString)
            let val = IOReportStateGetResidency(dict, i)
            res.append((name as String, val))
        }

        return res
    }

    private func getChannels() -> CFMutableDictionary? {
        let channelNames = [
            ("CPU Stats", "CPU Complex Performance States"),
            ("CPU Stats", "CPU Core Performance States")
        ]

        var channels: [CFDictionary] = []
        for (gname, sname) in channelNames {
            let channel = IOReportCopyChannelsInGroup(gname as CFString?, sname as CFString?, 0, 0, 0)
            guard let channel = channel?.takeRetainedValue() else { continue }
            channels.append(channel)
        }

        guard let chan = channels.first else { return nil }
        for i in 1..<channels.count {
            IOReportMergeChannels(chan, channels[i], nil)
        }

        let size = CFDictionaryGetCount(chan)
        guard let channel = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, size, chan),
              let chan = channel as? [String: Any], chan["IOReportChannels"] != nil else {
            return nil
        }

        return channel
    }

    private func getSamples() async -> [([IOSample], TimeInterval)] {
        let duration = 500
        let step = UInt64(duration / self.measurementCount)
        var samples = [([IOSample], TimeInterval)]()
        guard let initialSample = self.getSample() else { return samples }
        var prev = self.prev ?? initialSample

        for _ in 0..<self.measurementCount {
            let milliseconds = UInt64(step) * 1_000_000
            do {
                try await Task.sleep(nanoseconds: milliseconds)
            } catch {
                if Task.isCancelled { return [] }
                continue
            }

            guard let next = self.getSample() else { continue }

            if let diffCF = IOReportCreateSamplesDelta(prev.samples, next.samples, nil) {
                let diff = diffCF.takeRetainedValue()
                let elapsed = next.time - prev.time
                samples.append((self.collectIOSamples(data: diff), max(elapsed, TimeInterval(1))))
            }
            prev = next
        }

        self.prev = prev
        return samples
    }

    private func getSample() -> (samples: CFDictionary, time: TimeInterval)? {
        guard let sample = IOReportCreateSamples(self.subscription, self.channels, nil)?.takeRetainedValue() else {
            return nil
        }
        return (sample, Date().timeIntervalSince1970)
    }

    private func collectIOSamples(data: CFDictionary) -> [IOSample] {
        guard let dict = data as? [String: Any],
              let channelsList = dict["IOReportChannels"] as? NSArray else {
            return []
        }
        let items = channelsList as CFArray
        let itemSize = CFArrayGetCount(items)

        var samples = [IOSample]()

        for index in 0..<itemSize {
            let dict = CFArrayGetValueAtIndex(items, index)
            let item = unsafeBitCast(dict, to: CFDictionary.self)

            let group = IOReportChannelGetGroup(item)?.takeUnretainedValue() ?? ("" as CFString)
            let subGroup = IOReportChannelGetSubGroup(item)?.takeUnretainedValue() ?? ("" as CFString)
            let channel = IOReportChannelGetChannelName(item)?.takeUnretainedValue() ?? ("" as CFString)
            let unit = IOReportChannelGetUnitLabel(item)?.takeUnretainedValue() ?? ("" as CFString)

            samples.append(IOSample(group: group as String, subGroup: subGroup as String, channel: channel as String, unit: unit as String, delta: item))
        }

        return samples
    }
}

public class LimitReader: Reader<CPU_Limit> {
    private var limits: CPU_Limit = CPU_Limit()

    public override func read() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        task.arguments = ["-g", "therm"]

        let outputPipe = Pipe()
        defer {
            outputPipe.fileHandleForReading.closeFile()
        }
        task.standardOutput = outputPipe

        do {
            try task.run()
        } catch let err {
            error("error read pmset: \(err.localizedDescription)", log: self.log)
            return
        }

        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        guard let str = String(data: outputData, encoding: .utf8) else { return }
        var lines = str.split(separator: "\n")
        guard lines.count > 3 else { return }
        lines.removeFirst(3)

        lines.forEach { (line: Substring) in
            guard let value = Int(line.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()) else {
                return
            }
            if line.contains("Scheduler") {
                self.limits.scheduler = value
            } else if line.contains("CPUs") {
                self.limits.cpus = value
            } else if line.contains("Speed") {
                self.limits.speed = value
            }
        }

        self.callback(self.limits)
    }
}

public class AverageLoadReader: Reader<CPU_AverageLoad> {
    private var load: CPU_AverageLoad = CPU_AverageLoad()

    public override func setup() {
        self.popup = true
        self.setInterval(15)
    }

    public override func read() {
        var values = [Double](repeating: 0, count: 3)
        guard getloadavg(&values, 3) == 3 else { return }
        // Match the precision Stats gets from uptime without spawning a process.
        self.load.load1 = values[0].rounded(toPlaces: 2)
        self.load.load5 = values[1].rounded(toPlaces: 2)
        self.load.load15 = values[2].rounded(toPlaces: 2)
        self.callback(self.load)
    }
}
