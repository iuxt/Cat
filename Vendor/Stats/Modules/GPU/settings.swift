//
//  settings.swift
//  GPU
//
//  Created by Serhiy Mytrovtsiy on 17/08/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import SwiftUI

@Observable final class Settings: Settings_v {
    private let preferences: MonitorPreferences
    private static let defaultText = "$usage - $fps"
    private let device: Binding<String>
    private let showType: Binding<Bool>
    private let textTemplate: Binding<String>

    var selectedGPU: String { device.wrappedValue }
    var showTypeValue: Bool { showType.wrappedValue }
    var textValue: String {
        let text = textTemplate.wrappedValue
        return text.isEmpty ? Self.defaultText : text
    }

    var selectedGPUHandler: () -> Void = {}
    var callback: () -> Void = {}
    var callbackWhenUpdateNumberOfProcesses: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }
    var setTopInterval: (Int) -> Void = { _ in }

    private struct Device: Equatable, Identifiable {
        let id: String
        let name: String
    }
    private var devices: [Device] = []

    init(_ module: ModuleType) {
        preferences = MonitorPreferences(module)
        device = preferences.string("gpu", default: "automatic")
        showType = preferences.bool("showType")
        textTemplate = preferences.string("textWidgetValue", default: Self.defaultText)
    }

    func setList(_ gpus: [GPU_Info]) {
        let items = gpus.map { Device(id: $0.id, name: $0.model) }
        if devices != items { devices = items }
    }

    private func displayName(_ device: Device) -> String {
        let matches = devices.filter { $0.name == device.name }
        guard matches.count > 1, let index = matches.firstIndex(of: device) else { return device.name }
        return "\(device.name) #\(index + 1)"
    }

    func moduleSettings(for type: widget_t) -> AnyView {
        #if arch(arm64)
        let footer = localizedString("ANE utilization is estimated from power. FPS counts display swaps across all displays.")
        #else
        let footer: String? = nil
        #endif
        return AnyView(VStack(spacing: 21) {
            MonitorSection("Data collection", footer: footer) {
                MonitorRow("GPU to show") {
                    Picker(localizedString("GPU to show"), selection: Binding(
                        get: { self.devices.contains { $0.id == self.selectedGPU } ? self.selectedGPU : "automatic" },
                        set: { id in
                            self.device.wrappedValue = id
                            self.selectedGPUHandler()
                        }
                    )) {
                        Text(localizedString("Automatic")).tag("automatic")
                        if !devices.isEmpty { Divider() }
                        ForEach(devices) { device in
                            Text(verbatim: self.displayName(device)).tag(device.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 245, alignment: .trailing)
                }
                MonitorPicker("Update interval", items: ReaderUpdateIntervals,
                              selection: preferences.int("updateInterval", default: 1, onChange: setInterval))
                #if arch(x86_64)
                if type == .mini {
                    MonitorToggle("Show GPU type", isOn: preferences.bool("showType") { _ in self.callback() })
                }
                #endif
            }
            #if arch(arm64)
            preferences.processes(
                summary: "The popup lists the %0 processes using the most GPU time.",
                interval: setTopInterval,
                countChanged: callbackWhenUpdateNumberOfProcesses
            )
            #endif
        })
    }

    func widgetSettings(for type: widget_t) -> AnyView? {
        guard type == .text else { return nil }
        return AnyView(MonitorSection("Text widget", footer: "$usage   $render   $tiler   $ane   $memory   $fps") {
            MonitorRow("Text widget value") {
                TextField(Self.defaultText, text: preferences.string("textWidgetValue", default: Self.defaultText) { _ in
                    self.callback()
                })
                .accessibilityLabel(localizedString("Text widget value"))
                .frame(width: 216)
            }
        })
    }
}
