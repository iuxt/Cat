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

/// Periodic connectivity checks must only see committed input.
struct ConnectivityHostDraft {
    private var committed: String
    var value: String

    init(_ value: String) {
        self.committed = value
        self.value = value
    }

    mutating func cancel() { value = committed }

    mutating func commit() -> String? {
        guard value != committed else { return nil }
        committed = value
        return value
    }
}

private struct ConnectivityHostField: View {
    @State private var draft: ConnectivityHostDraft
    @FocusState private var focused: Bool
    let onCommit: (String) -> Void

    init(value: String, onCommit: @escaping (String) -> Void) {
        _draft = State(initialValue: ConnectivityHostDraft(value))
        self.onCommit = onCommit
    }

    var body: some View {
        TextField(localizedString("Leave empty to disable the check"), text: $draft.value)
            .accessibilityLabel(localizedString("Check address"))
            .frame(width: 250)
            .focused($focused)
            .onSubmit(commit)
            .onChange(of: focused) { _, focused in if !focused { commit() } }
            .onExitCommand {
                draft.cancel()
                focused = false
            }
    }

    private func commit() {
        if let value = draft.commit() { onCommit(value) }
    }
}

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
    private var publicIPState = false
    private var connectivityEnabled = false

    var publicIPChanged: ((Bool) -> Void)?
    var connectivityChanged: ((Bool) -> Void)?
    var callback: () -> Void = {}
    var callbackWhenUpdateNumberOfProcesses: () -> Void = {}
    var connectivityHostCallback: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }
    var publicIPRefreshIntervalCallback: () -> Void = {}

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

    func setNetworkOptions(publicIP: Bool, connectivity: Bool) {
        publicIPState = publicIP
        connectivityEnabled = connectivity
    }

    // The host confirms independent opt-ins through setNetworkOptions. A request
    // without a host callback must leave the corresponding check disabled.
    var publicIPBinding: Binding<Bool> {
        Binding(get: { self.publicIPState }, set: { self.publicIPChanged?($0) })
    }

    var connectivityBinding: Binding<Bool> {
        Binding(get: { self.connectivityEnabled }, set: { self.connectivityChanged?($0) })
    }

    func moduleSettings(for type: widget_t) -> AnyView {
        let threshold = preferences.bool("widgetActivationThresholdState")
        return AnyView(VStack(spacing: 21) {
            trafficSettings
            networkAccess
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
                    .frame(maxWidth: 245)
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

    @MainActor private var networkAccess: some View {
        let mode = preferences.string("connectivityMode", default: "http") { _ in self.connectivityHostCallback() }
        let isHTTP = mode.wrappedValue != "icmp"
        let host = preferences.string(isHTTP ? "HTTPHost" : "ICMPHost",
                                      default: isHTTP ? "https://captive.apple.com" : "1.1.1.1") { _ in
            self.connectivityHostCallback()
        }
        return MonitorSection("Network Access") {
            MonitorToggle("Look up public IP address", detail: "Uses ip.mac-stats.com.", isOn: publicIPBinding)
            if publicIPState {
                MonitorPicker("Auto-refresh public IP address", items: PublicIPAddressRefreshIntervals,
                              selection: preferences.string("publicIPRefreshInterval", default: "never") { _ in
                    self.publicIPRefreshIntervalCallback()
                })
            }
            MonitorToggle("Check Internet connectivity", detail: "Contacts captive.apple.com every second by default.",
                          isOn: connectivityBinding)
            if connectivityEnabled {
                MonitorPicker("Check method", items: [
                    KeyValue_t(key: "icmp", value: "ICMP"), KeyValue_t(key: "http", value: "HTTP")
                ], selection: mode)
                MonitorRow("Check address") {
                    Link(destination: URL(string: "https://en.wikipedia.org/wiki/Internet_Control_Message_Protocol")!) {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("ICMP")
                    ConnectivityHostField(value: host.wrappedValue) { host.wrappedValue = $0 }
                        .id(mode.wrappedValue)
                }
                MonitorPicker("Check interval", items: ReaderUpdateIntervals,
                              selection: preferences.int("updateICMPInterval", default: 1, onChange: setInterval))
            }
        }
    }

    func popupSettings() -> AnyView? {
        let scale = popup.string("chartScale", default: Scale.none.key)
        let emoji = popup.bool("emojiCC", default: true)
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
            MonitorSection("Address display") {
                MonitorToggle("Public IP", isOn: publicIPBinding)
                MonitorToggle("Show country code instead of emoji", isOn: Binding(
                    get: { !emoji.wrappedValue }, set: { emoji.wrappedValue = !$0 }
                ))
            }
        })
    }
}
