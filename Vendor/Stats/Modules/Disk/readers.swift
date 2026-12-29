//
//  readers.swift
//  Disk
//
//  Created by Serhiy Mytrovtsiy on 07/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import IOKit.storage
import CoreServices

let kIONVMeSMARTUserClientTypeID = CFUUIDGetConstantUUIDWithBytes(nil,
                                                                  0xAA, 0x0F, 0xA6, 0xF9,
                                                                  0xC2, 0xD6, 0x45, 0x7F,
                                                                  0xB1, 0x0B, 0x59, 0xA1,
                                                                  0x32, 0x53, 0x29, 0x2F
)
let kIONVMeSMARTInterfaceID = CFUUIDGetConstantUUIDWithBytes(nil,
                                                             0xCC, 0xD1, 0xDB, 0x19,
                                                             0xFD, 0x9A, 0x4D, 0xAF,
                                                             0xBF, 0x95, 0x12, 0x45,
                                                             0x4B, 0x23, 0x0A, 0xB6
)
let kIOCFPlugInInterfaceID = CFUUIDGetConstantUUIDWithBytes(nil,
                                                            0xC2, 0x44, 0xE8, 0x58,
                                                            0x10, 0x9C, 0x11, 0xD4,
                                                            0x91, 0xD4, 0x00, 0x50,
                                                            0xE4, 0xC6, 0x42, 0x6F
)
let kIOATASMARTUserClientTypeID = CFUUIDGetConstantUUIDWithBytes(nil,
                                                                 0x24, 0x51, 0x4B, 0x7A,
                                                                 0x28, 0x04, 0x11, 0xD6,
                                                                 0x8A, 0x02, 0x00, 0x30,
                                                                 0x65, 0x70, 0x48, 0x66
)
let kIOATASMARTInterfaceID = CFUUIDGetConstantUUIDWithBytes(nil,
                                                            0x08, 0xAB, 0xE2, 0x1C,
                                                            0x20, 0xD4, 0x11, 0xD6,
                                                            0x8D, 0xF6, 0x00, 0x03,
                                                            0x93, 0x5A, 0x76, 0xB2
)

internal class CapacityReader: Reader<Disks> {
    private let readLock = NSLock()
    private let list = Disks()

    private var purgableSpace: [URL: (Date, Int64)] = [:]

    public override func read() {
        self.readLock.lock()
        defer { self.readLock.unlock() }

        let keys: [URLResourceKey] = [.volumeNameKey]
        let removableState = Store.shared.bool(key: "Disk_removable", defaultValue: false)
        guard let paths = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return
        }

        guard let session = DASessionCreate(kCFAllocatorDefault) else {
            error("cannot create main DASessionCreate()", log: self.log)
            return
        }

        var active: [String] = []
        for url in paths {
            if url.pathComponents.count == 1 || (url.pathComponents.count > 1 && url.pathComponents[1] == "Volumes") {
                if let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL) {
                    if let diskName = DADiskGetBSDName(disk) {
                        let BSDName: String = String(cString: diskName)
                        active.append(BSDName)

                        if let d = self.list.first(where: { $0.BSDName == BSDName}), let idx = self.list.index(where: { $0.BSDName == BSDName}) {
                            if d.removable && !removableState {
                                if let path = d.path { self.purgableSpace.removeValue(forKey: path) }
                                self.list.remove(at: idx)
                                continue
                            }

                            if driveIdentityChanged(d, url, disk) {
                                if let path = d.path { self.purgableSpace.removeValue(forKey: path) }
                                self.list.remove(at: idx)
                            } else {
                                if let path = d.path {
                                    self.list.updateFreeSize(idx, newValue: self.diskSpaceInBytes(path, fileSystem: d.fileSystem).free)
                                }
                                continue
                            }
                        }

                        if var d = driveDetails(disk, removableState: removableState) {
                            if let path = d.path {
                                let space = self.diskSpaceInBytes(path, fileSystem: d.fileSystem)
                                d.free = space.free
                                d.size = space.total
                            }
                            guard d.size != 0 else {
                                continue
                            }
                            self.list.append(d)
                            self.list.sort()
                        }
                    }
                }
            }
        }

        active.difference(from: self.list.map{ $0.BSDName }).forEach { (BSDName: String) in
            if let idx = self.list.index(where: { $0.BSDName == BSDName }) {
                let d = self.list.array[idx]
                if let path = d.path { self.purgableSpace.removeValue(forKey: path) }
                self.list.remove(at: idx)
            }
        }

        self.callback(Disks(self.list.array))

    }
    private func diskSpaceInBytes(_ path: URL, fileSystem: String) -> (total: Int64, free: Int64) {
        var path = path
        path.removeAllCachedResourceValues()

        var stat = statfs()
        if statfs(path.path, &stat) == 0 {
            let total = Int64(stat.f_blocks) * Int64(stat.f_bsize)
            let available = Int64(stat.f_bavail) * Int64(stat.f_bsize)
            let used = total - available

            var purgeable: Int64 = 0
            if fileSystem == "apfs" {
                if let pair = self.purgableSpace[path], Date().timeIntervalSince(pair.0) <= 60 {
                    purgeable = pair.1
                } else {
                    let value = CSDiskSpaceGetRecoveryEstimate(path as NSURL)
                    if used > 0 && value <= UInt64(used) {
                        purgeable = Int64(value)
                    }
                    self.purgableSpace[path] = (Date(), purgeable)
                }
            }

            return (total, available + purgeable)
        }

        var total: Int64 = 0
        var free: Int64 = 0

        do {
            let systemAttributes = try FileManager.default.attributesOfFileSystem(forPath: path.path)
            total = (systemAttributes[FileAttributeKey.systemSize] as? NSNumber)?.int64Value ?? 0
            free = (systemAttributes[FileAttributeKey.systemFreeSize] as? NSNumber)?.int64Value ?? 0
        } catch let err {
            error("error retrieving disk space: \(err.localizedDescription)", log: self.log)
        }

        do {
            let values = try path.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let capacity = values.volumeAvailableCapacityForImportantUsage, capacity != 0 {
                free = capacity
            }
        } catch let err {
            error("error retrieving free space: \(err.localizedDescription)", log: self.log)
        }

        return (total, free)
    }
}

internal class ActivityReader: Reader<Disks> {
    struct Baseline {
        var list = Disks()
        var samples: [UInt64: (read: UInt64?, write: UInt64?, time: UInt64)] = [:]
    }
    private let stateLock = NSLock()
    private var baseline = Baseline()
    private var generation: UInt64 = 0

    override func setup() {
        self.setInterval(1)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(self.reset), name: NSWorkspace.didWakeNotification, object: nil)
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    public override func pause() {
        super.pause()
        self.reset()
    }

    public override func stop() {
        super.stop()
        self.reset()
    }

    @objc private func reset() {
        self.stateLock.withLock {
            self.generation &+= 1
            self.baseline = Baseline()
        }
    }

    public override func read() {
        if let list = self.collect(Self.readVolumes) { self.callback(list) }
    }

    // Reader serializes reads. A stop or wake can invalidate the baseline
    // immediately, even while Disk Arbitration is waiting for a slow volume.
    func collect(_ sample: (inout Baseline) -> Disks) -> Disks? {
        var (next, generation) = self.stateLock.withLock { (self.baseline, self.generation) }
        let list = sample(&next)
        next.list = list
        return self.stateLock.withLock {
            guard generation == self.generation else { return nil }
            self.baseline = next
            return list
        }
    }

    private static func readVolumes(_ baseline: inout Baseline) -> Disks {
        let keys: [URLResourceKey] = [.volumeNameKey]
        let removableState = Store.shared.bool(key: "Disk_removable", defaultValue: false)
        guard let paths = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys),
              let session = DASessionCreate(kCFAllocatorDefault) else {
            baseline.samples.removeAll()

            let list = Disks()

            for var d in baseline.list.array {
                d.activity = stats()
                list.append(d)
            }

            return list
        }

        let list = Disks()
        var values: [UInt64: stats] = [:]
        for url in paths {
            if url.pathComponents.count == 1 || (url.pathComponents.count > 1 && url.pathComponents[1] == "Volumes") {
                guard let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL) else {
                    if var d = baseline.list.first(where: { $0.path == url }), !d.removable || removableState {
                        d.activity = stats()
                        list.append(d)
                    }
                    continue
                }
                guard var d = driveDetails(disk, removableState: removableState) else { continue }
                defer { list.append(d) }

                let media = DADiskCopyIOMedia(disk)
                guard media != 0 else { continue }
                defer { IOObjectRelease(media) }
                guard let drivers = getDeviceIODrivers(media) else { continue }
                defer { drivers.values.forEach { IOObjectRelease($0) } }

                d.activity = Self.volumeActivity(drivers, values: &values) { id, driver in
                    Self.driverActivity(id, driver, baseline: &baseline)
                }
            }
        }

        list.sort()
        baseline.samples = baseline.samples.filter { values[$0.key] != nil }
        return list
    }

    private static func driverActivity(_ id: UInt64, _ driver: io_registry_entry_t, baseline: inout Baseline) -> stats {
        let property = IORegistryEntryCreateCFProperty(driver, kIOBlockStorageDriverStatisticsKey as CFString, kCFAllocatorDefault, 0)
        let counters = property?.takeRetainedValue() as? NSDictionary
        let time = DispatchTime.now().uptimeNanoseconds
        let previous = baseline.samples[id]
        let elapsed = previous.map { time > $0.time ? Double(time - $0.time) / 1_000_000_000 : 0 } ?? 0

        let read = ActivityReader.activity(counters?.object(forKey: kIOBlockStorageDriverStatisticsBytesReadKey), previous: previous?.read, elapsed: elapsed)
        let write = ActivityReader.activity(counters?.object(forKey: kIOBlockStorageDriverStatisticsBytesWrittenKey), previous: previous?.write, elapsed: elapsed)
        baseline.samples[id] = (read.bytes, write.bytes, time)
        return stats(read: read.rate, write: write.rate,
                     readBytes: read.bytes.map { Int64(clamping: $0) }, writeBytes: write.bytes.map { Int64(clamping: $0) })
    }

    internal static func volumeActivity(_ drivers: [UInt64: io_registry_entry_t], values: inout [UInt64: stats], sample: (UInt64, io_registry_entry_t) -> stats) -> stats {
        // Partial data from a multi-device volume is not a volume total.
        func sum(_ lhs: Int64?, _ rhs: Int64?) -> Int64? {
            guard let lhs, let rhs else { return nil }
            let (value, overflow) = lhs.addingReportingOverflow(rhs)
            return overflow ? Int64.max : value
        }

        guard !drivers.isEmpty else { return stats() }
        var total = stats(read: 0, write: 0, readBytes: 0, writeBytes: 0)
        for (id, driver) in drivers {
            let value = values[id] ?? sample(id, driver)
            values[id] = value

            total.read = sum(total.read, value.read)
            total.write = sum(total.write, value.write)
            total.readBytes = sum(total.readBytes, value.readBytes)
            total.writeBytes = sum(total.writeBytes, value.writeBytes)
        }
        return total
    }

    internal static func activity(_ value: Any?, previous: UInt64?, elapsed: Double) -> (bytes: UInt64?, rate: Int64?) {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFNumberGetTypeID(),
              ["c", "s", "i", "l", "q", "C", "S", "I", "L", "Q"].contains(String(cString: number.objCType)),
              let bytes = UInt64(number.stringValue) else {
            return (nil, nil)
        }
        guard let previous, bytes >= previous, elapsed > 0, elapsed.isFinite else {
            return (bytes, nil)
        }

        let rate = Double(bytes - previous) / elapsed
        return (bytes, rate >= Double(Int64.max) ? Int64.max : Int64(rate))
    }
}

// Returns retained storage drivers keyed by registry entry ID.
private func getDeviceIODrivers(_ media: io_registry_entry_t) -> [UInt64: io_registry_entry_t]? {
    IOObjectRetain(media)

    var entries = [media]
    defer { entries.forEach { IOObjectRelease($0) } }
    var visited: Set<UInt64> = []
    var drivers: [UInt64: io_registry_entry_t] = [:]
    var index = 0

    while index < entries.count {
        let entry = entries[index]
        index += 1
        var id: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(entry, &id) == KERN_SUCCESS else { return nil }
        guard visited.insert(id).inserted else { continue }
        guard visited.count <= 256 else { return nil }

        if IOObjectConformsTo(entry, kIOBlockStorageDriverClass) != 0 {
            drivers[id] = entry
            continue
        }

        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetParentIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var parent = IOIteratorNext(iterator)
        while parent != 0 {
            entries.append(parent)
            parent = IOIteratorNext(iterator)
        }
        guard IOIteratorIsValid(iterator) != 0 else { return nil }
    }

    drivers.values.forEach { IOObjectRetain($0) }
    return drivers
}

private func driveIdentifier(_ disk: DADisk, description: [String: AnyObject], bsdName: String) -> String {
    for key in [kDADiskDescriptionMediaUUIDKey, kDADiskDescriptionVolumeUUIDKey] {
        guard let value = description[key as String], CFGetTypeID(value) == CFUUIDGetTypeID() else { continue }
        let uuid = CFUUIDCreateString(kCFAllocatorDefault, (value as! CFUUID)) as String
        if uuid != "00000000-0000-0000-0000-000000000000" { return uuid }
    }
    // A new device may reuse both a BSD name and a mount point between polls.
    let media = DADiskCopyIOMedia(disk)
    guard media != 0 else { return bsdName }
    defer { IOObjectRelease(media) }
    var id: UInt64 = 0
    guard IORegistryEntryGetRegistryEntryID(media, &id) == KERN_SUCCESS else { return bsdName }
    return "\(bsdName)-\(id)"
}

private func driveIdentityChanged(_ d: drive, _ url: URL, _ disk: DADisk) -> Bool {
    guard d.path?.path == url.path, let description = DADiskCopyDescription(disk) as? [String: AnyObject] else { return true }
    if let kind = description[kDADiskDescriptionVolumeKindKey as String] as? String, kind != d.fileSystem { return true }
    return d.uuid != driveIdentifier(disk, description: description, bsdName: d.BSDName)
}

// Mount points can be reused between polls. Resolve the target again before
// an action so a stale row cannot open or eject a different volume.
struct DiskLocation {
    let uuid: String
    let path: URL?

    init(_ disk: drive) {
        self.uuid = disk.uuid
        self.path = disk.path
    }

    func verifiedPath(lookup: (URL) -> String? = DiskLocation.identifier) -> URL? {
        guard let path, !uuid.isEmpty, lookup(path) == uuid else { return nil }
        return path
    }

    private static func identifier(at url: URL) -> String? {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let current = driveDetails(disk, removableState: true),
              current.path?.path == url.path else { return nil }
        return current.uuid
    }
}

private func driveDetails(_ disk: DADisk, removableState: Bool) -> drive? {
    var d: drive = drive()

    if let bsdName = DADiskGetBSDName(disk) {
        d.BSDName = String(cString: bsdName)
    }

    if let diskDescription = DADiskCopyDescription(disk) {
        if let dict = diskDescription as? [String: AnyObject] {
            if let removable = dict[kDADiskDescriptionMediaRemovableKey as String] as? Bool {
                if removable {
                    if !removableState {
                        return nil
                    }
                    d.removable = true
                }
            }

            d.uuid = driveIdentifier(disk, description: dict, bsdName: d.BSDName)
            if let mediaName = dict[kDADiskDescriptionVolumeNameKey as String] as? String {
                d.mediaName = mediaName
                if d.mediaName == "Recovery" {
                    return nil
                }
            }
            if d.mediaName.isEmpty {
                if let mediaName = dict[kDADiskDescriptionMediaNameKey as String] as? String {
                    d.mediaName = mediaName
                    if d.mediaName == "Recovery" {
                        return nil
                    }
                }
            }
            if let deviceModel = dict[kDADiskDescriptionDeviceModelKey as String] as? String {
                d.model = deviceModel.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let deviceProtocol = dict[kDADiskDescriptionDeviceProtocolKey as String] as? String {
                d.connectionType = deviceProtocol
            }
            if let volumePath = dict[kDADiskDescriptionVolumePathKey as String] {
                if let url = volumePath as? NSURL {
                    d.path = url as URL

                    if let components = url.pathComponents {
                        d.root = components.count == 1

                        if components.count > 1 && components[1] == "Volumes" {
                            if let name: String = url.lastPathComponent, !name.isEmpty {
                                d.mediaName = name
                            }
                        }
                    }
                }
            }
            if let volumeKind = dict[kDADiskDescriptionVolumeKindKey as String] as? String {
                d.fileSystem = volumeKind
            }
            if let writable = dict[kDADiskDescriptionMediaWritableKey as String] as? Bool {
                d.writable = writable
            }
            if let encrypted = dict[kDADiskDescriptionMediaEncryptedKey as String] as? Bool {
                d.encrypted = encrypted
            }
        }
    }

    if d.path == nil {
        return nil
    }

    return d
}

struct DiskProcessSample {
    let startTime: UInt64
    let read: UInt64
    let write: UInt64

    func rates(since previous: Self, elapsed: TimeInterval) -> (read: Int, write: Int)? {
        guard startTime == previous.startTime, read >= previous.read, write >= previous.write,
              elapsed > 0, elapsed <= 3 else { return nil }
        func rate(_ bytes: UInt64) -> Int {
            let value = Double(bytes) / elapsed
            return value >= Double(Int.max) ? Int.max : Int(value)
        }
        return (rate(read - previous.read), rate(write - previous.write))
    }
}

public class ProcessReader: Reader<[Disk_process]> {
    private let sampleLock = NSLock()
    private var previous: (uptime: TimeInterval, samples: [Int32: DiskProcessSample])?

    public override func stop() {
        super.stop()
        self.sampleLock.withLock { self.previous = nil }
    }

    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(ModuleType.disk.stringValue)_processes", defaultValue: 5)
    }

    public override func setup() {
        self.popup = true
        self.setInterval(1)
    }

    public override func read() {
        let count = self.numberOfProcesses
        guard count > 0, let output = processList(path: "/bin/ps", arguments: ["-Aceo pid,comm", "-r"]) else {
            self.sampleLock.withLock { self.previous = nil }
            self.callback([])
            return
        }

        let uptime = ProcessInfo.processInfo.systemUptime
        let previous = self.sampleLock.withLock { self.previous }
        var snapshot: [Int32: DiskProcessSample] = [:]
        var processes: [Disk_process] = []
        output.enumerateLines { (line, _) in
            let str = line.trimmingCharacters(in: .whitespaces)
            let pidFind = str.findAndCrop(pattern: "^\\d+")
            guard let pid = Int32(pidFind.cropped) else { return }
            let name = pidFind.remain

            var usage = rusage_info_current()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: (rusage_info_t?.self), capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_CURRENT, $0)
                }
            }
            guard result != -1 else { return }

            let sample = DiskProcessSample(startTime: usage.ri_proc_start_abstime,
                                           read: usage.ri_diskio_bytesread, write: usage.ri_diskio_byteswritten)
            snapshot[pid] = sample
            guard let previous, let old = previous.samples[pid],
                  let rates = sample.rates(since: old, elapsed: uptime - previous.uptime),
                  rates.read != 0 || rates.write != 0 else { return }
            processes.append(Disk_process(pid: Int(pid), name: name, read: rates.read, write: rates.write, startTime: sample.startTime))
        }
        self.sampleLock.withLock {
            if self.active { self.previous = (uptime, snapshot) }
        }

        processes.sort {
            let firstMax = max($0.read, $0.write)
            let secondMax = max($1.read, $1.write)
            let firstMin = min($0.read, $0.write)
            let secondMin = min($1.read, $1.write)

            if firstMax == secondMax && firstMin != secondMin { // max values are the same, min not. Sort by min values
                return firstMin < secondMin
            }
            return firstMax < secondMax // max values are not the same, sort by max value
        }

        self.callback(processes.suffix(count).reversed())
    }
}

internal class SMARTReader: Reader<Disks> {
    private let readLock = NSLock()
    private let list = Disks()

    private var SMART: Bool {
        Store.shared.bool(key: "\(ModuleType.disk.stringValue)_SMART", defaultValue: true)
    }
    private var ATASMART: Bool {
        Store.shared.bool(key: "\(ModuleType.disk.stringValue)_ATASMART", defaultValue: false)
    }

    override func setup() {
        self.setInterval(Store.shared.int(key: "\(ModuleType.disk.stringValue)_updateSMARTInterval", defaultValue: 30))
    }

    public override func read() {
        self.readLock.lock()
        defer { self.readLock.unlock() }

        guard self.SMART else { return }

        let keys: [URLResourceKey] = [.volumeNameKey]
        let removableState = Store.shared.bool(key: "Disk_removable", defaultValue: false)
        guard let paths = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return
        }

        guard let session = DASessionCreate(kCFAllocatorDefault) else {
            error("cannot create a DASessionCreate()", log: self.log)
            return
        }

        var active: [String] = []
        for url in paths {
            if url.pathComponents.count == 1 || (url.pathComponents.count > 1 && url.pathComponents[1] == "Volumes") {
                if let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL) {
                    if let diskName = DADiskGetBSDName(disk) {
                        let BSDName: String = String(cString: diskName)
                        active.append(BSDName)

                        if let d = self.list.first(where: { $0.BSDName == BSDName}), let idx = self.list.index(where: { $0.BSDName == BSDName}) {
                            if d.removable && !removableState {
                                self.list.remove(at: idx)
                                continue
                            }

                            if driveIdentityChanged(d, url, disk) {
                                self.list.remove(at: idx)
                            } else {
                                self.list.updateSMARTData(idx, smart: self.getSMARTDetails(for: disk))
                                continue
                            }
                        }

                        if var d = driveDetails(disk, removableState: removableState) {
                            d.smart = self.getSMARTDetails(for: disk)
                            self.list.append(d)
                            self.list.sort()
                        }
                    }
                }
            }
        }

        active.difference(from: self.list.map{ $0.BSDName }).forEach { (BSDName: String) in
            if let idx = self.list.index(where: { $0.BSDName == BSDName }) {
                self.list.remove(at: idx)
            }
        }

        self.callback(Disks(self.list.array))
    }

    private func getSMARTDetails(for volume: DADisk) -> smart_t? {
        guard self.SMART else { return nil }

        var disk = DADiskCopyIOMedia(volume)
        guard disk != kIOReturnSuccess else { return nil }
        defer { IOObjectRelease(disk) }

        while IOObjectConformsTo(disk, kIOBlockStorageDeviceClass) == 0 {
            var parent: io_registry_entry_t = 0
            let error = IORegistryEntryGetParentEntry(disk, kIOServicePlane, &parent)
            if error != kIOReturnSuccess || parent == kIOReturnSuccess { return nil }
            IOObjectRelease(disk)
            disk = parent
        }

        guard IOObjectConformsTo(disk, kIOBlockStorageDeviceClass) > 0 else { return nil }

        if let smart = self.getNVMeSMART(for: disk) { return smart }
        if self.ATASMART, let smart = self.getATASMART(for: disk) { return smart }
        return nil
    }

    private func getNVMeSMART(for disk: io_object_t) -> smart_t? {
        guard let raw = IORegistryEntryCreateCFProperty(disk, "NVMe SMART Capable" as CFString, kCFAllocatorDefault, 0),
              let val = raw.takeRetainedValue() as? Bool, val else {
            return nil
        }

        var pluginInterface: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var smartInterface: UnsafeMutablePointer<UnsafeMutablePointer<IONVMeSMARTInterface>?>?
        var score: Int32  = 0

        var result = IOCreatePlugInInterfaceForService(disk, kIONVMeSMARTUserClientTypeID, kIOCFPlugInInterfaceID, &pluginInterface, &score)
        guard result == kIOReturnSuccess else { return nil }
        defer {
            if pluginInterface != nil {
                IODestroyPlugInInterface(pluginInterface)
            }
        }

        result = withUnsafeMutablePointer(to: &smartInterface) {
            $0.withMemoryRebound(to: Optional<LPVOID>.self, capacity: 1) {
                pluginInterface?.pointee?.pointee.QueryInterface(pluginInterface, CFUUIDGetUUIDBytes(kIONVMeSMARTInterfaceID), $0) ?? KERN_NOT_FOUND
            }
        }

        guard result == kIOReturnSuccess else { return nil }
        defer {
            if smartInterface != nil {
                _ = smartInterface?.pointee?.pointee.Release(smartInterface)
            }
        }

        guard let smart = smartInterface?.pointee else { return nil }
        var smartData: nvme_smart_log = nvme_smart_log()
        guard smart.pointee.SMARTReadData(smartInterface, &smartData) == kIOReturnSuccess else { return nil }

        let kelvin = Int(smartData.temperature.0) | (Int(smartData.temperature.1) << 8)
        let bytesPerDataUnit: Int64 = 512 * 1000
        let (totalRead, readOverflow) = self.extractUInt128(smartData.data_units_read).multipliedReportingOverflow(by: bytesPerDataUnit)
        let (totalWritten, writtenOverflow) = self.extractUInt128(smartData.data_units_written).multipliedReportingOverflow(by: bytesPerDataUnit)

        let powerCycles = withUnsafeBytes(of: smartData.power_cycles) { $0.load(as: UInt32.self) }
        let powerOnHours = withUnsafeBytes(of: smartData.power_on_hours) { $0.load(as: UInt32.self) }
        let unsafeShutdowns = withUnsafeBytes(of: smartData.unsafe_shutdowns) { $0.load(as: UInt32.self) }
        let mediaErrors = withUnsafeBytes(of: smartData.media_errors) { $0.load(as: UInt32.self) }

        return smart_t(
            temperature: kelvin == 0 ? nil : kelvin - 273,
            life: max(0, 100 - Int(smartData.percent_used)),
            totalRead: readOverflow ? Int64.max : totalRead,
            totalWritten: writtenOverflow ? Int64.max : totalWritten,
            powerCycles: Int(powerCycles),
            powerOnHours: Int(powerOnHours),
            criticalWarning: Int(smartData.critical_warning),
            availableSpare: Int(smartData.avail_spare),
            spareThreshold: Int(smartData.spare_thresh),
            unsafeShutdowns: Int(unsafeShutdowns),
            mediaErrors: Int64(mediaErrors)
        )
    }

    private func getATASMART(for disk: io_object_t) -> smart_t? {
        guard let raw = IORegistryEntryCreateCFProperty(disk, "SMART Capable" as CFString, kCFAllocatorDefault, 0),
              let val = raw.takeRetainedValue() as? Bool, val else {
            return nil
        }

        var pluginInterface: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var smartInterface: UnsafeMutablePointer<UnsafeMutablePointer<IOATASMARTInterface>?>?
        var score: Int32 = 0

        var result = IOCreatePlugInInterfaceForService(disk, kIOATASMARTUserClientTypeID, kIOCFPlugInInterfaceID, &pluginInterface, &score)
        guard result == kIOReturnSuccess else { return nil }
        defer {
            if pluginInterface != nil {
                IODestroyPlugInInterface(pluginInterface)
            }
        }

        result = withUnsafeMutablePointer(to: &smartInterface) {
            $0.withMemoryRebound(to: Optional<LPVOID>.self, capacity: 1) {
                pluginInterface?.pointee?.pointee.QueryInterface(pluginInterface, CFUUIDGetUUIDBytes(kIOATASMARTInterfaceID), $0) ?? KERN_NOT_FOUND
            }
        }

        guard result == kIOReturnSuccess else { return nil }
        defer {
            if smartInterface != nil {
                _ = smartInterface?.pointee?.pointee.Release(smartInterface)
            }
        }

        guard let smart = smartInterface?.pointee else { return nil }

        var smartData = ATASMARTData()
        // Only query drives that already expose SMART readings.
        guard smart.pointee.SMARTReadData(smartInterface, &smartData) == kIOReturnSuccess else { return nil }

        var attributes: [Int: (current: Int, raw: [UInt8])] = [:]
        withUnsafeBytes(of: &smartData) { buffer in
            for i in 0..<30 {
                let offset = 2 + i * 12
                let id = Int(buffer[offset])
                if id == 0 { continue }
                let current = Int(buffer[offset + 3])
                var rawBytes: [UInt8] = []
                for j in 0..<6 {
                    rawBytes.append(buffer[offset + 5 + j])
                }
                attributes[id] = (current, rawBytes)
            }
        }

        let pageCount = 8
        let logSize = 512 * pageCount
        var logBuffer = [UInt8](repeating: 0, count: logSize)
        let logResult = logBuffer.withUnsafeMutableBytes {
            smart.pointee.SMARTReadLogAtAddress(smartInterface, 0x04, $0.baseAddress, UInt32(logSize))
        }
        return Self.decodeATA(attributes, logBuffer: logResult == kIOReturnSuccess ? logBuffer : [])
    }

    // ATA attributes are optional and vendor-specific. A missing field must not
    // be replaced by a plausible zero or a previous disk's cumulative counter.
    static func decodeATA(_ attributes: [Int: (current: Int, raw: [UInt8])], logBuffer: [UInt8]) -> smart_t {
        func rawValue(_ id: Int, bytes count: Int = 6) -> UInt64? {
            guard let attribute = attributes[id], !attribute.raw.isEmpty else { return nil }
            var value: UInt64 = 0
            for i in 0..<min(count, attribute.raw.count) {
                value |= UInt64(attribute.raw[i]) << (8 * i)
            }
            return value
        }

        let temperature = (rawValue(194, bytes: 1) ?? rawValue(190, bytes: 1)).map(Int.init)
        var life = [231, 202, 177, 173, 169, 233].compactMap { attributes[$0]?.current }.first { (0...100).contains($0) }
        let bytesPerLBA: Int64 = 512
        var deviceRead: Int64?
        var deviceWritten: Int64?
        if !logBuffer.isEmpty {
            func deviceStatistic(page: Int, offset: Int) -> UInt64? {
                let base = page * 512 + offset
                guard base + 8 <= logBuffer.count else { return nil }
                var value: UInt64 = 0
                for i in 0..<8 {
                    value |= UInt64(logBuffer[base + i]) << (8 * i)
                }
                guard (value & (UInt64(1) << 63)) != 0, (value & (UInt64(1) << 62)) != 0 else { return nil }
                return value & 0x0000_FFFF_FFFF_FFFF
            }

            if let written = deviceStatistic(page: 1, offset: 0x18) {
                let (bytes, overflow) = Int64(written).multipliedReportingOverflow(by: bytesPerLBA)
                if !overflow {
                    deviceWritten = bytes
                }
            }
            if let read = deviceStatistic(page: 1, offset: 0x28) {
                let (bytes, overflow) = Int64(read).multipliedReportingOverflow(by: bytesPerLBA)
                if !overflow {
                    deviceRead = bytes
                }
            }
            if let used = deviceStatistic(page: 7, offset: 0x08) {
                life = max(0, 100 - Int(used & 0xFF))
            }
        }

        let totalRead = deviceRead ?? rawValue(242).map { Int64($0) * bytesPerLBA }
        let totalWritten = deviceWritten ?? rawValue(241).map { Int64($0) * bytesPerLBA }

        let errorCounts = [rawValue(5), rawValue(197), rawValue(198)].compactMap({ $0 })

        return smart_t(
            temperature: temperature,
            life: life,
            totalRead: totalRead,
            totalWritten: totalWritten,
            powerCycles: rawValue(12, bytes: 4).map(Int.init),
            powerOnHours: rawValue(9, bytes: 4).map(Int.init),
            unsafeShutdowns: rawValue(174, bytes: 4).map({ Int($0) }),
            mediaErrors: errorCounts.isEmpty ? nil : Int64(errorCounts.reduce(0, +))
        )
    }

    private func extractUInt128(_ tuple: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)) -> Int64 {
        let byteArray: [UInt8] = [
            tuple.0, tuple.1, tuple.2, tuple.3, tuple.4, tuple.5, tuple.6, tuple.7,
            tuple.8, tuple.9, tuple.10, tuple.11, tuple.12, tuple.13, tuple.14, tuple.15
        ]

        let uint64Value = byteArray.prefix(8).withUnsafeBytes { $0.load(as: UInt64.self) }
        let hasHigherBytes = byteArray.suffix(8).contains(where: { $0 != 0 })

        if hasHigherBytes || uint64Value > UInt64(Int64.max) {
            return Int64.max
        }

        return Int64(uint64Value)
    }
}
