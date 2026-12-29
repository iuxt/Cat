//
//  settings.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 06/07/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import SystemConfiguration

/// Keep drafts out of the store that the periodic connectivity checks read.
final class ConnectivityHostField: NSTextField, NSTextFieldDelegate {
    private var committedValue: String
    private let onCommit: (String) -> Void

    init(value: String, onCommit: @escaping (String) -> Void) {
        self.committedValue = value
        self.onCommit = onCommit
        super.init(frame: .zero)
        self.isEditable = true
        self.isSelectable = true
        self.stringValue = value
        self.delegate = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setHost(_ value: String) {
        self.abortEditing()
        self.committedValue = value
        self.stringValue = value
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.userInfo?[NSText.movementUserInfoKey] as? Int == NSTextMovement.cancel.rawValue {
            self.stringValue = self.committedValue
            return
        }
        guard self.committedValue != self.stringValue else { return }
        self.committedValue = self.stringValue
        self.onCommit(self.committedValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
        self.setHost(self.committedValue)
        return true
    }
}

internal class Settings: NSStackView, Settings_v {
    private var numberOfProcesses: Int = 8
    private var readerType: String = "interface"
    private var usageReset: String = AppUpdateInterval.never.rawValue
    private var VPNModeState: Bool = false
    private var widgetActivationThresholdState: Bool = false
    private var widgetActivationThreshold: Int = 0
    private var widgetActivationThresholdSize: SizeUnit = .MB
    private var connectivityICMPHost: String = "1.1.1.1"
    private var connectivityHTTPHost: String = "https://captive.apple.com"
    private var updateConnectivityIntervalValue: Int = 1
    private var connectivityMode: ConnectivityReader.ConnectivityMode = .http
    private var publicIPState = false
    private var connectivityEnabled = false
    private weak var accessSection: PreferencesSection?
    private weak var publicIPSwitch: NSSwitch?
    private weak var connectivitySwitch: NSSwitch?
    var publicIPChanged: ((Bool) -> Void)?
    var connectivityChanged: ((Bool) -> Void)?
    private var publicIPRefreshInterval: String = "never"
    private var baseValue: String = "byte"
    private var speedUnitValue: String = NetworkSpeedUnitAuto
    public var callback: (() -> Void) = {}
    public var callbackWhenUpdateNumberOfProcesses: (() -> Void) = {}
    public var connectivityHostCallback: (() -> Void) = {}
    public var setInterval: ((_ value: Int) -> Void) = {_ in }
    public var publicIPRefreshIntervalCallback: (() -> Void) = {}

    private let title: String
    private weak var section: PreferencesSection?
    private var list: [Network_interface] = []

    private var vpnConnection: Bool {
        if let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any], let scopes = settings["__SCOPED__"] as? [String: Any] {
            return scopes.keys.contains(where: { $0.contains("tap") || $0.contains("tun") || $0.contains("ppp") || $0.contains("ipsec") })
        }
        return false
    }

    private weak var connectivityHostField: ConnectivityHostField?

    public init(_ module: ModuleType) {
        self.title = module.stringValue
        self.numberOfProcesses = Store.shared.int(key: "\(self.title)_processes", defaultValue: self.numberOfProcesses)
        self.readerType = Store.shared.string(key: "\(self.title)_reader", defaultValue: self.readerType)
        self.usageReset = Store.shared.string(key: "\(self.title)_usageReset", defaultValue: self.usageReset)
        self.VPNModeState = Store.shared.bool(key: "\(self.title)_VPNMode", defaultValue: self.VPNModeState)
        self.widgetActivationThresholdState = Store.shared.bool(key: "\(self.title)_widgetActivationThresholdState", defaultValue: self.widgetActivationThresholdState)
        self.widgetActivationThreshold = Store.shared.int(key: "\(self.title)_widgetActivationThreshold", defaultValue: self.widgetActivationThreshold)
        self.widgetActivationThresholdSize = SizeUnit.fromString(Store.shared.string(key: "\(self.title)_widgetActivationThresholdSize", defaultValue: self.widgetActivationThresholdSize.key))
        self.connectivityICMPHost = Store.shared.string(key: "\(self.title)_ICMPHost", defaultValue: self.connectivityICMPHost)
        self.connectivityHTTPHost = Store.shared.string(key: "\(self.title)_HTTPHost", defaultValue: self.connectivityHTTPHost)
        self.updateConnectivityIntervalValue = Store.shared.int(key: "\(self.title)_updateICMPInterval", defaultValue: self.updateConnectivityIntervalValue)
        self.connectivityMode = ConnectivityReader.ConnectivityMode(rawValue: Store.shared.string(key: "\(self.title)_connectivityMode", defaultValue: "http")) ?? .http
        self.publicIPRefreshInterval = Store.shared.string(key: "\(self.title)_publicIPRefreshInterval", defaultValue: self.publicIPRefreshInterval)
        self.baseValue = Store.shared.string(key: "\(self.title)_base", defaultValue: self.baseValue)
        self.speedUnitValue = networkSpeedUnit(from: Store.shared.string(key: "\(self.title)_speedUnit", defaultValue: self.speedUnitValue)).key

        super.init(frame: NSRect.zero)
        self.orientation = .vertical
        self.spacing = Constants.Settings.margin

        for interface in SCNetworkInterfaceCopyAll() as NSArray {
            if  let bsdName = SCNetworkInterfaceGetBSDName(interface as! SCNetworkInterface),
                let displayName = SCNetworkInterfaceGetLocalizedDisplayName(interface as! SCNetworkInterface) {
                self.list.append(Network_interface(displayName: displayName as String, BSDName: bsdName as String))
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setNetworkOptions(publicIP: Bool, connectivity: Bool) {
        self.publicIPState = publicIP
        self.connectivityEnabled = connectivity
        self.publicIPSwitch?.state = publicIP ? .on : .off
        self.connectivitySwitch?.state = connectivity ? .on : .off
        self.accessSection?.setRowVisibility("ipRefresh", newState: publicIP)
        for id in ["checkMethod", "checkAddress", "checkInterval"] {
            self.accessSection?.setRowVisibility(id, newState: connectivity)
        }
    }

    public func load(widgets: [widget_t]) {
        self.subviews.forEach{ $0.removeFromSuperview() }

        let interfaces = self.selectView(
            action: #selector(self.handleSelection),
            items: [],
            selected: ""
        )
        let selectedInterface = Store.shared.string(key: "\(self.title)_interface", defaultValue: "")
        let menu = NSMenu()
        let autodetection = NSMenuItem(title: localizedString("Autodetection"), action: nil, keyEquivalent: "")
        autodetection.identifier = NSUserInterfaceItemIdentifier(rawValue: "autodetection")
        autodetection.tag = 128
        menu.addItem(autodetection)
        menu.addItem(NSMenuItem.separator())
        self.list.forEach { (interface: Network_interface) in
            let interfaceMenu = NSMenuItem(title: "\(interface.displayName) (\(interface.BSDName))", action: nil, keyEquivalent: "")
            interfaceMenu.identifier = NSUserInterfaceItemIdentifier(rawValue: interface.BSDName)
            menu.addItem(interfaceMenu)
            if !selectedInterface.isEmpty && selectedInterface == interface.BSDName {
                interfaceMenu.state = .on
            }
        }
        interfaces.menu = menu
        interfaces.sizeToFit()
        if selectedInterface.isEmpty {
            interfaces.selectItem(withTag: 128)
        }

        var prefs: [PreferencesRow] = [
            PreferencesRow(localizedString("Traffic source"), component: self.selectView(
                action: #selector(self.changeReaderType),
                items: NetworkReaders,
                selected: self.readerType
            )),
            PreferencesRow(localizedString("Network interface"), component: interfaces),
            PreferencesRow(localizedString("Measurement base"), component: self.selectView(
                action: #selector(self.toggleBase),
                items: SpeedBase,
                selected: self.baseValue
            )),
            PreferencesRow(localizedString("Speed units"), component: self.selectView(
                action: #selector(self.toggleSpeedUnit),
                items: NetworkSpeedUnits,
                selected: self.speedUnitValue
            )),
            PreferencesRow(localizedString("Reset data usage"), component: self.selectView(
                action: #selector(self.toggleUsageReset),
                items: AppUpdateIntervals.filter({ $0.key != "Silent" }),
                selected: self.usageReset
            ))
        ]
        if self.vpnConnection {
            prefs.append(PreferencesRow(localizedString("VPN mode"), component: self.switchView(
                action: #selector(self.toggleVPNMode),
                state: self.VPNModeState
            )))
        }
        let section = PreferencesSection(group: "Network traffic", prefs)
        section.setRowVisibility(1, newState: self.readerType == "interface")
        self.addArrangedSubview(section)
        self.section = section

        let access = self.networkAccess()
        self.addArrangedSubview(access)
        self.accessSection = access
        self.setNetworkOptions(publicIP: self.publicIPState, connectivity: self.connectivityEnabled)

        self.addArrangedSubview(PreferencesSection(group: "Top processes", [
            self.processCountRow(self.numberOfProcesses, action: #selector(self.changeNumberOfProcesses))
        ]))

        self.addArrangedSubview(PreferencesSection(group: "Widget visibility", [
            PreferencesRow(localizedString("Widget activation threshold"), component: PreferencesSwitch(
                action: { [weak self] in self?.toggleWidgetActivationThreshold($0) },
                state: self.widgetActivationThresholdState, with: StepperInput(
                    self.widgetActivationThreshold, range: NSRange(location: 1, length: 1023),
                    unit: self.widgetActivationThresholdSize.key, units: SizeUnit.allCases,
                    callback: { [weak self] in self?.changeWidgetActivationThreshold($0) },
                    unitCallback: { [weak self] in self?.toggleWidgetActivationThresholdSize($0) }
                )
            ))
        ]))
    }

    private func networkAccess() -> PreferencesSection {
        func accessRow(_ title: String, _ description: String, toggle: NSSwitch) -> PreferencesRow {
            let detail = localizedString(description)
            toggle.setAccessibilityHelp(detail)
            let row = PreferencesRow(localizedString(title), detail, component: toggle)
            row.edgeInsets = NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
            return row
        }

        let publicIP = self.switchView(action: #selector(self.togglePublicIP), state: self.publicIPState)
        let connectivity = self.switchView(action: #selector(self.toggleConnectivity), state: self.connectivityEnabled)
        self.publicIPSwitch = publicIP
        self.connectivitySwitch = connectivity

        let host = self.connectivityMode == .http ? self.connectivityHTTPHost : self.connectivityICMPHost
        let field = ConnectivityHostField(value: host) { [weak self] value in
            guard let self else { return }
            if self.connectivityMode == .http {
                self.connectivityHTTPHost = value
                Store.shared.set(key: "\(self.title)_HTTPHost", value: value)
            } else {
                self.connectivityICMPHost = value
                Store.shared.set(key: "\(self.title)_ICMPHost", value: value)
            }
            self.connectivityHostCallback()
        }
        field.identifier = NSUserInterfaceItemIdentifier("ICMP")
        field.widthAnchor.constraint(equalToConstant: 250).isActive = true
        field.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        field.textColor = .textColor
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.focusRingType = .none
        field.placeholderString = localizedString("Leave empty to disable the check")
        self.connectivityHostField = field
        return PreferencesSection(group: "Network Access", [
            accessRow("Look up public IP address", "Uses ip.mac-stats.com.", toggle: publicIP),
            PreferencesRow(localizedString("Auto-refresh public IP address"), id: "ipRefresh", component: self.selectView(
                action: #selector(self.toggleRefreshIPInterval),
                items: PublicIPAddressRefreshIntervals,
                selected: self.publicIPRefreshInterval
            )),
            accessRow("Check Internet connectivity", "Contacts captive.apple.com every second by default.", toggle: connectivity),
            PreferencesRow(localizedString("Check method"), id: "checkMethod", component: self.selectView(
                action: #selector(self.changeConnectivityMode),
                items: [
                    KeyValue_t(key: "icmp", value: "ICMP"),
                    KeyValue_t(key: "http", value: "HTTP")
                ],
                selected: self.connectivityMode.rawValue
            )),
            PreferencesRow(localizedString("Check address"), id: "checkAddress", component: field) {
                NSWorkspace.shared.open(URL(string: "https://en.wikipedia.org/wiki/Internet_Control_Message_Protocol")!)
            },
            PreferencesRow(localizedString("Check interval"), id: "checkInterval", component: self.selectView(
                action: #selector(self.changeICMPUpdateInterval),
                items: ReaderUpdateIntervals,
                selected: "\(self.updateConnectivityIntervalValue)"
            ))
        ])
    }

    // Cat applies accepted changes via setNetworkOptions. Without a host callback
    // a switch must continue to reflect the last confirmed setting.
    @objc private func togglePublicIP(_ sender: NSSwitch) {
        self.publicIPChanged?(sender.state == .on)
        sender.state = self.publicIPState ? .on : .off
    }

    @objc private func toggleConnectivity(_ sender: NSSwitch) {
        self.connectivityChanged?(sender.state == .on)
        sender.state = self.connectivityEnabled ? .on : .off
    }

    @objc private func handleSelection(_ sender: NSPopUpButton) {
        guard let item = sender.selectedItem, let id = item.identifier?.rawValue else { return }

        if id == "autodetection" {
            Store.shared.remove("\(self.title)_interface")
        } else {
            if let bsdName = item.identifier?.rawValue {
                Store.shared.set(key: "\(self.title)_interface", value: bsdName)
            }
        }

        self.callback()
    }
    @objc private func changeNumberOfProcesses(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String, let value = Int(key) {
            self.numberOfProcesses = value
            Store.shared.set(key: "\(self.title)_processes", value: value)
            self.callbackWhenUpdateNumberOfProcesses()
        }
    }
    @objc private func changeReaderType(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.readerType = key
        Store.shared.set(key: "\(self.title)_reader", value: key)
        self.section?.setRowVisibility(1, newState: self.readerType == "interface")
        NotificationCenter.default.post(name: .resetTotalNetworkUsage, object: nil, userInfo: nil)
    }
    @objc private func toggleUsageReset(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.usageReset = key
        Store.shared.set(key: "\(self.title)_usageReset", value: key)
        Store.shared.remove("\(self.title)_usageReset_next")
    }
    @objc func toggleVPNMode(_ sender: NSControl) {
        self.VPNModeState = controlState(sender)
        Store.shared.set(key: "\(self.title)_VPNMode", value: self.VPNModeState)
    }
    @objc func toggleWidgetActivationThreshold(_ sender: NSControl) {
        self.widgetActivationThresholdState = controlState(sender)
        Store.shared.set(key: "\(self.title)_widgetActivationThresholdState", value: self.widgetActivationThresholdState)
    }
    @objc private func changeWidgetActivationThreshold(_ newValue: Int) {
        self.widgetActivationThreshold = newValue
        Store.shared.set(key: "\(self.title)_widgetActivationThreshold", value: newValue)
    }
    private func toggleWidgetActivationThresholdSize(_ newValue: KeyValue_p) {
        guard let newUnit = newValue as? SizeUnit else { return }
        self.widgetActivationThresholdSize = newUnit
        Store.shared.set(key: "\(self.title)_widgetActivationThresholdSize", value: self.widgetActivationThresholdSize.key)
        self.display()
    }

    @objc private func changeICMPUpdateInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.updateConnectivityIntervalValue = value
        Store.shared.set(key: "\(self.title)_updateICMPInterval", value: value)
        self.setInterval(value)
    }

    @objc private func toggleRefreshIPInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.publicIPRefreshInterval = key
        Store.shared.set(key: "\(self.title)_publicIPRefreshInterval", value: self.publicIPRefreshInterval)
        self.publicIPRefreshIntervalCallback()
    }
    @objc private func toggleBase(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.baseValue = key
        Store.shared.set(key: "\(self.title)_base", value: self.baseValue)
    }
    @objc private func toggleSpeedUnit(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.speedUnitValue = networkSpeedUnit(from: key).key
        Store.shared.set(key: "\(self.title)_speedUnit", value: self.speedUnitValue)
    }
    @objc private func changeConnectivityMode(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        self.connectivityMode = ConnectivityReader.ConnectivityMode(rawValue: key) ?? .http
        Store.shared.set(key: "\(self.title)_connectivityMode", value: self.connectivityMode.rawValue)
        let host = self.connectivityMode == .http ? self.connectivityHTTPHost : self.connectivityICMPHost
        self.connectivityHostField?.setHost(host)
        self.connectivityHostCallback()
    }
}
