//
//  Settings.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 18/04/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import SwiftUI

final class Settings: Settings_v {
    private let preferences: MonitorPreferences
    private let popup: MonitorPreferences
    var callbackWhenUpdateNumberOfProcesses: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }
    var setTopInterval: (Int) -> Void = { _ in }

    let bars = CPUBarDisplay(cores: SystemKit.shared.device.info.cpu?.cores ?? [])
    var updateWidgets: () -> Void = {}

    private var modes: [CPUBarMode] {
        CPUBarMode.allCases.filter { $0 != .clusters || bars.availableGroups.count > 1 }
    }

    private var modeSelection: Binding<String> {
        preferences.string("bar_chart_mode", default: CPUBarMode.cores.rawValue) { _ in self.updateWidgets() }
    }

    var mode: CPUBarMode {
        let selected = modeSelection.wrappedValue
        return modes.first { $0.rawValue == selected } ?? .cores
    }

    private var colorByType: Binding<Bool> {
        preferences.bool("bar_chart_colorByType", default: true) { _ in self.updateWidgets() }
    }

    var coreColors: [coreType: Color] {
        guard colorByType.wrappedValue else { return [:] }
        return Dictionary(uniqueKeysWithValues: bars.availableGroups.map { type, _, key, fallback in
            let value = Store.shared.string(key: "CPU_" + key, defaultValue: fallback.key)
            return (type, SColor.fromString(value, defaultValue: fallback).color)
        })
    }

    init(_ module: ModuleType) {
        preferences = MonitorPreferences(module)
        popup = MonitorPreferences(module, popup: true)
    }

    func moduleSettings(for type: widget_t) -> AnyView {
        AnyView(VStack(spacing: 21) {
            MonitorSection("Data collection") {
                MonitorPicker("CPU usage update interval", items: ReaderUpdateIntervals,
                              selection: preferences.int("updateInterval", default: 1, onChange: setInterval))
            }
            preferences.processes(
                summary: "The popup shows up to %0 processes with the highest CPU use. macOS may restrict access to some system processes.",
                interval: setTopInterval,
                countChanged: callbackWhenUpdateNumberOfProcesses
            )
        })
    }

    func widgetSettings(for type: widget_t) -> AnyView? {
        guard type == .barChart else { return nil }
        let selection = Binding(get: { self.mode.rawValue }, set: { self.modeSelection.wrappedValue = $0 })
        let groups = bars.availableGroups
        return AnyView(MonitorSection("Bar chart contents") {
            MonitorPicker("Display mode", items: modes.map { KeyValue_t(key: $0.rawValue, value: $0.title) },
                          selection: selection)
            if (mode == .cores || mode == .clusters) && !groups.isEmpty {
                MonitorToggle("Color by core type", isOn: colorByType)
                if colorByType.wrappedValue {
                    let colors = coreColors
                    HStack(spacing: 12) {
                        ForEach(groups, id: \.type) { group in
                            HStack(spacing: 5) {
                                Circle().fill(colors[group.type] ?? .accentColor).frame(width: 7, height: 7)
                                Text(localizedString(group.name) + " × \(self.bars.types.values.filter { $0 == group.type }.count)")
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.vertical, 9)
                }
            }
        })
    }

    func popupSettings() -> AnyView? {
        AnyView(VStack(spacing: 21) {
            popup.lineChartSettings()
            MonitorSection("Colors") {
                popup.color("System color", "systemColor", .secondRed)
                popup.color("User color", "userColor", .secondBlue)
                popup.color("Idle color", "idleColor", .lightGray)
            }
            MonitorSection("Core colors") {
                popup.color("Efficiency cores color", "eCoresColor", .teal)
                popup.color("Performance cores color", "pCoresColor", .indigo)
                popup.color("Super cores color", "sCoresColor", .orange)
            }
        })
    }
}
