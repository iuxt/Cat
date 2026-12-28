//
//  main.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit
import SystemConfiguration

public enum Network_t: String, Codable {
    case wifi
    case ethernet
    case bluetooth
    case other
}

public struct Network_interface: Codable {
    var status: Bool = false
    var displayName: String = ""
    var BSDName: String = ""
    var address: String = ""
    var transmitRate: Double = 0
}

public struct Network_addr: Codable {
    var v4: String? = nil
    var v6: String? = nil
    var countryCode: String? = nil
}

public struct Network_wifi: Codable {
    var countryCode: String? = nil
    var ssid: String? = nil
    var bssid: String? = nil
    var RSSI: Int? = nil
    var noise: Int? = nil

    var standard: String? = nil
    var mode: String? = nil
    var security: String? = nil
    var channel: String? = nil

    var channelBand: String? = nil
    var channelWidth: String? = nil
    var channelNumber: String? = nil

    mutating func reset() {
        self.countryCode = nil
        self.ssid = nil
        self.bssid = nil
        self.RSSI = nil
        self.noise = nil
        self.standard = nil
        self.mode = nil
        self.security = nil
        self.channel = nil
        self.channelBand = nil
        self.channelWidth = nil
        self.channelNumber = nil
    }
}

public struct Bandwidth: Codable {
    var upload: Int64 = 0
    var download: Int64 = 0
}

enum WiFiLocationAuthorization: String, Codable {
    case notDetermined, denied, authorized
}

public struct Network_Usage: Codable {
    // Restore the traffic counters without persisting network addresses or Wi-Fi identifiers.
    private enum CodingKeys: CodingKey { case total, lastReset }

    var bandwidth: Bandwidth = Bandwidth()
    var total: Bandwidth = Bandwidth()
    var lastReset: Date? = Date()

    var laddr: Network_addr = Network_addr() // local ip
    var raddr: Network_addr = Network_addr() // remote ip

    var dns: [String] = []

    var interface: Network_interface? = nil
    var connectionType: Network_t? = nil
    var status: Bool = false

    var wifiDetails: Network_wifi = Network_wifi()
    var wifiLocationAuthorization: WiFiLocationAuthorization?

    mutating func reset() {
        self.bandwidth = Bandwidth()

        self.laddr = Network_addr()
        self.raddr = Network_addr()

        self.dns = []

        self.interface = nil
        self.connectionType = nil

        self.wifiDetails.reset()
    }
}

public struct Network_Connectivity: Codable {
    var status: Bool = false
    var latency: Double = 0
    var jitter: Double = 0
}

public struct Network_Process: Codable, Process_p {
    public var pid: Int
    public var name: String
    public var time: Date
    public var download: Int
    public var upload: Int
    public var icon: NSImage {
        get { ProcessIconCache.shared.icon(for: self.pid) }
    }

    public init(pid: Int = 0, name: String = "", time: Date = Date(), download: Int = 0, upload: Int = 0) {
        self.pid = pid
        self.name = name
        self.time = time
        self.download = download
        self.upload = upload
    }
}

public class Network: Module {
    /// The host owns both opt-ins, including changes made from the popup.
    public var publicIPChanged: ((Bool) -> Void)? {
        get { self.settingsView.publicIPChanged }
        set {
            self.settingsView.publicIPChanged = newValue
            self.popupView.publicIPChanged = newValue
        }
    }
    public var connectivityChanged: ((Bool) -> Void)? {
        get { self.settingsView.connectivityChanged }
        set { self.settingsView.connectivityChanged = newValue }
    }

    private let previewView = Preview(.network)
    private let popupView: Popup
    private let settingsView: Settings

    private var usageReader: UsageReader? = nil
    private var processReader: ProcessReader? = nil
    private var connectivityReader: ConnectivityReader? = nil

    private var widgetActivationThresholdState: Bool {
        Store.shared.bool(key: "\(self.config.name)_widgetActivationThresholdState", defaultValue: false)
    }
    private var widgetActivationThreshold: Int {
        Store.shared.int(key: "\(self.config.name)_widgetActivationThreshold", defaultValue: 0)
    }
    private var widgetActivationThresholdSize: SizeUnit {
        SizeUnit.fromString(Store.shared.string(key: "\(self.name)_widgetActivationThresholdSize", defaultValue: SizeUnit.MB.key))
    }

    public init() {
        self.settingsView = Settings(.network)
        self.popupView = Popup(.network)
        super.init(moduleType: .network, popup: self.popupView, settings: self.settingsView, preview: self.previewView)
        guard self.available else { return }

        self.usageReader = UsageReader(.network) { [weak self] value in
            self?.usageCallback(value)
        }
        self.popupView.locationPermissionAction = { [weak self] in
            self?.usageReader?.requestWiFiLocationAuthorization()
        }
        self.processReader = ProcessReader(.network, popup: true) { [weak self] value in
            guard let self, self.processReader != nil, let list = value else { return }
            self.popupView.processCallback(list)
            self.previewView.processCallback(list)
        }
        self.connectivityReader = ConnectivityReader(.network) { [weak self] value in
            self?.connectivityCallback(value)
        }

        self.settingsView.callbackWhenUpdateNumberOfProcesses = { [weak self] in
            guard let self else { return }
            self.popupView.numberOfProcessesUpdated()
            self.previewView.numberOfProcessesUpdated()
            guard self.processReader?.active == true else { return }
            DispatchQueue.global(qos: .background).async { [weak self] in
                self?.processReader?.read()
            }
        }

        self.settingsView.callback = { [weak self] in
            DispatchQueue.global(qos: .background).async { [weak self] in
                guard let reader = self?.usageReader, reader.active else { return }
                reader.read()
            }
        }
        self.settingsView.usageResetCallback = { [weak self] in
            self?.setUsageReset()
        }
        self.settingsView.connectivityHostCallback = { [weak self] in
            self?.connectivityReader?.closeConn()
            self?.popupView.resetConnectivityView()
            self?.previewView.resetConnectivityView()
        }
        self.settingsView.setInterval = { [weak self] value in
            self?.connectivityReader?.setInterval(value)
        }
        self.settingsView.publicIPRefreshIntervalCallback = { [weak self] in
            self?.usageReader?.setIPUpdater()
        }

        self.setReaders([self.usageReader, self.processReader, self.connectivityReader])

        self.setUsageReset()
    }

    /// Cat owns the two independent opt-ins and applies them before mounting the module.
    public func setNetworkOptions(publicIP: Bool, connectivity: Bool) {
        guard let usageReader, let connectivityReader else { return }
        self.settingsView.setNetworkOptions(publicIP: publicIP, connectivity: connectivity)
        self.popupView.setNetworkOptions(publicIP: publicIP, connectivity: connectivity)
        self.previewView.setNetworkOptions(publicIP: publicIP, connectivity: connectivity)
        if publicIP != usageReader.publicIPEnabled {
            usageReader.setPublicIPEnabled(publicIP)
        }
        connectivityReader.setChecksEnabled(connectivity, moduleActive: usageReader.active)
    }

    public override func isAvailable() -> Bool {
        var list: [String] = []
        for interface in SCNetworkInterfaceCopyAll() as NSArray {
            if let displayName = SCNetworkInterfaceGetLocalizedDisplayName(interface as! SCNetworkInterface) {
                list.append(displayName as String)
            }
        }
        return !list.isEmpty
    }

    private func usageCallback(_ raw: Network_Usage?) {
        guard var value = raw, self.enabled else { return }

        // A queued bandwidth sample may predate a lookup being cancelled.
        if value.raddr.v4 != nil || value.raddr.v6 != nil {
            value.raddr = self.usageReader?.usage.raddr ?? Network_addr()
        }
        self.popupView.usageCallback(value)
        self.previewView.usageCallback(value)

        var upload: Int64 = value.bandwidth.upload
        var download: Int64 = value.bandwidth.download
        if self.widgetActivationThresholdState {
            upload = 0
            download = 0
            let threshold = self.widgetActivationThresholdSize.toBytes(self.widgetActivationThreshold)
            if value.bandwidth.upload >= threshold || value.bandwidth.download >= threshold {
                upload = value.bandwidth.upload
                download = value.bandwidth.download
            }
        }

        for widget in self.menuBar.widgets where widget.isActive {
            (widget.item as? SpeedWidget)?.setValue(input: download, output: upload)
        }
    }

    private func connectivityCallback(_ raw: Network_Connectivity?) {
        guard let value = raw, self.enabled, self.connectivityReader?.checksEnabled == true else { return }
        self.popupView.connectivityCallback(value)
        self.previewView.connectivityCallback(value)
    }

    private func setUsageReset() {
        if AppUpdateInterval(rawValue: Store.shared.string(key: "\(self.config.name)_usageReset", defaultValue: AppUpdateInterval.never.rawValue)) == .atStart {
            NotificationCenter.default.post(name: .resetTotalNetworkUsage, object: nil, userInfo: nil)
        }
    }
}
