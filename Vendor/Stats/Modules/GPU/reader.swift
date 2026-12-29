//
//  reader.swift
//  GPU
//
//  Created by Serhiy Mytrovtsiy on 17/08/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

private func maxANEPower(for platform: Platform?) -> Double {
    switch platform {
    case .m1, .m1Pro, .m1Max:       return 2.0
    case .m1Ultra:                  return 4.0
    case .m2, .m2Pro, .m2Max:       return 2.5
    case .m2Ultra:                  return 5.0
    case .m3, .m3Pro, .m3Max:       return 3.0
    case .m3Ultra:                  return 6.0
    case .m4, .m4Pro, .m4Max:       return 6.0
    case .m5, .m5Pro, .m5Max:       return 8.0
    case .m5Ultra:                  return 16.0
    case .m6, .m6Pro, .m6Max:       return 16.0
    default:                        return 8.0
    }
}

internal final class InfoReader: Reader<[GPU_Info]> {
    #if arch(arm64)
    private var ane: Counter?
    private var frames: Counter?
    private lazy var aneMaxPower = maxANEPower(for: SystemKit.shared.device.platform)
    private let resetLock = NSLock()
    private var needsReset = true

    override func setup() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(resetSampling), name: NSWorkspace.didWakeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(resetSampling), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    override func stop() {
        super.stop()
        resetLock.withLock { needsReset = true }
    }

    @objc private func resetSampling() {
        resetLock.withLock { needsReset = true }
        if active { refresh() }
    }
    #endif

    override func read() {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOAcceleratorClassName), &iterator) == kIOReturnSuccess else {
            self.callback([])
            return
        }
        defer { IOObjectRelease(iterator) }

        var aneUtilization: Double?
        var fps: Double?
        #if arch(arm64)
        let interval = self.interval ?? 1
        let reset = resetLock.withLock {
            defer { needsReset = false }
            return needsReset
        }
        if reset {
            // Rebuild IOReport subscriptions on this reader's serial worker.
            // Sleep, pauses and display changes invalidate cumulative counters.
            ane = Counter(groups: ["Energy Model"])
            frames = Counter(groups: ["DCP", "DCP0", "DCPEXT0", "DCPEXT1", "DCPEXT2", "DCPEXT3"], subgroup: "swap")
            if interval > 1 {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.refresh()
                }
            }
        }
        let power = ane?.rate(interval: interval) { item, value in
            guard let channel = IOReportChannelGetChannelName(item)?.takeUnretainedValue() as? String,
                  channel.hasPrefix("ANE"),
                  let unit = IOReportChannelGetUnitLabel(item)?.takeUnretainedValue() as? String else { return nil }
            return value.joules(unit)
        }
        // Stats estimates ANE utilization as a fraction of model-specific peak power.
        aneUtilization = power.map { min(1, $0 / aneMaxPower) }
        fps = frames?.rate(interval: interval) { item, value in
            guard let group = IOReportChannelGetGroup(item)?.takeUnretainedValue() as? String,
                  group.hasPrefix("DCP"),
                  let subgroup = IOReportChannelGetSubGroup(item)?.takeUnretainedValue() as? String,
                  subgroup == "swap" else { return nil }
            return value
        }
        #endif

        var gpus: [GPU_Info] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }
            guard let properties = getIOProperties(service),
                  let path = IORegistryEntryCopyPath(service, kIOServicePlane)?.takeRetainedValue() as? String,
                  let gpu = Self.parseDevice(properties, id: path, parentModel: Self.parentModel(service),
                                             ane: aneUtilization, fps: fps) else { continue }
            gpus.append(gpu)
        }
        self.callback(gpus.sorted { $0.id < $1.id })
    }

    // PCI accelerators often expose the model on their parent. Using that
    // parent avoids guessing from an IOPCIMatch list shared by several cards.
    private static func parentModel(_ service: io_service_t) -> String? {
        var parent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(parent) }
        return model(IORegistryEntryCreateCFProperty(parent, "model" as CFString, nil, 0)?.takeRetainedValue())
    }

    private static func model(_ raw: Any?) -> String? {
        let name = raw as? String ?? (raw as? Data).flatMap { String(data: $0, encoding: .utf8) }
        return name?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "\0")))
    }

    static func parseDevice(_ properties: NSDictionary, id: String, parentModel: @autoclosure () -> String?,
                            ane: Double?, fps: Double?) -> GPU_Info? {
        func fraction(_ raw: Any?) -> Double? {
            guard let percent = (raw as? NSNumber)?.doubleValue, percent.isFinite, percent >= 0 else { return nil }
            return min(1, percent / 100)
        }

        guard let driver = (properties["IOClass"] as? String)?.lowercased(),
              let stats = properties["PerformanceStatistics"] as? [String: Any],
              let usage = fraction(stats["Device Utilization %"]) ?? fraction(stats["GPU Activity(%)"]) else { return nil }
        if let info = properties["AGCInfo"] as? [String: Any], (info["poweredOffByAGC"] as? NSNumber)?.boolValue == true {
            return nil
        }

        let fallback: String
        var type: String
        if driver.contains("agx") {
            type = "i"
            fallback = "Apple Graphics"
        } else if driver.contains("intel") {
            type = "i"
            fallback = "Intel Graphics"
        } else if driver.contains("amd") || driver.contains("radeon") {
            type = "d"
            fallback = "AMD Graphics"
        } else if driver == "nvaccelerator" || driver.contains("nvidia") {
            type = "d"
            fallback = "Nvidia Graphics"
        } else {
            type = ""
            fallback = localizedString("Unknown")
        }
        if type == "d", (properties["Removable"] as? NSNumber)?.boolValue == true { type = "e" }

        let name = model(properties["model"]) ?? parentModel() ?? model(stats["model"]) ?? fallback
        let memory = (stats["In use system memory"] as? NSNumber)?.doubleValue
        return GPU_Info(
            id: id, type: type, model: name.isEmpty ? fallback : name, cores: properties["gpu-core-count"] as? Int,
            utilization: usage, renderUtilization: fraction(stats["Renderer Utilization %"]),
            tilerUtilization: fraction(stats["Tiler Utilization %"]),
            aneUtilization: driver.contains("agx") ? ane : nil,
            fps: driver.contains("agx") ? fps : nil,
            memory: memory.flatMap { $0 >= 0 && $0 < Double(Int64.max) ? $0 : nil }
        )
    }
}

#if arch(arm64)
private final class Counter {
    private let channels: CFMutableDictionary
    private let subscription: IOReportSubscription
    private var previous: (value: Double, time: TimeInterval)?
    private var lastRate: Double?

    init?(groups: [String], subgroup: String? = nil) {
        var merged: CFMutableDictionary?
        for group in groups {
            guard let channel = IOReportCopyChannelsInGroup(group as CFString, subgroup as CFString?, 0, 0, 0)?.takeRetainedValue() else { continue }
            if let merged {
                IOReportMergeChannels(merged, channel, nil)
            } else {
                merged = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, channel)
            }
        }
        guard let merged, let dict = merged as? [String: Any], dict["IOReportChannels"] != nil else { return nil }
        var sub: Unmanaged<CFMutableDictionary>?
        defer { sub?.release() }
        guard let subscription = IOReportCreateSubscription(nil, merged, &sub, 0, nil)?.takeRetainedValue() else { return nil }
        self.channels = merged
        self.subscription = subscription
    }

    func rate(interval: Double, convert: (CFDictionary, Double) -> Double?) -> Double? {
        guard let sample = IOReportCreateSamples(subscription, channels, nil)?.takeRetainedValue(),
              let dict = sample as? [String: Any], let items = dict["IOReportChannels"] as? NSArray else {
            previous = nil
            lastRate = nil
            return nil
        }
        var total = 0.0
        var found = false
        for i in 0..<items.count {
            let item = unsafeBitCast(CFArrayGetValueAtIndex(items as CFArray, i), to: CFDictionary.self)
            let raw = IOReportSimpleGetIntegerValue(item, 0)
            guard raw >= 0, let value = convert(item, Double(raw)) else { continue }
            total += value
            found = true
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard found, let previous, total >= previous.value,
              now - previous.time <= max(interval, 1) * 3 else {
            self.previous = found ? (total, now) : nil
            lastRate = nil
            return nil
        }
        let elapsed = now - previous.time
        // Settings edits may request an extra refresh before a rate can be measured.
        guard elapsed >= 0.25 else { return lastRate }
        lastRate = (total - previous.value) / elapsed
        self.previous = (total, now)
        return lastRate
    }
}
#endif

internal final class ProcessReader: Reader<[TopProcess]> {
    internal struct Client {
        let pid: Int
        let name: String
        let gpuTime: UInt64
        let queues: Int
    }

    internal struct Usage {
        private var clients: [UInt64: Client] = [:]
        private(set) var timestamp: UInt64? = nil

        mutating func sample(_ clients: [UInt64: Client], at timestamp: UInt64, interval: Double) -> [TopProcess]? {
            guard let previousTimestamp = self.timestamp, timestamp > previousTimestamp,
                  Double(timestamp - previousTimestamp) / 1e9 <= max(interval, 1) * 3 else {
                self.clients = clients
                self.timestamp = timestamp
                return nil
            }
            let elapsed = timestamp - previousTimestamp
            guard elapsed >= 250_000_000 else { return nil }
            defer {
                self.clients = clients
                self.timestamp = timestamp
            }

            var processes: [Int: TopProcess] = [:]
            for (id, client) in clients {
                // Client and queue count changes or reset counters need a fresh baseline.
                guard let previous = self.clients[id], previous.pid == client.pid,
                      previous.queues == client.queues, client.gpuTime >= previous.gpuTime else { continue }
                let usage = Double(client.gpuTime - previous.gpuTime) / Double(elapsed) * 100
                if processes[client.pid] == nil {
                    processes[client.pid] = TopProcess(pid: client.pid, name: client.name, usage: 0)
                }
                processes[client.pid]?.usage += usage
            }

            return processes.values.sorted {
                $0.usage != $1.usage ? $0.usage > $1.usage : $0.pid < $1.pid
            }
        }
    }

    private let title: String = "GPU"
    private let usageLock = NSLock()
    private var usage = Usage()

    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }

    override func setup() {
        self.setInterval(Store.shared.int(key: "\(self.title)_updateTopInterval", defaultValue: 1))
    }

    override func stop() {
        super.stop()
        self.usageLock.withLock { self.usage = Usage() }
    }

    override func read() {
        let limit = self.numberOfProcesses
        let sampleStart = mach_absolute_time()
        guard limit > 0, let clients = Self.readClients() else {
            self.usageLock.withLock { self.usage = Usage() }
            self.callback([])
            return
        }
        // IORegistry enumeration can take time. Keep the critical section
        // shared with stop() limited to the baseline and delta calculation.
        let processes = self.usageLock.withLock { () -> [TopProcess]? in
            guard self.active else { return nil }
            let previousTimestamp = self.usage.timestamp
            let list = self.usage.sample(clients, at: DispatchTime.now().uptimeNanoseconds, interval: self.interval ?? 1)
            if list == nil, self.usage.timestamp != previousTimestamp {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.refresh()
                }
            }
            return list
        }
        guard let processes else { return }

        self.callback(processes.prefix(limit).map { process in
            var process = process.identified(at: sampleStart)
            if let app = NSRunningApplication(processIdentifier: pid_t(process.pid)), let name = app.localizedName {
                process.name = name
            } else {
                var buffer = [UInt8](repeating: 0, count: 4096)
                let length = proc_pidpath(pid_t(process.pid), &buffer, UInt32(buffer.count))
                if length > 0, let path = String(bytes: buffer.prefix(Int(length)), encoding: .utf8) {
                    process.name = URL(fileURLWithPath: path).lastPathComponent
                }
            }
            return process
        })
    }

    internal static func readClients() -> [UInt64: Client]? {
        var iterator: io_iterator_t = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(kIOAcceleratorClassName), &iterator) == kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(iterator) }

        var clients: [UInt64: Client] = [:]
        var accelerator = IOIteratorNext(iterator)
        while accelerator != 0 {
            let service = accelerator
            defer { IOObjectRelease(service) }
            var children: io_iterator_t = io_iterator_t()
            guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children) == kIOReturnSuccess else { return nil }
            defer { IOObjectRelease(children) }

            var child = IOIteratorNext(children)
            while child != 0 {
                var properties: Unmanaged<CFMutableDictionary>?
                var id: UInt64 = 0
                if IORegistryEntryGetRegistryEntryID(child, &id) == kIOReturnSuccess,
                   IORegistryEntryCreateCFProperties(child, &properties, kCFAllocatorDefault, 0) == kIOReturnSuccess,
                   let properties = properties?.takeRetainedValue() as? [String: Any], let client = Self.parseClient(properties) {
                    clients[id] = client
                }
                IOObjectRelease(child)
                child = IOIteratorNext(children)
            }
            guard IOIteratorIsValid(children) != 0 else { return nil }
            accelerator = IOIteratorNext(iterator)
        }
        guard IOIteratorIsValid(iterator) != 0 else { return nil }
        return clients
    }

    internal static func parseClient(_ properties: [String: Any]) -> Client? {
        guard let creator = properties["IOUserClientCreator"] as? String, creator.hasPrefix("pid "),
              let queues = properties["AppUsage"] as? [[String: Any]] else { return nil }
        let parts = creator.dropFirst(4).split(separator: ",", maxSplits: 1)
        guard let first = parts.first, let pid = Int(first.trimmingCharacters(in: .whitespaces)), pid > 0, pid <= Int(Int32.max) else { return nil }
        guard !queues.isEmpty else { return nil }
        var total: UInt64 = 0
        for queue in queues {
            guard let raw = queue["accumulatedGPUTime"] as? NSNumber,
                  let time = UInt64(exactly: raw), time <= UInt64.max - total else { return nil }
            total += time
        }

        let name = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : "\(pid)"
        return Client(pid: pid, name: name, gpuTime: total, queues: queues.count)
    }
}
