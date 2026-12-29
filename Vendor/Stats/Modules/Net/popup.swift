//
//  popup.swift
//  Net
//
//  Created by Serhiy Mytrovtsiy on 24/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import AppKit
import Kit

// swiftlint:disable:next type_body_length
internal class Popup: PopupWrapper {
    private let bandwidthHistory = NetworkChartData(capacity: 180)
    private var uploadRow: BandwidthRow? = nil
    private var uploadValue: Int64 = 0

    private var downloadRow: BandwidthRow? = nil
    private var downloadValue: Int64 = 0

    private var downloadColorView: NSView? = nil
    private var uploadColorView: NSView? = nil

    private var totalUploadLabel: LabelField? = nil
    private var totalUploadField: ValueField? = nil
    private var totalDownloadLabel: LabelField? = nil
    private var totalDownloadField: ValueField? = nil

    private var interfaceView: NSStackView? = nil
    private var interfaceField: ValueField? = nil
    private var interfaceStatusField: ValueField? = nil
    private var macAddressField: ValueField? = nil
    private var standardField: ValueField? = nil
    private var channelField: ValueField? = nil

    private var interfaceDetailsState: Bool = false
    private var standardView: NSView? = nil
    private var channelView: NSView? = nil
    private var interfaceSpeedView: NSView? = nil
    private var interfaceSpeedField: ValueField? = nil
    private var dnsServersView: NSView? = nil
    private var dnsServersField: ValueField? = nil

    private var localIPField: ValueField? = nil

    private var processesView: NSView? = nil
    private var processes: ProcessesView? = nil

    private var chart: NetworkChartView? = nil
    private var reverseOrderState: Bool = false
    private var chartHistory: Int = 180
    private var chartScale: Scale = .none
    private var chartFixedScale: Int = 12
    private var chartFixedScaleSize: SizeUnit = .MB

    private let processesCache = PopupCache<[Network_Process]>()

    private let usageCache = PopupCache<Network_Usage>()

    private var base: DataSizeBase {
        DataSizeBase(rawValue: Store.shared.string(key: "\(self.title)_base", defaultValue: "byte")) ?? .byte
    }
    private var speedUnit: String {
        networkSpeedUnit(from: Store.shared.string(key: "\(self.title)_speedUnit", defaultValue: NetworkSpeedUnitAuto)).key
    }
    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }
    private var processesHeight: CGFloat {
        (22*CGFloat(self.numberOfProcesses)) + (self.numberOfProcesses == 0 ? 0 : Constants.Popup.separatorHeight + 22)
    }

    private var downloadColor = NSColor.systemBlue
    private var uploadColor = NSColor.systemRed

    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))

        self.spacing = 0
        self.orientation = .vertical

        self.interfaceDetailsState = Store.shared.bool(key: "\(self.title)_interfaceDetails", defaultValue: false)
        self.reloadPreferences()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func loadContent() {
        self.addSection(self.initDashboard())
        self.addArrangedSubview(self.initChart())
        self.addArrangedSubview(self.initDetails())
        self.addArrangedSubview(self.initInterface())
        self.addArrangedSubview(self.initProcesses())

        self.resizeToFitContent()
    }

    public override func unloadContent() {
        self.uploadRow = nil
        self.downloadRow = nil
        self.downloadColorView = nil
        self.uploadColorView = nil
        self.totalUploadLabel = nil
        self.totalUploadField = nil
        self.totalDownloadLabel = nil
        self.totalDownloadField = nil
        self.interfaceView = nil
        self.interfaceField = nil
        self.interfaceStatusField = nil
        self.macAddressField = nil
        self.standardField = nil
        self.channelField = nil
        self.standardView = nil
        self.channelView = nil
        self.interfaceSpeedView = nil
        self.interfaceSpeedField = nil
        self.dnsServersView = nil
        self.dnsServersField = nil
        self.localIPField = nil
        self.processesView = nil
        self.processes = nil
        self.chart = nil
    }

    public override func appear() {
        self.replay(self.processesCache, render: self.renderProcesses)
        self.replay(self.usageCache, render: self.renderUsage)
    }

    public override func disappear() {
        self.processes?.setLock(false)
    }

    // MARK: - Views

    private func initDashboard() -> NSView {
        let view = NSStackView()
        view.orientation = .horizontal
        view.distribution = .fillEqually
        view.spacing = Constants.Popup.margins
        view.edgeInsets = .init(top: Constants.Popup.margins, left: Constants.Popup.margins, bottom: Constants.Popup.margins, right: Constants.Popup.margins)

        let upload = BandwidthRow(
            icon: "arrow.up",
            title: localizedString("Uploading"),
            color: self.uploadColor
        )
        let download = BandwidthRow(
            icon: "arrow.down",
            title: localizedString("Downloading"),
            color: self.downloadColor
        )
        self.uploadRow = upload
        self.downloadRow = download
        view.addArrangedSubview(upload)
        view.addArrangedSubview(download)
        self.setUploadDownloadFields()

        return view
    }

    private func initChart() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: 90 + Constants.Popup.separatorHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true

        let separator = separatorView(localizedString("Usage history"), origin: NSPoint(x: 0, y: 90), width: self.frame.width)

        let chart = NetworkChartView(
            frame: NSRect(x: 0, y: 1, width: view.frame.width, height: separator.frame.origin.y - 2),
            num: self.chartHistory, reversedOrder: self.reverseOrderState, outColor: self.uploadColor, inColor: self.downloadColor,
            scale: self.chartScale,
            fixedScale: Double(self.chartFixedScaleSize.toBytes(self.chartFixedScale)),
            history: self.bandwidthHistory
        )
        chart.setBase(self.base)
        chart.setSpeedUnit(self.speedUnit)
        self.chart = chart

        view.addSubview(separator)
        view.addSubview(chart)

        return view
    }

    private func initDetails() -> NSView {
        let view = NSStackView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: 0))
        view.orientation = .vertical
        view.spacing = 0

        view.addArrangedSubview(SeparatorView(
            label: localizedString("Details"),
            button: PopupButton(toolTip: localizedString("Reset"), icon: "arrow.clockwise") { [weak self] in
                self?.resetTotalNetworkUsage()
            }
        ))

        let totalUpload = popupWithColorRow(view, color: self.uploadColor, title: "\(localizedString("Total upload")):", value: "0")
        let totalDownload = popupWithColorRow(view, color: self.downloadColor, title: "\(localizedString("Total download")):", value: "0")

        self.uploadColorView = totalUpload.0
        self.totalUploadLabel = totalUpload.1
        self.totalUploadField = totalUpload.2

        self.downloadColorView = totalDownload.0
        self.totalDownloadLabel = totalDownload.1
        self.totalDownloadField = totalDownload.2

        return view
    }

    private func initInterface() -> NSView {
        let view = NSStackView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: 0))
        view.orientation = .vertical
        view.spacing = 0

        view.addArrangedSubview(SeparatorView(
            label: localizedString("Interface"),
            button: PopupButton(toolTip: localizedString("Details"), state: self.interfaceDetailsState) { [weak self] in
                self?.toggleInterfaceDetails()
            }
        ))

        self.interfaceField = popupRow(view, title: "\(localizedString("Interface")):", value: localizedString("Unknown")).1
        self.interfaceStatusField = popupRow(view, title: "\(localizedString("Status")):", value: "").1
        self.macAddressField = popupRow(view, title: "\(localizedString("Physical address")):", value: localizedString("Unknown")).1
        self.macAddressField?.isSelectable = true
        self.localIPField = popupRow(view, title: "\(localizedString("Local IP")):", value: localizedString("Unknown")).1
        self.localIPField?.isSelectable = true

        let standard = popupRow(view, title: "\(localizedString("Wi-Fi standard")):", value: localizedString("Unavailable"))
        let channel = popupRow(view, title: "\(localizedString("Channel")):", value: localizedString("Unavailable"))
        let speed = popupRow(view, title: "\(localizedString("Link speed")):", value: localizedString("Unknown"))

        self.standardField = standard.1
        self.channelField = channel.1
        self.interfaceSpeedField = speed.1

        self.standardView = standard.2
        self.channelView = channel.2
        self.interfaceSpeedView = speed.2

        if !self.interfaceDetailsState {
            self.standardView?.removeFromSuperview()
            self.channelView?.removeFromSuperview()
            self.interfaceSpeedView?.removeFromSuperview()
        }

        self.interfaceView = view
        return view
    }

    private func initProcesses() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: self.processesHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        self.processesView = view
        guard self.numberOfProcesses != 0 else { return view }

        let separator = separatorView(localizedString("Top processes"), origin: NSPoint(x: 0, y: self.processesHeight-Constants.Popup.separatorHeight), width: self.frame.width)
        let container: ProcessesView = ProcessesView(
            frame: NSRect(x: 0, y: 0, width: self.frame.width, height: separator.frame.origin.y),
            values: [(localizedString("Downloading"), self.downloadColor), (localizedString("Uploading"), self.uploadColor)],
            n: self.numberOfProcesses
        )
        self.processes = container
        view.addSubview(separator)
        view.addSubview(container)
        return view
    }

    // MARK: - Updates

    public func numberOfProcessesUpdated() {
        if self.processes?.count == self.numberOfProcesses { return }

        DispatchQueue.main.async(execute: {
            guard self.contentLoaded else { return }
            self.processesView?.removeFromSuperview()
            self.processesView = nil
            self.processes = nil
            self.addArrangedSubview(self.initProcesses())
            self.processesCache.initialized = false
            self.resizeToFitContent()
        })
    }

    public func usageCallback(_ value: Network_Usage) {
        if self.contentLoaded {
            self.usageCache.apply(value, visible: self.window?.isVisible ?? false, render: self.renderUsage)
        } else {
            self.usageCache.value = value
        }
        self.bandwidthHistory.append(upload: Double(value.bandwidth.upload), download: Double(value.bandwidth.download))
        if let chart = self.chart {
            chart.setBase(self.base)
            chart.setSpeedUnit(self.speedUnit)
            chart.historyUpdated()
        }
    }

    private func renderUsage(_ value: Network_Usage) {
        var resized = false
        self.uploadValue = value.bandwidth.upload
        self.downloadValue = value.bandwidth.download
        self.setUploadDownloadFields()

        self.totalUploadField?.stringValue = Units(bytes: value.total.upload).getReadableMemory()
        self.totalDownloadField?.stringValue = Units(bytes: value.total.download).getReadableMemory()

        let form = DateComponentsFormatter()
        form.maximumUnitCount = 2
        form.unitsStyle = .full
        form.allowedUnits = [.day, .hour, .minute]

        let duration = value.lastReset.flatMap { form.string(from: $0, to: Date()) }
        let tooltip = duration.map { localizedString("Last reset", $0) }
        self.totalUploadLabel?.toolTip = tooltip
        self.totalDownloadLabel?.toolTip = tooltip

        if let interface = value.interface {
            self.interfaceField?.stringValue = "\(interface.displayName) (\(interface.BSDName)"
            if let cc = value.wifiDetails.countryCode {
                self.interfaceField?.stringValue += ", \(cc)"
            }
            self.interfaceField?.stringValue += ")"
            self.interfaceStatusField?.stringValue = interface.status ? localizedString("Up") : localizedString("Down")
            self.macAddressField?.stringValue = interface.address
            self.interfaceSpeedField?.stringValue = "\(Int(interface.transmitRate.rounded()))Mbps"
        } else {
            self.interfaceField?.stringValue = localizedString("Unknown")
            self.interfaceStatusField?.stringValue = ""
            self.macAddressField?.stringValue = localizedString("Unknown")
            self.interfaceSpeedField?.stringValue = localizedString("Unknown")
        }

        if value.connectionType == .wifi {
            if self.interfaceDetailsState, let view = self.standardView, view.superview == nil && value.wifiDetails.standard != nil {
                self.interfaceView?.addArrangedSubview(view)
                resized = true
            }
            if self.interfaceDetailsState, let view = self.channelView, view.superview == nil && value.wifiDetails.channel != nil {
                self.interfaceView?.addArrangedSubview(view)
                resized = true
            }

            self.standardField?.stringValue = value.wifiDetails.standard ?? localizedString("Unknown")
            self.channelField?.stringValue = value.wifiDetails.channel ?? localizedString("Unknown")

            var rssi = localizedString("Unknown")
            if let v = value.wifiDetails.RSSI {
                rssi = "\(v) dBm"
            }
            var noise = localizedString("Unknown")
            if let v = value.wifiDetails.noise {
                noise = "\(v) dBm"
            }

            let number = value.wifiDetails.channelNumber ?? localizedString("Unknown")
            let band = value.wifiDetails.channelBand ?? localizedString("Unknown")
            let width = value.wifiDetails.channelWidth ?? localizedString("Unknown")
            self.channelField?.toolTip = "RSSI: \(rssi)\nNoise: \(noise)\nChannel number: \(number)\nChannel band: \(band)\nChannel width: \(width)\n"
        } else {
            if self.standardField?.superview != nil {
                self.standardField?.stringValue = localizedString("Unavailable")
                self.standardView?.removeFromSuperview()
                resized = true
            }
            if self.channelView?.superview != nil {
                self.channelField?.stringValue = localizedString("Unavailable")
                self.channelView?.removeFromSuperview()
                resized = true
            }
        }

        var privateIP = localizedString("Unknown")
        if let v4 = value.laddr.v4, !v4.isEmpty {
            privateIP = v4
        } else if let v6 = value.laddr.v6, !v6.isEmpty {
            privateIP = v6
        }
        if self.localIPField?.stringValue != privateIP {
            self.localIPField?.stringValue = privateIP
        }

        if self.interfaceDetailsState {
            if !value.dns.isEmpty {
                let servers = value.dns.joined(separator: "\n")

                if self.dnsServersField == nil || value.dns.count != self.dnsServersField?.stringValue.split(separator: "\n").count {
                    if let view = self.dnsServersView {
                        view.removeFromSuperview()
                    }
                    let view = popupRow(self.interfaceView, title: "\(localizedString("DNS Server")):", value: servers, multiline: true)
                    self.dnsServersField = view.1
                    self.dnsServersView = view.2
                    self.dnsServersField?.isSelectable = true
                }

                if self.dnsServersField?.stringValue != servers {
                    self.dnsServersField?.stringValue = servers
                }

                resized = true
            } else if let view = self.dnsServersView {
                view.removeFromSuperview()
                resized = true
            }
        }

        if resized {
            self.resizeToFitContent()
        }

        self.chart?.display()
    }

    public func processCallback(_ list: [Network_Process]) {
        self.apply(list, to: self.processesCache, render: self.renderProcesses)
    }

    private func renderProcesses(_ list: [Network_Process]) {
        self.processes?.update(list) { process in
            let upload = Units(bytes: Int64(process.upload)).getReadableSpeed(base: self.base, unit: self.speedUnit)
            let download = Units(bytes: Int64(process.download)).getReadableSpeed(base: self.base, unit: self.speedUnit)
            return [download, upload]
        }
    }

    override func reloadPreferences() {
        let history = Store.shared.int(key: "\(title)_chartHistory", defaultValue: 180)
        if history != chartHistory {
            chartHistory = history
            bandwidthHistory.resize(history)
            chart?.reinit(history)
        }
        downloadColor = popupColor("downloadColor", .secondBlue)
        uploadColor = popupColor("uploadColor", .secondRed)
        reverseOrderState = Store.shared.bool(key: "\(title)_reverseOrder", defaultValue: false)
        chartScale = Scale.fromString(Store.shared.string(key: "\(title)_chartScale", defaultValue: Scale.none.key))
        chartFixedScale = Store.shared.int(key: "\(title)_chartFixedScale", defaultValue: 12)
        chartFixedScaleSize = SizeUnit.fromString(Store.shared.string(key: "\(title)_chartFixedScaleSize", defaultValue: SizeUnit.MB.key))

        guard contentLoaded else { return }
        downloadRow?.setColor(downloadColor)
        uploadRow?.setColor(uploadColor)
        processes?.setColor(0, downloadColor)
        processes?.setColor(1, uploadColor)
        downloadColorView?.layer?.backgroundColor = downloadColor.cgColor
        uploadColorView?.layer?.backgroundColor = uploadColor.cgColor
        chart?.setColors(in: downloadColor, out: uploadColor)
        chart?.setReverseOrder(reverseOrderState)
        chart?.setScale(chartScale, Double(chartFixedScaleSize.toBytes(chartFixedScale)))
        replay(usageCache, render: renderUsage)
    }

    @objc private func toggleInterfaceDetails() {
        self.interfaceDetailsState = !self.interfaceDetailsState
        Store.shared.set(key: "\(self.title)_interfaceDetails", value: self.interfaceDetailsState)

        if !self.interfaceDetailsState {
            self.standardView?.removeFromSuperview()
            self.channelView?.removeFromSuperview()
            self.interfaceSpeedView?.removeFromSuperview()
            self.dnsServersView?.removeFromSuperview()
        } else {
            if let view = self.standardView, view.superview == nil && self.standardField?.stringValue != localizedString("Unavailable") {
                self.interfaceView?.addArrangedSubview(view)
            }
            if let view = self.channelView, view.superview == nil && self.channelField?.stringValue != localizedString("Unavailable") {
                self.interfaceView?.addArrangedSubview(view)
            }
            if let view = self.interfaceSpeedView, view.superview == nil {
                self.interfaceView?.addArrangedSubview(view)
            }
            if let view = self.dnsServersView, view.superview == nil {
                self.interfaceView?.addArrangedSubview(view)
            }
        }

        self.resizeToFitContent()
    }

    // MARK: - helpers

    private func setUploadDownloadFields() {
        let upload = Units(bytes: self.uploadValue).getReadableTuple(base: self.base, unit: self.speedUnit)
        let download = Units(bytes: self.downloadValue).getReadableTuple(base: self.base, unit: self.speedUnit)

        self.uploadRow?.setSpeed(upload.0, unit: upload.1)
        self.downloadRow?.setSpeed(download.0, unit: download.1)
    }

    @objc private func resetTotalNetworkUsage() {
        NotificationCenter.default.post(name: .resetTotalNetworkUsage, object: nil, userInfo: nil)
        self.totalUploadField?.stringValue = Units(bytes: 0).getReadableMemory()
        self.totalDownloadField?.stringValue = Units(bytes: 0).getReadableMemory()
    }
}

private class BandwidthRow: NSView {
    private let iconTile = NSView()
    private let iconView = NSImageView()
    private let valueView = NSTextField(labelWithString: "")
    private let unitView = NSTextField(labelWithString: "")
    private let title: String

    public init(icon: String, title: String, color: NSColor) {
        self.title = title
        super.init(frame: .zero)

        self.iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        self.iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        self.iconTile.wantsLayer = true
        self.iconTile.layer?.cornerRadius = Constants.Popup.radius
        self.iconTile.addSubview(self.iconView)

        self.valueView.font = .monospacedDigitSystemFont(ofSize: 21, weight: .bold)
        self.valueView.alignment = .left
        self.valueView.lineBreakMode = .byTruncatingTail
        self.valueView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.unitView.font = .systemFont(ofSize: 12, weight: .semibold)
        self.unitView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail

        self.iconView.translatesAutoresizingMaskIntoConstraints = false
        [self.iconTile, self.valueView, self.unitView, label].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            self.addSubview($0)
        }

        NSLayoutConstraint.activate([
            self.iconTile.leadingAnchor.constraint(equalTo: self.leadingAnchor),
            self.iconTile.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.iconTile.widthAnchor.constraint(equalToConstant: 28),
            self.iconTile.heightAnchor.constraint(equalToConstant: 28),
            self.iconView.centerXAnchor.constraint(equalTo: self.iconTile.centerXAnchor),
            self.iconView.centerYAnchor.constraint(equalTo: self.iconTile.centerYAnchor),
            self.valueView.leadingAnchor.constraint(equalTo: self.iconTile.trailingAnchor, constant: Constants.Popup.margins),
            self.valueView.topAnchor.constraint(equalTo: self.topAnchor),
            self.unitView.leadingAnchor.constraint(equalTo: self.valueView.trailingAnchor, constant: Constants.Popup.spacing*2),
            self.unitView.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor),
            self.unitView.firstBaselineAnchor.constraint(equalTo: self.valueView.firstBaselineAnchor),
            label.leadingAnchor.constraint(equalTo: self.valueView.leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor),
            label.topAnchor.constraint(equalTo: self.valueView.bottomAnchor),
            label.bottomAnchor.constraint(equalTo: self.bottomAnchor)
        ])
        self.setColor(color)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func setSpeed(_ value: String, unit: String) {
        self.valueView.stringValue = value
        self.unitView.stringValue = unit
        self.toolTip = "\(self.title): \(value) \(unit)"
    }

    public func setColor(_ color: NSColor) {
        self.iconView.contentTintColor = color
        self.iconTile.layer?.backgroundColor = color.withAlphaComponent(0.1).cgColor
        self.valueView.textColor = color
        self.unitView.textColor = color
    }
}
