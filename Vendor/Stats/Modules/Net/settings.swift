//
//  settings.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 06/07/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Kit
import SwiftUI
import SystemConfiguration

private struct SizeInput: View {
    let title: String
    @Binding var amount: Int
    @Binding var unit: String

    var body: some View {
        HStack(spacing: 4) {
            TextField(localizedString(title), value: Binding(
                get: { amount }, set: { amount = min(1024, max(1, $0)) }
            ), format: .number.grouping(.never))
            .frame(width: 54)
            Stepper(localizedString(title), value: $amount, in: 1...1024).labelsHidden()
            Picker(localizedString(title), selection: $unit) {
                ForEach(SizeUnit.allCases, id: \.key) { size in
                    Text(localizedString(size.value)).tag(size.key)
                }
            }
            .labelsHidden().fixedSize()
        }
    }
}

@Observable final class Settings: Settings_v {
    private let preferences: MonitorPreferences
    private let popup: MonitorPreferences
    private let title: String
    private let interfaces: [Network_interface]

    var callback: () -> Void = {}
    var callbackWhenUpdateNumberOfProcesses: () -> Void = {}

    private var vpnConnection: Bool {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scopes = settings["__SCOPED__"] as? [String: Any] else { return false }
        return scopes.keys.contains { $0.contains("tap") || $0.contains("tun") || $0.contains("ppp") || $0.contains("ipsec") }
    }

    init(_ module: ModuleType) {
        title = module.stringValue
        preferences = MonitorPreferences(module)
        popup = MonitorPreferences(module, popup: true)
        interfaces = (SCNetworkInterfaceCopyAll() as NSArray).compactMap { item in
            let interface = item as! SCNetworkInterface
            guard let id = SCNetworkInterfaceGetBSDName(interface),
                  let name = SCNetworkInterfaceGetLocalizedDisplayName(interface) else { return nil }
            return Network_interface(displayName: name as String, BSDName: id as String)
        }
    }

    func moduleSettings(for type: widget_t) -> AnyView {
        let threshold = preferences.bool("widgetActivationThresholdState")
        return AnyView(VStack(spacing: 21) {
            trafficSettings
            MonitorSection("Top processes") {
                preferences.processCount(preferences.int("processes", default: 8) { _ in self.callbackWhenUpdateNumberOfProcesses() })
            }
            MonitorSection("Widget visibility") {
                MonitorRow("Widget activation threshold") {
                    SizeInput(title: "Widget activation threshold",
                              amount: preferences.int("widgetActivationThreshold", default: 0),
                              unit: preferences.string("widgetActivationThresholdSize", default: SizeUnit.MB.key))
                        .disabled(!threshold.wrappedValue)
                    Toggle(localizedString("Widget activation threshold"), isOn: threshold)
                        .labelsHidden().toggleStyle(.switch)
                }
            }
        })
    }

    @MainActor private var trafficSettings: some View {
        let reader = preferences.string("reader", default: "interface") { _ in
            NotificationCenter.default.post(name: .resetTotalNetworkUsage, object: nil)
        }
        let interface = preferences.string("interface", default: "") { id in
            if id.isEmpty { Store.shared.remove("\(self.title)_interface") }
            self.callback()
        }
        return MonitorSection("Network traffic") {
            MonitorPicker("Traffic source", items: NetworkReaders, selection: reader)
            if reader.wrappedValue == "interface" {
                MonitorRow("Network interface") {
                    Picker(localizedString("Network interface"), selection: interface) {
                        Text(localizedString("Autodetection")).tag("")
                        Divider()
                        ForEach(interfaces, id: \.BSDName) { item in
                            Text("\(item.displayName) (\(item.BSDName))").tag(item.BSDName)
                        }
                        if !interface.wrappedValue.isEmpty && !interfaces.contains(where: { $0.BSDName == interface.wrappedValue }) {
                            Text(interface.wrappedValue).tag(interface.wrappedValue).disabled(true)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 245, alignment: .trailing)
                }
            }
            MonitorPicker("Measurement base", items: SpeedBase, selection: preferences.string("base", default: "byte"))
            MonitorPicker("Speed units", items: NetworkSpeedUnits,
                          selection: preferences.string("speedUnit", default: NetworkSpeedUnitAuto))
            MonitorPicker("Reset data usage", items: AppUpdateIntervals.filter { $0.key != "Silent" },
                          selection: preferences.string("usageReset", default: AppUpdateInterval.never.rawValue) { _ in
                Store.shared.remove("\(self.title)_usageReset_next")
            })
            if vpnConnection {
                MonitorToggle("VPN mode", isOn: preferences.bool("VPNMode"))
            }
        }
    }

    func popupSettings() -> AnyView? {
        let scale = popup.string("chartScale", default: Scale.none.key)
        return AnyView(VStack(spacing: 21) {
            MonitorSection("Chart history settings") {
                MonitorPicker("Chart history", items: LineChartHistory, selection: popup.int("chartHistory", default: 180))
                MonitorPicker("Main chart scaling", items: Scale.allCases, selection: scale)
                if scale.wrappedValue == Scale.fixed.key {
                    MonitorRow("Scale value") {
                        SizeInput(title: "Scale value", amount: popup.int("chartFixedScale", default: 12),
                                  unit: popup.string("chartFixedScaleSize", default: SizeUnit.MB.key))
                    }
                }
                MonitorToggle("Swap upload and download", isOn: popup.bool("reverseOrder"))
            }
            MonitorSection("Colors") {
                popup.color("Color of download", "downloadColor", .secondBlue)
                popup.color("Color of upload", "uploadColor", .secondRed)
            }
        })
    }
}
