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
