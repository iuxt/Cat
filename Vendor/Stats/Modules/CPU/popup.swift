//
//  popup.swift
//  CPU
//
//  Created by Serhiy Mytrovtsiy on 15/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import AppKit
import Kit

internal final class Popup: PopupWrapper {
    private let chartHistory = LineChartData(capacity: 180)
    private var detailsHeight: CGFloat {
        get {
            var count: CGFloat = isARM ? 3 : 5
            if SystemKit.shared.device.info.cpu?.eCores != nil {
                count += 1
            }
            if SystemKit.shared.device.info.cpu?.sCores != nil {
                count += 1
            }
            if SystemKit.shared.device.info.cpu?.pCores != nil {
                count += 1
            }
            return (22*count) + Constants.Popup.separatorHeight
        }
    }
    private let processHeight: CGFloat = 22

    private var temperatureRow: PopupDashboardDetailsRow? = nil
    private var frequencyRow: PopupDashboardDetailsRow? = nil
    private var uptimeField: NSTextField? = nil

    private var systemField: NSTextField? = nil
    private var userField: NSTextField? = nil
    private var idleField: NSTextField? = nil
    private var shedulerLimitField: NSTextField? = nil
    private var speedLimitField: NSTextField? = nil
    private var eCoresField: NSTextField? = nil
    private var pCoresField: NSTextField? = nil
    private var sCoresField: NSTextField? = nil
    private var average1Field: NSTextField? = nil
    private var average5Field: NSTextField? = nil
    private var average15Field: NSTextField? = nil
    private var frequencySection: NSStackView? = nil
    private var coresFreqField: NSTextField? = nil
    private var eCoresFreqField: NSTextField? = nil
    private var pCoresFreqField: NSTextField? = nil
    private var sCoresFreqField: NSTextField? = nil
    private var eCoresFreqColorView: NSView? = nil
    private var pCoresFreqColorView: NSView? = nil
    private var sCoresFreqColorView: NSView? = nil

    private var systemColorView: NSView? = nil
    private var userColorView: NSView? = nil
    private var idleColorView: NSView? = nil
    private var eCoresColorView: NSView? = nil
    private var pCoresColorView: NSView? = nil
    private var sCoresColorView: NSView? = nil

    private var lineChart: LineChartView? = nil
    private var columnChart: ColumnChartView? = nil
    private var circle: PieChartView? = nil

    private let processCache = PopupCache<[TopProcess]>()
    private let loadCache = PopupCache<CPU_Load>()
    private let temperatureCache = PopupCache<Double?>()
    weak var frequencyReader: FrequencyReader?
    private let limitCache = PopupCache<CPU_Limit>()
    private let averageCache = PopupCache<CPU_AverageLoad>()

    private var processes: ProcessesView? = nil
    private var lineChartScale: Scale = .none
    private var lineChartFixedScale: Double = 1

    private var systemColor: NSColor = .controlAccentColor
    private var userColor: NSColor = .controlAccentColor
    private var idleColor: NSColor = .controlAccentColor
    private var chartColor: NSColor = .controlAccentColor
    private var eCoresColor: NSColor = .controlAccentColor
    private var pCoresColor: NSColor = .controlAccentColor
    private var sCoresColor: NSColor = .controlAccentColor

    private var processesView: NSView? = nil

    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.title)_processes", defaultValue: 8)
    }
    private var processesHeight: CGFloat {
        (self.processHeight*CGFloat(self.numberOfProcesses)) + (self.numberOfProcesses == 0 ? 0 : Constants.Popup.separatorHeight + 22)
    }
    private var uptimeValue: String {
        let form = DateComponentsFormatter()
        form.maximumUnitCount = 2
        form.unitsStyle = .full
        form.allowedUnits = [.day, .hour, .minute]
        var value = localizedString("Unknown")
        if let bootDate = SystemKit.shared.device.bootDate {
            if let duration = form.string(from: bootDate, to: Date()) {
                value = duration
            }
        }
        return value
    }

    public init(_ module: ModuleType) {
        super.init(module, frame: NSRect(x: 0, y: 0, width: Constants.Popup.width, height: 0))

        self.spacing = 0
        self.orientation = .vertical

        self.reloadPreferences()
    }

    public override func reloadPreferences() {
        self.systemColor = popupColor("systemColor", .secondRed)
        self.userColor = popupColor("userColor", .secondBlue)
        self.idleColor = popupColor("idleColor", .lightGray)
        self.chartColor = popupColor("chartColor", .systemAccent)
        self.eCoresColor = popupColor("eCoresColor", .teal)
        self.pCoresColor = popupColor("pCoresColor", .indigo)
        self.sCoresColor = popupColor("sCoresColor", .orange)

        let history = Store.shared.int(key: "\(title)_lineChartHistory", defaultValue: 180)
        if history != chartHistory.capacity {
            chartHistory.resize(history)
            lineChart?.reinit(history)
        }
        lineChartScale = Scale.fromString(Store.shared.string(key: "\(title)_lineChartScale", defaultValue: Scale.none.key))
        lineChartFixedScale = Double(Store.shared.int(key: "\(title)_lineChartFixedScale", defaultValue: 100)) / 100
        guard contentLoaded else { return }
        lineChart?.setScale(lineChartScale, fixedScale: lineChartFixedScale)
        lineChart?.setColor(chartColor)
        systemColorView?.layer?.backgroundColor = systemColor.cgColor
        userColorView?.layer?.backgroundColor = userColor.cgColor
        idleColorView?.layer?.backgroundColor = idleColor.withAlphaComponent(0.5).cgColor
        eCoresColorView?.layer?.backgroundColor = eCoresColor.cgColor
        pCoresColorView?.layer?.backgroundColor = pCoresColor.cgColor
        sCoresColorView?.layer?.backgroundColor = sCoresColor.cgColor
        eCoresFreqColorView?.layer?.backgroundColor = eCoresColor.cgColor
        pCoresFreqColorView?.layer?.backgroundColor = pCoresColor.cgColor
        sCoresFreqColorView?.layer?.backgroundColor = sCoresColor.cgColor
        replay(loadCache, render: renderLoad)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func loadContent() {
        self.addSection(self.initDashboard())
        self.addSection(self.initChart())
        self.addSection(self.initDetails())
        self.addSection(self.initFrequency())
        self.addSection(self.initAverage())
        self.addSection(self.initProcesses())

        self.resizeToFitContent()
    }

    public override func unloadContent() {
        self.temperatureRow = nil
        self.frequencyRow = nil
        self.uptimeField = nil
        self.systemField = nil
        self.userField = nil
        self.idleField = nil
        self.shedulerLimitField = nil
        self.speedLimitField = nil
        self.eCoresField = nil
        self.pCoresField = nil
        self.sCoresField = nil
        self.average1Field = nil
        self.average5Field = nil
        self.average15Field = nil
        self.frequencySection = nil
        self.coresFreqField = nil
        self.eCoresFreqField = nil
        self.pCoresFreqField = nil
        self.sCoresFreqField = nil
        self.eCoresFreqColorView = nil
        self.pCoresFreqColorView = nil
        self.sCoresFreqColorView = nil
        self.systemColorView = nil
        self.userColorView = nil
        self.idleColorView = nil
        self.eCoresColorView = nil
        self.pCoresColorView = nil
        self.sCoresColorView = nil
        self.lineChart = nil
        self.columnChart = nil
        self.circle = nil
        self.processes = nil
        self.processesView = nil
    }

    public override func appear() {
        self.uptimeField?.stringValue = self.uptimeValue
        self.replay(self.loadCache, render: self.renderLoad)
        self.replay(self.temperatureCache, render: self.renderTemperature)
        if let reading = self.frequencyReader?.value {
            self.renderFrequency(reading)
        }
        self.replay(self.limitCache, render: self.renderLimit)
        self.replay(self.averageCache, render: self.renderAverage)
        self.replay(self.processCache, render: self.renderProcesses)
    }

    public override func disappear() {
        self.processes?.setLock(false)
    }

    // MARK: - Views

    private func initDashboard() -> NSView {
        let view: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: Constants.Popup.dashboardHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        view.orientation = .horizontal
        view.distribution = .fillEqually
        view.spacing = Constants.Popup.margins
        view.edgeInsets = .init(top: Constants.Popup.margins, left: Constants.Popup.margins, bottom: Constants.Popup.margins, right: Constants.Popup.margins)

        let chart = PieChartView(drawValue: true, lineWidth: 10)
        chart.toolTip = localizedString("CPU usage")
        self.circle = chart

        let details = NSStackView()
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = Constants.Popup.spacing*2

        let temperature = PopupDashboardDetailsRow(
            icon: "thermometer.variable",
            title: localizedString("Temperature")
        )
        temperature.isHidden = true
        self.temperatureRow = temperature
        let frequency = PopupDashboardDetailsRow(
            icon: "waveform.path.ecg",
            title: localizedString("Frequency"),
            dafaultValue: "—"
        )
        frequency.isHidden = self.frequencyReader?.isSupported != true
        self.frequencyRow = frequency
        let uptime = PopupDashboardDetailsRow(
            icon: "clock",
            title: localizedString("Uptime"),
            dafaultValue: self.uptimeValue
        )
        self.uptimeField = uptime.valueView

        details.addArrangedSubview(temperature)
        details.addArrangedSubview(frequency)
        details.addArrangedSubview(uptime)

        view.addArrangedSubview(chart)
        view.addArrangedSubview(details)

        return view
    }

    private func initChart() -> NSView {
        let view = NSStackView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: 0))
        view.orientation = .vertical
        view.alignment = .centerX
        view.spacing = Constants.Popup.spacing

        let separator = separatorView(localizedString("Usage history"), origin: NSPoint(x: 0, y: 0), width: self.frame.width)
        view.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true

        let lineChart = LineChartView(color: self.chartColor, scale: self.lineChartScale, fixedScale: self.lineChartFixedScale, history: self.chartHistory)
        view.addArrangedSubview(lineChart)
        lineChart.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -2).isActive = true
        lineChart.heightAnchor.constraint(equalToConstant: 70).isActive = true
        self.lineChart = lineChart

        if let cores = SystemKit.shared.device.info.cpu?.logicalCores {
            let inset = Constants.Popup.spacing
            let chart = ColumnChartView(num: Int(cores))
            view.addArrangedSubview(chart)

            view.setCustomSpacing(view.spacing + inset, after: lineChart)
            view.edgeInsets.bottom = inset

            chart.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -2 * inset).isActive = true
            chart.heightAnchor.constraint(equalToConstant: 50 - 2 * inset).isActive = true

            self.columnChart = chart
        }

        return view
    }

    private func initDetails() -> NSView {
        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: self.detailsHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Details"), origin: NSPoint(
            x: 0,
            y: self.detailsHeight-Constants.Popup.separatorHeight
        ), width: self.frame.width)
        let container: NSStackView = NSStackView(frame: NSRect(x: 0, y: 0, width: view.frame.width, height: separator.frame.origin.y))
        container.orientation = .vertical
        container.spacing = 0

        (self.systemColorView, _, self.systemField) = popupWithColorRow(container, color: self.systemColor, title: "\(localizedString("System")):", value: "")
        (self.userColorView, _, self.userField) = popupWithColorRow(container, color: self.userColor, title: "\(localizedString("User")):", value: "")
        (self.idleColorView, _, self.idleField) = popupWithColorRow(container, color: self.idleColor.withAlphaComponent(0.5), title: "\(localizedString("Idle")):", value: "")

        if !isARM {
            self.shedulerLimitField = popupRow(container, title: "\(localizedString("Scheduler limit")):", value: "").1
            self.speedLimitField = popupRow(container, title: "\(localizedString("Speed limit")):", value: "").1
        }

        if SystemKit.shared.device.info.cpu?.eCores != nil {
            (self.eCoresColorView, _, self.eCoresField) = popupWithColorRow(container, color: self.eCoresColor, title: "\(localizedString("Efficiency cores")):", value: "")
        }
        if SystemKit.shared.device.info.cpu?.pCores != nil {
            (self.pCoresColorView, _, self.pCoresField) = popupWithColorRow(container, color: self.pCoresColor, title: "\(localizedString("Performance cores")):", value: "")
        }
        if SystemKit.shared.device.info.cpu?.sCores != nil {
            (self.sCoresColorView, _, self.sCoresField) = popupWithColorRow(container, color: self.sCoresColor, title: "\(localizedString("Super cores")):", value: "")
        }

        view.addSubview(separator)
        view.addSubview(container)

        return view
    }

    private func initFrequency() -> NSView {
        let container = NSStackView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: 0))
        container.orientation = .vertical
        container.alignment = .width
        container.spacing = 0
        // Keep the supported rows in the first layout even when a click
        // arrives while IOReport is still collecting its first sample.
        container.isHidden = self.frequencyReader?.isSupported != true
        self.frequencySection = container

        container.addArrangedSubview(separatorView(localizedString("Frequency"), width: self.frame.width))
        self.coresFreqField = popupRow(container, title: "\(localizedString("All cores")):", value: "—").1

        if isARM, let cpu = SystemKit.shared.device.info.cpu {
            if cpu.eCores != nil, cpu.eCoreFrequencies?.isEmpty == false {
                (self.eCoresFreqColorView, _, self.eCoresFreqField) = popupWithColorRow(container, color: self.eCoresColor, title: "\(localizedString("Efficiency cores")):", value: "—")
            }
            if cpu.pCores != nil, cpu.pCoreFrequencies?.isEmpty == false {
                (self.pCoresFreqColorView, _, self.pCoresFreqField) = popupWithColorRow(container, color: self.pCoresColor, title: "\(localizedString("Performance cores")):", value: "—")
            }
            if cpu.sCores != nil, cpu.sCoreFrequencies?.isEmpty == false {
                (self.sCoresFreqColorView, _, self.sCoresFreqField) = popupWithColorRow(container, color: self.sCoresColor, title: "\(localizedString("Super cores")):", value: "—")
            }
        }

        return container
    }

    private func initAverage() -> NSView {
        let view = NSStackView()
        view.orientation = .vertical
        view.spacing = Constants.Popup.spacing

        let separator = separatorView(localizedString("Average load"), width: self.frame.width)
        view.addArrangedSubview(separator)
        separator.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true

        let blocks = PopupValuesBlocks()
        self.average1Field = blocks.addBlock(title: localizedString("1 minute"))
        self.average5Field = blocks.addBlock(title: localizedString("5 minutes"))
        self.average15Field = blocks.addBlock(title: localizedString("15 minutes"))
        view.addArrangedSubview(blocks)
        blocks.widthAnchor.constraint(equalTo: view.widthAnchor).isActive = true

        return view
    }

    private func initProcesses() -> NSView {
        if self.numberOfProcesses == 0 {
            let v = NSView()
            v.heightAnchor.constraint(equalToConstant: 0).isActive = true
            self.processesView = v
            return v
        }

        let view: NSView = NSView(frame: NSRect(x: 0, y: 0, width: self.frame.width, height: self.processesHeight))
        view.heightAnchor.constraint(equalToConstant: view.bounds.height).isActive = true
        let separator = separatorView(localizedString("Top processes"), origin: NSPoint(x: 0, y: self.processesHeight-Constants.Popup.separatorHeight), width: self.frame.width)
        let container: ProcessesView = ProcessesView(
            frame: NSRect(x: 0, y: 0, width: self.frame.width, height: separator.frame.origin.y),
            values: [(localizedString("Usage"), nil)],
            n: self.numberOfProcesses
        )
        self.processes = container

        view.addSubview(separator)
        view.addSubview(container)

        self.processesView = view
        return view
    }

    // MARK: - Updates

    public func loadCallback(_ value: CPU_Load) {
        let date = Date()
        self.apply(value, to: self.loadCache, render: self.renderLoad)
        DispatchQueue.main.async {
            let sample = DoubleValue(value.totalUsage, at: date)
            self.chartHistory.append(sample)
            self.lineChart?.historyUpdated()
        }
    }

    private func renderLoad(_ value: CPU_Load) {
        self.systemField?.stringValue = "\(Int((value.systemLoad * 100).rounded()))%"
        self.userField?.stringValue = "\(Int((value.userLoad * 100).rounded()))%"
        self.idleField?.stringValue = "\(Int((value.idleLoad * 100).rounded()))%"

        self.circle?.toolTip = "\(localizedString("CPU usage")): \(Int((value.totalUsage * 100).rounded()))%"
        self.circle?.setValue(value.totalUsage, segments: [
            PopupColorValue(value.systemLoad, color: self.systemColor),
            PopupColorValue(value.userLoad, color: self.userColor)
        ], nonActiveSegmentColor: self.idleColor)

        if let field = self.eCoresField, let usage = value.usageECores {
            field.stringValue = "\(Int((usage * 100).rounded()))%"
        }
        if let field = self.pCoresField, let usage = value.usagePCores {
            field.stringValue = "\(Int((usage * 100).rounded()))%"
        }
        if let field = self.sCoresField, let usage = value.usageSCores {
            field.stringValue = "\(Int((usage * 100).rounded()))%"
        }

        var usagePerCore: [PopupColorValue] = []
        if let cores = SystemKit.shared.device.info.cpu?.cores, !cores.isEmpty {
            for i in 0..<value.usagePerCore.count {
                let core = cores.first(where: { $0.id == i })
                let color = core?.type == .efficiency ? self.eCoresColor : core?.type == .super ? self.sCoresColor : self.pCoresColor
                usagePerCore.append(PopupColorValue(value.usagePerCore[i], color: color))
            }
        } else {
            for i in 0..<value.usagePerCore.count {
                usagePerCore.append(PopupColorValue(value.usagePerCore[i], color: NSColor.systemBlue))
            }
        }
        // Both charts invalidate their layers in their setters. The history
        // plot updates separately once the new point has been appended.
        self.columnChart?.setValues(usagePerCore)
    }

    public func temperatureCallback(_ value: Double?) {
        self.apply(value, to: self.temperatureCache, render: self.renderTemperature)
    }

    private func renderTemperature(_ value: Double?) {
        guard let value, value.isFinite, value > 0 else {
            self.temperatureRow?.isHidden = true
            return
        }
        self.temperatureRow?.valueView.stringValue = temperature(value)
        self.temperatureRow?.isHidden = false
    }

    public func frequencyCallback(_ value: CPU_Frequency?) {
        if self.contentLoaded { self.renderFrequency(value) }
    }

    private func renderFrequency(_ value: CPU_Frequency?) {
        if let frequency = value?.value, frequency.isFinite, frequency > 0 {
            self.frequencyRow?.valueView.stringValue = "\((frequency/1000).rounded(toPlaces: 2)) GHz"
            self.frequencyRow?.isHidden = false
        } else {
            self.frequencyRow?.isHidden = true
        }

        guard let section = self.frequencySection else { return }
        let readings = [
            (self.coresFreqField, value?.value),
            (self.eCoresFreqField, value?.eCore),
            (self.pCoresFreqField, value?.pCore),
            (self.sCoresFreqField, value?.sCore)
        ]
        var hasReadings = false
        var resize = false
        for (field, frequency) in readings {
            guard let field, let row = field.superview else { continue }
            let hidden: Bool
            if let frequency, frequency.isFinite, frequency > 0 {
                field.stringValue = "\(Int(frequency)) MHz"
                hasReadings = true
                hidden = false
            } else {
                hidden = true
            }
            if row.isHidden != hidden {
                row.isHidden = hidden
                resize = true
            }
        }
        if section.isHidden == hasReadings {
            section.isHidden = !hasReadings
            resize = true
        }
        if resize {
            self.resizeToFitContent()
        }
    }

    public func processCallback(_ list: [TopProcess]?) {
        guard let list else { return }
        self.apply(list, to: self.processCache, render: self.renderProcesses)
    }

    private func renderProcesses(_ list: [TopProcess]) {
        self.processes?.update(list) { process in
            ["\(process.usage)%"]
        }
    }

    public func numberOfProcessesUpdated() {
        if self.processes?.count == self.numberOfProcesses { return }

        DispatchQueue.main.async(execute: {
            guard self.contentLoaded else { return }
            self.processesView?.removeFromSuperview()
            self.processesView = nil
            self.processes = nil
            self.addSection(self.initProcesses())
            self.processCache.initialized = false
            self.resizeToFitContent()
        })
    }

    public func limitCallback(_ value: CPU_Limit?) {
        guard let value else { return }
        self.apply(value, to: self.limitCache, render: self.renderLimit)
    }

    private func renderLimit(_ value: CPU_Limit) {
        self.shedulerLimitField?.stringValue = "\(value.scheduler)%"
        self.speedLimitField?.stringValue = "\(value.speed)%"
    }

    public func averageCallback(_ value: CPU_AverageLoad?) {
        guard let value else { return }
        self.apply(value, to: self.averageCache, render: self.renderAverage)
    }

    private func renderAverage(_ value: CPU_AverageLoad) {
        self.average1Field?.stringValue = "\(value.load1)"
        self.average5Field?.stringValue = "\(value.load5)"
        self.average15Field?.stringValue = "\(value.load15)"
    }
}
