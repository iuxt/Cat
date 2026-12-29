//
//  main.swift
//  Disk
//
//  Created by Serhiy Mytrovtsiy on 07/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import Kit

public struct stats: Codable {
    // A first counter supplies a total, but a rate needs two valid samples.
    var read: Int64?
    var write: Int64?
    var readBytes: Int64?
    var writeBytes: Int64?
}

public struct smart_t: Codable {
    var temperature: Int? = nil
    var life: Int? = nil
    var totalRead: Int64? = nil
    var totalWritten: Int64? = nil
    var powerCycles: Int? = nil
    var powerOnHours: Int? = nil
    var criticalWarning: Int? = nil
    var availableSpare: Int? = nil
    var spareThreshold: Int? = nil
    var unsafeShutdowns: Int? = nil
    var mediaErrors: Int64? = nil
}

internal func smartCriticalWarnings(_ value: Int) -> [String] {
    var list: [String] = []
    if value & 0x01 != 0 { list.append(localizedString("Spare below threshold")) }
    if value & 0x02 != 0 { list.append(localizedString("Temperature out of range")) }
    if value & 0x04 != 0 { list.append(localizedString("Reliability degraded")) }
    if value & 0x08 != 0 { list.append(localizedString("Read-only mode")) }
    if value & 0x10 != 0 { list.append(localizedString("Backup failed")) }
    return list
}

public struct drive: Codable {
    var uuid: String = ""
    var mediaName: String = ""
    var BSDName: String = ""

    var root: Bool = false
    var removable: Bool = false

    var model: String = ""
    var path: URL?
    var connectionType: String = ""
    var fileSystem: String = ""
    var writable: Bool = true
    var encrypted: Bool = false

    var size: Int64 = 1
    var free: Int64 = 0

    var activity: stats = stats()
    var smart: smart_t? = nil

    public var percentage: Double {
        let total = self.size
        let free = self.free
        var usedSpace = total - free
        if usedSpace < 0 {
            usedSpace = 0
        }
        if total == 0 {
            return 0
        }
        return Double(usedSpace) / Double(total)
    }

    public var popupState: Bool {
        Store.shared.bool(key: "Disk_\(self.uuid)_popup", defaultValue: true)
    }

}

public class Disks: Codable {
    private var queue: DispatchQueue = DispatchQueue(label: "eu.exelban.Stats.Disk.SynchronizedArray")
    private var _array: [drive] = []
    public var array: [drive] {
        get { self.queue.sync { self._array } }
        set { self.queue.sync { self._array = newValue } }
    }

    enum CodingKeys: String, CodingKey {
        case array
    }

    required public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.array = try container.decode(Array<drive>.self, forKey: CodingKeys.array)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.array, forKey: .array)
    }

    init(_ array: [drive] = []) {
        self._array = array
    }

    public var count: Int {
        self.queue.sync { self._array.count }
    }

    public func first(where predicate: (drive) -> Bool) -> drive? {
        return self.array.first(where: predicate)
    }

    public func index(where predicate: (drive) -> Bool) -> Int? {
        return self.array.firstIndex(where: predicate)
    }

    public func map<ElementOfResult>(_ transform: (drive) -> ElementOfResult?) -> [ElementOfResult] {
        return self.array.compactMap(transform)
    }

    public func filter(where isIncluded: (drive) -> Bool) -> [drive] {
        return self.array.filter(isIncluded)
    }

    public func reversed() -> [drive] {
        return self.array.reversed()
    }

    func forEach(_ body: (drive) -> Void) {
        self.array.forEach(body)
    }

    public func append( _ element: drive) {
        if !self.array.contains(where: {$0.BSDName == element.BSDName}) {
            self.array.append(element)
        }
    }

    public func remove(at index: Int) {
        self.array.remove(at: index)
    }

    public func sort() {
        self.array.sort{ $1.removable }
    }

    func updateFreeSize(_ idx: Int, newValue: Int64) {
        self.array[idx].free = newValue
    }

    func updateSMARTData(_ idx: Int, smart: smart_t?) {
        self.array[idx].smart = smart
    }

}

public struct Disk_process: Process_p, Codable {
    public var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(ModuleType.disk.stringValue)_base", defaultValue: "byte")) ?? .byte
    }
    public var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(ModuleType.disk.stringValue)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }

    public var pid: Int
    public var name: String
    public var startTime: UInt64?

    var read: Int
    var write: Int

    init(pid: Int, name: String, read: Int, write: Int, startTime: UInt64) {
        self.startTime = startTime
        self.pid = pid
        self.name = name
        self.read = read
        self.write = write
    }
}

// Capacity determines the displayed drive. Activity may arrive first or omit
// that drive, and must never silently select another one.
struct DiskSelection {
    var preferredID: String
    let legacyName: String
    private(set) var mainDiskID: String?

    mutating func resolve(_ capacity: Disks) -> drive? {
        if preferredID.isEmpty, !legacyName.isEmpty,
           let migrated = capacity.first(where: { $0.mediaName == legacyName }) {
            preferredID = migrated.uuid
        }
        let preferred = preferredID.isEmpty ? nil : capacity.first { $0.uuid == preferredID }
        let current = preferred ?? capacity.first { $0.root }
        mainDiskID = current?.uuid
        return current
    }

    func activity(in readings: Disks) -> stats {
        readings.first { $0.uuid == mainDiskID }?.activity ?? stats()
    }
}

public class Disk: Module {
    private let previewView = Preview(.disk)
    private let popupView: Popup = Popup(.disk)
    private let settingsView: Settings = Settings(.disk)

    private var capacityReader: CapacityReader?
    private var activityReader: ActivityReader?
    private var processReader: ProcessReader?
    private var smartReader: SMARTReader?

    private var selection = DiskSelection(
        preferredID: Store.shared.string(key: "Disk_diskUUID", defaultValue: ""),
        legacyName: Store.shared.string(key: "Disk_disk", defaultValue: "")
    )

    public init() {
        super.init(
            moduleType: .disk,
            popup: self.popupView,
            settings: self.settingsView, preview: self.previewView
        )
        guard self.available else { return }

        self.capacityReader = CapacityReader(.disk) { [weak self] value in
            if let value {
                self?.capacityCallback(value)
            }
        }
        self.activityReader = ActivityReader(.disk) { [weak self] value in
            if let value {
                self?.activityCallback(value)
            }
        }
        self.processReader = ProcessReader(.disk, popup: true) { [weak self] value in
            if let list = value {
                self?.popupView.processCallback(list)
                self?.previewView.processCallback(list)
            }
        }
        self.smartReader = SMARTReader(.disk) { [weak self] value in
            if let value {
                self?.SMARTCallback(value)
            }
        }

        self.settingsView.selectedDiskHandler = { [weak self] id in
            self?.selection.preferredID = id
            Store.shared.set(key: "Disk_diskUUID", value: id)
            self?.capacityReader?.refresh()
        }
        self.settingsView.callback = { [weak self] in
            self?.capacityReader?.refresh()
            if Store.shared.bool(key: "Disk_SMART", defaultValue: true) {
                self?.smartReader?.refresh()
            } else {
                self?.SMARTCallback(Disks())
            }
        }
        self.settingsView.setInterval = { [weak self] value in
            self?.capacityReader?.setInterval(value)
        }
        self.settingsView.setSMARTInterval = { [weak self] value in
            self?.smartReader?.setInterval(value)
        }
        self.settingsView.callbackWhenUpdateNumberOfProcesses = { [weak self] in
            self?.popupView.numberOfProcessesUpdated()
            self?.previewView.numberOfProcessesUpdated()
            self?.processReader?.refresh()
        }

        menuBar.onWidgetChange = { [weak self] in
            guard let self, self.enabled else { return }
            self.updateCapacityWidgets()
            self.updateSpeed()
        }
        self.setReaders([self.capacityReader, self.activityReader, self.processReader, self.smartReader])
    }

    private func capacityCallback(_ value: Disks) {
        guard self.enabled else { return }

        let previousDisk = self.selection.mainDiskID
        let previousID = self.selection.preferredID
        let mainDisk = self.selection.resolve(value)
        if previousID != self.selection.preferredID {
            Store.shared.set(key: "Disk_diskUUID", value: self.selection.preferredID)
        }
        self.popupView.capacityCallback(value, mainDiskID: mainDisk?.uuid)
        self.previewView.capacityCallback(value, main: mainDisk)
        self.settingsView.setList(value, mainDiskID: mainDisk?.uuid)
        if previousDisk != mainDisk?.uuid {
            for widget in menuBar.widgets { (widget.item as? NetworkChart)?.clear() }
            updateSpeed()
        }
        updateCapacityWidgets()
    }

    private func updateCapacityWidgets() {
        let usage = previewView.main.flatMap { disk in
            disk.size > 0 && disk.free >= 0 ? disk.percentage : nil
        }
        for widget in menuBar.displayedWidgets {
            switch widget.item {
            case let mini as Mini: mini.setValue(usage)
            case let chart as BarChart: chart.setValue(usage.map { [[ColorValue($0)]] } ?? [])
            case let chart as RingChart:
                chart.setValue(usage.map { [ColorValue($0, color: previewView.summaryColor("mainColor", .secondBlue))] } ?? [])
            default: break
            }
        }
    }

    private func updateSpeed() {
        let activity = previewView.latestActivity
        for widget in menuBar.displayedWidgets {
            (widget.item as? SpeedWidget)?.setValue(input: activity.read, output: activity.write)
        }
    }

    private func activityCallback(_ value: Disks) {
        guard self.enabled else { return }

        self.popupView.activityCallback(value)
        let activity = self.selection.activity(in: value)
        self.previewView.activityCallback(activity)
        updateSpeed()

        for widget in self.menuBar.widgets {
            (widget.item as? NetworkChart)?.setValue(upload: activity.write.map(Double.init), download: activity.read.map(Double.init))
        }
    }

    private func SMARTCallback(_ value: Disks) {
        guard self.enabled else { return }

        // A read already in flight can complete after the user turns SMART off.
        let current = Store.shared.bool(key: "Disk_SMART", defaultValue: true) ? value : Disks()
        self.popupView.smartCallback(current)
        self.previewView.smartCallback(current)
    }
}
