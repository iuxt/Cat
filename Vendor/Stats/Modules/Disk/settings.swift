//
//  settings.swift
//  Disk
//
//  Created by Serhiy Mytrovtsiy on 12/05/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import SwiftUI

@Observable final class Settings: Settings_v {
    private struct Device: Equatable, Identifiable {
        let id: String
        let name: String
    }

    private let preferences: MonitorPreferences
    private let popup: MonitorPreferences
    private var selectedDiskID: String?
    private var devices: [Device] = []

    var selectedDiskHandler: (String) -> Void = { _ in }
    var callback: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }
    var setSMARTInterval: (Int) -> Void = { _ in }
    var callbackWhenUpdateNumberOfProcesses: () -> Void = {}

    init(_ module: ModuleType) {
        preferences = MonitorPreferences(module)
        popup = MonitorPreferences(module, popup: true)
    }

    func setList(_ list: Disks, mainDiskID: String?) {
        let items = list.array.map { Device(id: $0.uuid, name: $0.mediaName) }
        if selectedDiskID != mainDiskID { selectedDiskID = mainDiskID }
        if devices != items { devices = items }
    }

    func moduleSettings(for type: widget_t) -> AnyView {
        let smart = preferences.bool("SMART", default: true) { _ in self.callback() }
        return AnyView(VStack(spacing: 21) {
            MonitorSection("Disk monitoring") {
                MonitorRow("Disk to monitor") {
                    Picker(localizedString("Disk to monitor"), selection: Binding(
                        get: { self.selectedDiskID },
                        set: { id in
                            guard let id else { return }
                            self.selectedDiskID = id
                            self.selectedDiskHandler(id)
                        }
                    )) {
                        if selectedDiskID == nil {
                            Text(localizedString("Unavailable")).tag(String?.none)
                        }
                        ForEach(devices) { device in
                            Text(verbatim: device.name).tag(Optional(device.id))
                        }
                    }
                    .labelsHidden()
                    .disabled(devices.isEmpty)
                    .frame(maxWidth: 245, alignment: .trailing)
                }
                MonitorToggle("Show removable disks", isOn: preferences.bool("removable") { _ in self.callback() })
                MonitorPicker("Capacity update interval", items: ReaderUpdateIntervals,
                              selection: preferences.int("updateInterval", default: 1, onChange: setInterval))
            }
            MonitorSection("Top processes") {
                preferences.processCount(preferences.int("processes", default: 5) { _ in self.callbackWhenUpdateNumberOfProcesses() })
            }
            MonitorSection("Disk health") {
                MonitorToggle("Read SMART data", isOn: smart)
                if smart.wrappedValue {
                    MonitorPicker("Update interval", items: ReaderUpdateIntervals,
                                  selection: preferences.int("updateSMARTInterval", default: 30, onChange: setSMARTInterval))
                    MonitorToggle("ATA SMART", isOn: preferences.bool("ATASMART") { _ in self.callback() })
                }
            }
        })
    }

    func popupSettings() -> AnyView? {
        AnyView(VStack(spacing: 21) {
            MonitorSection("Chart history settings") {
                MonitorPicker("Chart history", items: LineChartHistory, selection: popup.int("chartHistory", default: 180))
                MonitorToggle("Swap reads and writes", isOn: popup.bool("reverseOrder"))
            }
            MonitorSection("Colors") {
                popup.color("Used space", "mainColor", .secondBlue, items: SColor.allColors.filter { $0 != .monochrome })
                popup.color("Write color", "writeColor", .secondRed)
                popup.color("Read color", "readColor", .secondBlue)
            }
            if !devices.isEmpty {
                MonitorSection("Disks to show") {
                    ForEach(devices) { device in
                        MonitorToggle(device.name, isOn: self.popup.bool("\(device.id)_popup", default: true))
                    }
                }
            }
        })
    }
}
