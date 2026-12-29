//
//  settings.swift
//  Memory
//
//  Created by Serhiy Mytrovtsiy on 11/07/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import SwiftUI

final class Settings: Settings_v {
    private let preferences: MonitorPreferences
    private let popup: MonitorPreferences
    var callback: () -> Void = {}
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
                MonitorPicker("Memory usage update interval", items: ReaderUpdateIntervals,
                              selection: preferences.int("updateInterval", default: 1, onChange: setInterval))
            }
            preferences.processes(
                summary: "The popup shows up to %0 processes with the highest memory use. macOS may restrict access to some system processes.",
                interval: setTopInterval,
                countChanged: callbackWhenUpdateNumberOfProcesses,
                combine: preferences.bool("combinedProcesses") { _ in self.callback() }
            )
        })
    }

    var updateWidgets: () -> Void = {}
    private var splitSelection: Binding<Bool> {
        preferences.bool("bar_chart_split") { _ in self.updateWidgets() }
    }
    var splitBars: Bool { splitSelection.wrappedValue }

    func widgetSettings(for type: widget_t) -> AnyView? {
        guard type == .barChart else { return nil }
        return AnyView(MonitorSection("Bar chart contents") {
            MonitorToggle("Split the value (App/Wired/Compressed)", isOn: splitSelection)
        })
    }

    func popupSettings() -> AnyView? {
        AnyView(VStack(spacing: 21) {
            popup.lineChartSettings()
            MonitorSection("Colors") {
                popup.color("App color", "appColor", .secondBlue)
                popup.color("Wired color", "wiredColor", .secondOrange)
                popup.color("Compressed color", "compressedColor", .pink)
                popup.color("Free color", "freeColor", .lightGray)
            }
        })
    }
}
