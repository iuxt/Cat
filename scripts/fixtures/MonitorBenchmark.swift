import SwiftUI
import Kit
import class RAM.ProcessReader
import class CPU.ProcessReader
import class Disk.ProcessReader
import class Net.ProcessReader

/// Runs inside MonitorProbe's disposable application. Keep production timers,
/// status items and callbacks active while the main run loop processes events.
@MainActor
final class MonitorBenchmark {
    private typealias Kind = ResourceMonitorKind
    private let service = ResourceMonitorService()
    private var previews: [NSHostingView<AnyView>] = []
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private struct Snapshot {
        let time = ProcessInfo.processInfo.systemUptime
        let cpu = cpuSeconds(RUSAGE_SELF)
        let children = cpuSeconds(RUSAGE_CHILDREN)
        private let usage = processUsage()
        var footprint: Double { Double(usage.ri_phys_footprint) / 1_048_576 }
        var interruptWakeups: UInt64 { usage.ri_interrupt_wkups }

        private static func cpuSeconds(_ who: Int32) -> Double {
            var usage = rusage()
            precondition(getrusage(who, &usage) == 0)
            func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
            return seconds(usage.ru_utime) + seconds(usage.ru_stime)
        }

        private static func processUsage() -> rusage_info_current {
            var info = rusage_info_current()
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
                }
            }
            precondition(result == 0)
            return info
        }
    }

    private func modules() -> [Kit.Module] {
        Kind.allCases.compactMap { service.module(for: $0) as? Kit.Module }
    }

    private func configure(_ mode: String) {
        if mode == "detail-RAM-combined" { Store.shared.set(key: "RAM_combinedProcesses", value: true) }
        if mode == "detail-RAM-5s" { Store.shared.set(key: "RAM_updateTopInterval", value: 5) }
        if mode == "detail-RAM-hidden" { Store.shared.set(key: "RAM_processes", value: 0) }
        for kind in Kind.allCases {
            let enabled: Bool
            switch mode {
            case "off": enabled = false
            case "default", "idle": enabled = service.isEnabled(kind)
            case "default-sensors", "idle-sensors", "popup-CPU": enabled = service.isEnabled(kind) || kind == .sensors
            case "detail-RAM-5s", "detail-RAM-hidden", "detail-RAM-combined": enabled = kind == .memory
            case "all", "details", "toggle": enabled = true
            default: enabled = mode == kind.rawValue || mode == "detail-" + kind.rawValue
            }
            service.setEnabled(enabled, for: kind)
        }
        precondition(!service.publicIPEnabled && !service.connectivityEnabled)
        service.start()
        precondition(modules().count == Kind.allCases.filter(service.isEnabled).count)
        for module in modules() {
            precondition(module.enabled && module.menuBar.activeWidgets.count == 1)
            if mode == "details" || mode.hasPrefix("detail-") {
                module.setPreviewVisible(true)
                // SwiftUI creates detail controls lazily. Retain a measured host
                // so this case exercises the actual detail page as well as its readers.
                let host = NSHostingView(rootView: AnyView(module.preview.content().frame(width: 600)))
                let size = host.fittingSize
                precondition(size.height > 0 && size.width == 600)
                host.setFrameSize(size)
                host.layoutSubtreeIfNeeded()
                previews.append(host)
                precondition(module.preview.contentLoaded)
            }
        }
    }

    // Six logical files share a cached 32 MiB fixture. Each batch runs all
    // three checksum algorithms with Cat's normal worker limit.
    private func checksumBatch(_ url: URL) async {
        let inputs = Array(repeating: ChecksumInput(url: url), count: 6)
        var completed = Set<Int>()
        await ChecksumService.calculate(inputs: inputs) { update in
            precondition(update.error == nil)
            if update.digest != nil { completed.insert(update.index) }
        }
        precondition(completed.count == inputs.count * ChecksumAlgorithm.allCases.count)
    }

    // Count retained chart points, not timer firings. Each series holds 600
    // points and either direction can be unavailable for a disk.
    private func sampleCounts(since date: Date, in modules: [Kit.Module]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for module in modules {
            let summary = module.preview.summary(hours: 0, at: Date())
            let lines = [summary?.primary, summary?.secondary].compactMap { $0 }
            counts[module.name] = lines.map { line in
                line.points.compactMap { $0 }.filter { $0.ts >= date && $0.value.isFinite }.count
            }.max() ?? 0
        }
        return counts
    }

    // Exercise two days of minute aggregation without waiting for wall time.
    // Use the CPU preview to read back one of the 100 synthetic series.
    private func history() -> [String: Any] {
        let module = Kind.cpu.makeModule() as! Kit.Module
        defer { module.terminate() }
        let preview = module.preview
        let epoch = Date(timeIntervalSince1970: 1_800_000_000)
        func points(endingAt minute: Int) -> [DoubleValue?] {
            let date = epoch.addingTimeInterval(Double(minute * 60))
            return preview.summary(hours: 24, at: date)!.primary.points
        }
        var fields = Dictionary(uniqueKeysWithValues: (1..<100).map { ("field\($0)", 1.0) })
        var footprints: [Double] = []
        let start = Snapshot()
        for minute in 0..<2880 {
            for tick in 0..<20 {
                fields["usage"] = Double(minute + tick)
                let date = epoch.addingTimeInterval(Double(minute * 60 + tick * 3))
                preview.minutes.append(fields, at: date)
            }
            if minute == 1439 || minute == 2879 {
                let series = points(endingAt: minute)
                precondition(series.count == 1440)
                for (i, point) in series.enumerated() {
                    precondition(point?.value == Double(minute - 1439 + i) + 9.5)
                }
                footprints.append(Snapshot().footprint)
            }
        }
        precondition(points(endingAt: 1439).allSatisfy { $0 == nil }, "Expired history still present")
        return ["case": "history", "seconds": now - start.time, "fields": fields.count,
                "startMiB": start.footprint, "day1MiB": footprints[0], "day2MiB": footprints[1]]
    }

    private func emit(_ result: [String: Any]) {
        let data = try! JSONSerialization.data(withJSONObject: result, options: .sortedKeys)
        print(String(decoding: data, as: UTF8.self))
    }

    // Chart points only measure memory usage, not the separate process reader.
    // Time delivery of actual lists without persisting names or PIDs.
    private func processCadence(_ name: String, seconds: Double) async {
        Store.shared.set(key: "RAM_combinedProcesses", value: name == "ram-list-combined")
        var arrivals: [Double] = []
        var counts: [Int] = []
        let reader = RAM.ProcessReader(.RAM) { rows in
            guard let rows, !rows.isEmpty else { return }
            precondition(rows.allSatisfy { !$0.name.isEmpty && $0.usage > 0 })
            precondition(zip(rows, rows.dropFirst()).allSatisfy { $0.usage >= $1.usage })
            arrivals.append(ProcessInfo.processInfo.systemUptime)
            counts.append(rows.count)
        }
        precondition(reader.interval == 1)
        let start = now
        reader.start()
        try! await Task.sleep(for: .seconds(seconds))
        reader.stop()
        let intervals = zip(arrivals, arrivals.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
        precondition(!arrivals.isEmpty, "No memory process lists delivered")
        var result: [String: Any] = [
            "case": name, "seconds": now - start, "lists": arrivals.count,
            "minRows": counts.min()!, "firstMS": (arrivals[0] - start) * 1000,
        ]
        if !intervals.isEmpty {
            result["meanIntervalMS"] = intervals.reduce(0, +) / Double(intervals.count)
            result["maxIntervalMS"] = intervals.last!
        }
        emit(result)
    }

    // These readers need two samples for a rate. Count all deliveries after
    // warmup, including legitimate empty lists when disk activity is idle.
    private func rateCadence(_ name: String, seconds: Double) async {
        var arrivals: [Double] = []
        var firstNonempty: Double?
        var nonempty = 0
        var started = false
        func record<P: Process_p>(_ rows: [P]?) {
            guard let rows else { return }
            if firstNonempty == nil && !rows.isEmpty { firstNonempty = now }
            guard started else { return }
            precondition(rows.allSatisfy { !$0.name.isEmpty })
            arrivals.append(now)
            if !rows.isEmpty { nonempty += 1 }
        }
        let reader: any Reader_p
        switch name {
        case "cpu-list":
            reader = CPU.ProcessReader(.CPU, popup: true) { record($0) }
        case "disk-list":
            reader = Disk.ProcessReader(.disk, popup: true) { record($0) }
        default:
            reader = Net.ProcessReader(.network, popup: true) { record($0) }
        }
        let launch = now
        reader.start()
        try! await Task.sleep(for: .seconds(2.5))
        let start = now
        started = true
        try! await Task.sleep(for: .seconds(seconds))
        reader.stop()
        precondition(!arrivals.isEmpty)
        var result: [String: Any] = ["case": name, "seconds": now - start, "lists": arrivals.count,
                                     "nonempty": nonempty]
        if let firstNonempty { result["firstMS"] = (firstNonempty - launch) * 1000 }
        let gaps = zip(arrivals, arrivals.dropFirst()).map { ($1 - $0) * 1000 }
        if let longest = gaps.max() {
            result["meanIntervalMS"] = gaps.reduce(0, +) / Double(gaps.count)
            result["maxIntervalMS"] = longest
        }
        emit(result)
    }

    func run(_ name: String, seconds: Double) async {
        defer {
            previews.removeAll()
            service.stop()
        }
        if name == "history" {
            emit(history())
            return
        }
        if name.hasPrefix("ram-list") {
            await processCadence(name, seconds: seconds)
            return
        }
        if name.hasSuffix("-list") {
            await rateCadence(name, seconds: seconds)
            return
        }
        let load = name.hasPrefix("load-")
        let mode = load ? String(name.dropFirst(5)) : name
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { if load { try? FileManager.default.removeItem(at: file) } }
        if load {
            try! Data(repeating: 0x5A, count: 32 * 1_048_576).write(to: file)
        }
        let launch = now
        configure(mode)
        // A settings preview omits the actual window, CPU temperature, and
        // process row layout. Exercise the same action as a menu bar click.
        var cpuPopup: PopupWindow?
        if mode == "popup-CPU" {
            let cpu = service.module(for: .cpu) as! Kit.Module
            cpu.menuBar.activeWidgets.first?.menuBarItem?.button?.performClick(nil)
            cpuPopup = NSApp.windows.compactMap { $0 as? PopupWindow }.first { $0.isVisible && $0.title == cpu.name }
            precondition(cpuPopup != nil, "CPU popup did not open")
        }
        let startup = (now - launch) * 1000
        let active = modules()
        if load { await checksumBatch(file) }
        try! await Task.sleep(for: .seconds(3.5))
        let initial = mode == "toggle" ? sampleCounts(since: .distantPast, in: active) : [:]

        // Record the excess gap between successive 20 ms main queue ticks.
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        var gaps: [Double] = []
        var previous = now
        timer.setEventHandler {
            let tick = ProcessInfo.processInfo.systemUptime
            gaps.append(max(0, (tick - previous) * 1000 - 20))
            previous = tick
        }
        // The latency probe would introduce 50 extra wakeups per second.
        let idle = mode == "idle" || mode == "idle-sensors"
        if !idle {
            timer.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20))
        }
        timer.resume()
        defer { timer.cancel() }
        let since = Date()
        if let cpuPopup { precondition(cpuPopup.isVisible, "CPU popup closed during warmup") }
        let start = Snapshot()
        var batches = 0
        var cycles = 0
        var cycleFootprints: [String: Double] = [:]
        if load {
            repeat {
                await checksumBatch(file)
                batches += 1
            } while now - start.time < seconds
        } else if mode == "toggle" {
            repeat {
                for kind in Kind.allCases { service.setEnabled(false, for: kind) }
                precondition(active.allSatisfy { !$0.enabled && $0.menuBar.activeWidgets.isEmpty })
                try! await Task.sleep(for: .milliseconds(100))
                for kind in Kind.allCases { service.setEnabled(true, for: kind) }
                precondition(active.allSatisfy { $0.enabled && $0.menuBar.activeWidgets.count == 1 })
                try! await Task.sleep(for: .milliseconds(100))
                cycles += 1
                if cycles.isMultiple(of: 25) { cycleFootprints[String(cycles)] = Snapshot().footprint }
            } while now - start.time < seconds
        } else {
            try! await Task.sleep(for: .seconds(seconds))
        }
        let end = Snapshot()
        if let cpuPopup { precondition(cpuPopup.isVisible, "CPU popup closed during measurement") }
        let elapsed = end.time - start.time
        var result: [String: Any] = [
            "case": name, "seconds": elapsed, "setupMS": startup,
            "cpuPercent": (end.cpu - start.cpu) * 100 / elapsed,
            "childPercent": (end.children - start.children) * 100 / elapsed,
            "startMiB": start.footprint, "endMiB": end.footprint,
            "samples": sampleCounts(since: since, in: active),
        ]
        if idle {
            precondition(gaps.isEmpty)
            result["interruptWakeupsPerSecond"] = Double(end.interruptWakeups - start.interruptWakeups) / elapsed
        } else {
            precondition(!gaps.isEmpty, "No main queue ticks during measurement")
            gaps.sort()
            result["p99ExcessMS"] = gaps[Int(ceil(Double(gaps.count) * 0.99)) - 1]
            result["maxExcessMS"] = gaps.last!
        }
        if load {
            result["batches"] = batches
            result["logicalMiBps"] = Double(batches * 6 * 32) / elapsed
        }
        if mode == "toggle" {
            result["cycles"] = cycles
            result["cycleMiB"] = cycleFootprints
            for kind in Kind.allCases { service.setEnabled(false, for: kind) }
            try! await Task.sleep(for: .seconds(2))
            let disabled = Date()
            let before = Snapshot()
            try! await Task.sleep(for: .seconds(6))
            let after = Snapshot()
            result["disabledCPUPercent"] = (after.cpu - before.cpu) * 100 / (after.time - before.time)
            result["disabledMiB"] = after.footprint
            let stopped = sampleCounts(since: disabled, in: active)
            precondition(stopped.values.allSatisfy { $0 == 0 })
            result["disabledSamples"] = stopped
            let resumed = Date()
            for kind in Kind.allCases { service.setEnabled(true, for: kind) }
            try! await Task.sleep(for: .seconds(5))
            let restored = sampleCounts(since: resumed, in: active)
            for kind in [Kind.cpu, .memory, .network] where initial[kind.rawValue, default: 0] > 0 {
                precondition(restored[kind.rawValue, default: 0] > 0, "Missing samples after restarting \(kind)")
            }
            result["resumedSamples"] = restored
            result["resumedMiB"] = Snapshot().footprint
        }
        emit(result)
    }
}
