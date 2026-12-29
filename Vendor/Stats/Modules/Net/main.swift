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

import Foundation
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
}

public struct Network_wifi: Codable {
    var countryCode: String? = nil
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

public struct Network_Usage: Codable {
    // Restore the traffic counters without persisting network addresses or interface details.
    private enum CodingKeys: CodingKey { case total, lastReset }

    var bandwidth: Bandwidth = Bandwidth()
    var total: Bandwidth = Bandwidth()
    var lastReset: Date? = Date()

    var laddr: Network_addr = Network_addr() // local ip

    var dns: [String] = []

    var interface: Network_interface? = nil
    var connectionType: Network_t? = nil
    var status: Bool = false

    var wifiDetails: Network_wifi = Network_wifi()

    mutating func reset() {
        self.bandwidth = Bandwidth()

        self.laddr = Network_addr()

        self.dns = []

        self.interface = nil
        self.connectionType = nil

        self.wifiDetails.reset()
    }
}

public struct Network_Process: Codable, Process_p {
    public var pid: Int
    public var name: String
    public var time: Date
    public var download: Int
    public var upload: Int
    public var startTime: UInt64?

    public init(pid: Int = 0, name: String = "", time: Date = Date(), download: Int = 0, upload: Int = 0) {
        self.pid = pid
        self.name = name
        self.time = time
        self.download = download
        self.upload = upload
    }
}

public class Network: Module {
    private let previewView = Preview(.network)
    private let popupView: Popup
    private let settingsView: Settings

    private var usageReader: UsageReader? = nil
    private var processReader: ProcessReader? = nil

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
        self.processReader = ProcessReader(.network, popup: true) { [weak self] value in
            guard let self, self.processReader != nil, let list = value else { return }
            self.popupView.processCallback(list)
            self.previewView.processCallback(list)
        }

        self.settingsView.callbackWhenUpdateNumberOfProcesses = { [weak self] in
            guard let self else { return }
            self.popupView.numberOfProcessesUpdated()
            self.previewView.numberOfProcessesUpdated()
            self.processReader?.refresh()
        }

        self.settingsView.callback = { [weak self] in
            self?.usageReader?.refresh()
        }

        self.setReaders([self.usageReader, self.processReader])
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
        guard let value = raw, self.enabled else { return }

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

        for widget in menuBar.widgets {
            (widget.item as? NetworkChart)?.setValue(upload: Double(upload), download: Double(download))
            (widget.item as? SpeedWidget)?.setValue(input: download, output: upload)
        }
    }
}
