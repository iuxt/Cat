//
//  readers.swift
//  Memory
//
//  Created by Serhiy Mytrovtsiy on 12/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import Kit

internal class UsageReader: Reader<RAM_Usage> {
    public var totalSize: Double = 0

    public override func setup() {
        var stats = host_basic_info()
        var count = UInt32(MemoryLayout<host_basic_info_data_t>.size / MemoryLayout<integer_t>.size)

        let kerr: kern_return_t = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_info(machHostPort, HOST_BASIC_INFO, $0, &count)
            }
        }

        if kerr == KERN_SUCCESS {
            self.totalSize = Double(stats.max_mem)
            return
        }

        self.totalSize = 0
        error("host_info(): \(String(cString: mach_error_string(kerr), encoding: String.Encoding.ascii) ?? "unknown error")", log: self.log)
    }

    public override func read() {
        var stats = vm_statistics64()
        var count = UInt32(MemoryLayout<vm_statistics64_data_t>.offset(of: \.swapped_count)! / MemoryLayout<integer_t>.size)

        let result: kern_return_t = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(machHostPort, HOST_VM_INFO64, $0, &count)
            }
        }

        if result == KERN_SUCCESS {
            let active = Double(stats.active_count) * Double(vm_page_size)
            let speculative = Double(stats.speculative_count) * Double(vm_page_size)
            let inactive = Double(stats.inactive_count) * Double(vm_page_size)
            let wired = Double(stats.wire_count) * Double(vm_page_size)
            let compressed = Double(stats.compressor_page_count) * Double(vm_page_size)
            let purgeable = Double(stats.purgeable_count) * Double(vm_page_size)
            let external = Double(stats.external_page_count) * Double(vm_page_size)
            let swapins = Int64(stats.swapins)
            let swapouts = Int64(stats.swapouts)

            let used = active + inactive + speculative + wired + compressed - purgeable - external
            let free = self.totalSize - used

            var intSize: size_t = MemoryLayout<uint>.size
            var pressureLevel: Int = 0
            sysctlbyname("kern.memorystatus_vm_pressure_level", &pressureLevel, &intSize, nil, 0)

            var pressureValue: RAMPressure
            switch pressureLevel {
            case 2: pressureValue = .warning
            case 4: pressureValue = .critical
            default: pressureValue = .normal
            }

            var memoryLevel: Int32 = 0
            var memoryLevelSize = MemoryLayout<Int32>.size
            var pressurePercentage: Int? = nil
            if sysctlbyname("kern.memorystatus_level", &memoryLevel, &memoryLevelSize, nil, 0) == 0,
               memoryLevelSize == MemoryLayout<Int32>.size, (0...100).contains(memoryLevel) {
                pressurePercentage = 100 - Int(memoryLevel)
            }

            var stringSize: size_t = MemoryLayout<xsw_usage>.size
            var swap: xsw_usage = xsw_usage()
            sysctlbyname("vm.swapusage", &swap, &stringSize, nil, 0)

            self.callback(RAM_Usage(
                total: self.totalSize,
                used: used,
                free: free,

                active: active,
                inactive: inactive,
                wired: wired,
                compressed: compressed,

                app: used - wired - compressed,
                cache: purgeable + external,

                swap: Swap(
                    total: Double(swap.xsu_total),
                    used: Double(swap.xsu_used),
                    free: Double(swap.xsu_avail)
                ),
                pressure: Pressure(level: pressureLevel, value: pressureValue, percentage: pressurePercentage),

                swapins: swapins,
                swapouts: swapouts
            ))
            return
        }

        error("host_statistics64(): \(String(cString: mach_error_string(result), encoding: String.Encoding.ascii) ?? "unknown error")", log: self.log)
    }
}

public class ProcessReader: Reader<[TopProcess]> {
    private let title: String = "RAM"

    private var numberOfProcesses: Int {
        get { Store.shared.int(key: "\(self.title)_processes", defaultValue: 8) }
    }

    private var combinedProcesses: Bool {
        get { Store.shared.bool(key: "\(self.title)_combinedProcesses", defaultValue: false) }
    }

    private typealias dynGetResponsiblePidFuncType = @convention(c) (CInt) -> CInt

    public override func setup() {
        self.popup = true
        self.setInterval(Store.shared.int(key: "\(self.title)_updateTopInterval", defaultValue: 1))
    }

    public override func read() {
        let limit = self.numberOfProcesses
        guard limit > 0 else { return }

        let sampleStart = mach_absolute_time()
        let combined = self.combinedProcesses
        let rows = Self.ranked(ProcessMetrics.processIDs(), limit: limit, footprint: {
            ProcessMetrics.usage(of: $0, at: sampleStart)?.ri_phys_footprint
        }, responsiblePID: { combined ? Self.getResponsiblePid($0) : $0 }, name: ProcessMetrics.name)
        // Recheck the displayed identities, including owners of grouped helpers.
        self.callback(rows.map { $0.identified(at: sampleStart) })
    }

    static func ranked(_ pids: ArraySlice<pid_t>, limit: Int, footprint: (pid_t) -> UInt64?,
                       responsiblePID: (pid_t) -> pid_t, name: (pid_t) -> String) -> [TopProcess] {
        guard limit > 0 else { return [] }
        var totals: [pid_t: UInt64] = [:]
        totals.reserveCapacity(pids.count)
        for pid in pids where pid > 0 {
            guard let bytes = footprint(pid) else { continue }
            let owner = responsiblePID(pid)
            totals[owner > 0 ? owner : pid, default: 0] += bytes
        }

        // Resolve names only for displayed rows, after summing all helpers.
        return totals.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value
        }.prefix(limit).map { pid, bytes in
            TopProcess(pid: Int(pid), name: name(pid), usage: Double(bytes))
        }
    }

    private static let dynGetResponsiblePidFunc: UnsafeMutableRawPointer? = {
        let result = dlsym(UnsafeMutableRawPointer(bitPattern: -1), "responsibility_get_pid_responsible_for_pid")
        if result == nil {
            error("Error loading responsibility_get_pid_responsible_for_pid")
        }
        return result
    }()

    private static func getResponsiblePid(_ childPid: pid_t) -> pid_t {
        guard let symbol = dynGetResponsiblePidFunc else { return childPid }
        return unsafeBitCast(symbol, to: dynGetResponsiblePidFuncType.self)(childPid)
    }
}
