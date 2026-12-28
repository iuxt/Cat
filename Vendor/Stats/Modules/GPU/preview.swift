//
//  preview.swift
//  Stats
//
//  Created by Serhiy Mytrovtsiy on 11/04/2026
//  Using Swift 6.0
//  Running on macOS 26.4
//
//  Copyright © 2026 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal final class Preview: PreviewWrapper {
    private var latestProcesses: [TopProcess]?
    private var latestLoad: GPU_Info?
    private var hasSample = false
    private let utilizationHistory = LineChartData(capacity: 600)
    private let aneHistory = LineChartData(capacity: 600)
    private let memoryHistory = LineChartData(capacity: 600)
    private let fpsHistory = LineChartData(capacity: 600)

    private var initializedProcesses: Bool = false
    private var processes: ProcessesView? = nil
    private var processesSection: PreferencesSection? = nil

    private var numberOfProcesses: Int {
        Store.shared.int(key: "\(self.module.stringValue)_processes", defaultValue: 8)
    }

    private var circle: PieChartView? = nil
    private var bar: BarChartView? = nil

    private var modelField: NSTextField?
    private var coresField: NSTextField?
    private var memoryField: NSTextField? = nil
    private var aneField: NSTextField? = nil
    private var fpsField: NSTextField? = nil

    private var utilizationLineChart: LineChartView? = nil
    private var aneLineChart: LineChartView? = nil
    private var memoryLineChart: LineChartView? = nil
    private var fpsLineChart: LineChartView? = nil
    private var historyControl: PreviewHistoryControl? = nil

    public init(_ module: ModuleType) {
        super.init(type: module)
    }

    public override func summary(history: PreviewHistory?) -> PreviewSummary? {
        if hasSample && latestLoad == nil { return nil }
        let reading = latestLoad.map { gpu in
            PreviewSummary.Reading.usage(gpu.utilization, [
                (localizedString("Usage"), gpu.utilization, .systemBlue),
                (localizedString("Idle"), 1 - gpu.utilization, .lightGray)
            ])
        }
        let points = history?.points("\(latestLoad?.id ?? "").utilization") ?? utilizationHistory.snapshot()
        return PreviewSummary(reading: reading, primary: (points, .controlAccentColor))
    }

    public override func loadContent() {
        self.addArrangedSubview(PreferencesSection([self.quickView()]))

        let (historyView, historyChart) = self.historyView(self.utilizationHistory, title: localizedString("GPU utilization"))
        self.utilizationLineChart = historyChart

        let (memoryHistoryView, memoryHistoryChart) = self.historyView(self.memoryHistory, title: localizedString("Memory usage"))
        memoryHistoryChart.setScale(.linear)
        memoryHistoryChart.setLegend(x: true, y: false)
        memoryHistoryChart.setToolTipFunc { v in
            return Units(bytes: Int64(v.value)).getReadableMemory(style: .memory)
        }
        self.memoryLineChart = memoryHistoryChart

        let firstSplitView = NSStackView()
        firstSplitView.orientation = .horizontal
        firstSplitView.distribution = .fillEqually
        firstSplitView.addArrangedSubview(historyView)
        firstSplitView.addArrangedSubview(memoryHistoryView)

        var charts: [NSView] = [firstSplitView]
        #if arch(arm64)
        let (aneHistoryView, aneHistoryChart) = self.historyView(self.aneHistory, title: localizedString("ANE utilization"))
        self.aneLineChart = aneHistoryChart

        // FPS can exceed 100 on high-refresh and multi-display systems.
        let (fpsHistoryView, fpsHistoryChart) = self.historyView(self.fpsHistory, title: "FPS")
        fpsHistoryChart.setScale(.linear)
        fpsHistoryChart.setLegend(x: true, y: false)
        fpsHistoryChart.setToolTipFunc { String(format: "%.0f fps", $0.value) }
        self.fpsLineChart = fpsHistoryChart

        let secondSplitView = NSStackView()
        secondSplitView.orientation = .horizontal
        secondSplitView.distribution = .fillEqually
        secondSplitView.addArrangedSubview(aneHistoryView)
        secondSplitView.addArrangedSubview(fpsHistoryView)
        charts.append(secondSplitView)
        #endif

        self.historyControl = PreviewHistoryControl(self.module, history: self.minutes) { [weak self] history in
            guard let self else { return }
            let id = self.latestLoad?.id ?? ""
            self.utilizationLineChart?.setHistory(history, field: "\(id).utilization")
            self.aneLineChart?.setHistory(history, field: "\(id).ane")
            self.memoryLineChart?.setHistory(history, field: "\(id).memory")
            self.fpsLineChart?.setHistory(history, field: "\(id).fps")
        }
        self.addArrangedSubview(PreferencesSection(title: localizedString("Usage history"), accessory: self.historyControl, charts))
        #if arch(arm64)
        self.addArrangedSubview(self.topProcesses())
        #endif

        self.renderLoad(self.latestLoad)
        if let list = self.latestProcesses { self.renderProcesses(list) }
    }

    public override func unloadContent() {
        self.processes?.setLock(false)
        self.arrangedSubviews.forEach { self.removeArrangedSubview($0) }
        self.subviews.forEach { $0.removeFromSuperview() }
        self.processes = nil
        self.processesSection = nil
        self.circle = nil
        self.bar = nil
        self.memoryField = nil
        self.aneField = nil
        self.fpsField = nil
        self.utilizationLineChart = nil
        self.aneLineChart = nil
        self.memoryLineChart = nil
        self.fpsLineChart = nil
        self.historyControl = nil
        self.modelField = nil
        self.coresField = nil
        self.initializedProcesses = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func quickView() -> NSView {
        let view = NSStackView()
        view.distribution = .fill
        view.orientation = .horizontal
        view.translatesAutoresizingMaskIntoConstraints = false
        view.heightAnchor.constraint(equalToConstant: 100).isActive = true
        view.edgeInsets = NSEdgeInsets(
            top: Constants.Settings.margin,
            left: Constants.Settings.margin,
            bottom: Constants.Settings.margin,
            right: Constants.Settings.margin
        )
        view.spacing = Constants.Settings.margin

        let circle = PieChartView(drawValue: true)
        circle.widthAnchor.constraint(equalToConstant: 90).isActive = true
        circle.toolTip = localizedString("GPU utilization")
        self.circle = circle

        let details: NSView = {
            let view = NSStackView()
            view.orientation = .vertical
            view.distribution = .fillEqually
            view.spacing = 2

            let title = NSStackView()
            let model = LabelField("", size: 13)
            self.modelField = model
            title.addArrangedSubview(model)
            title.addArrangedSubview(NSView())
            let cores = LabelField("", size: 11)
            self.coresField = cores
            title.addArrangedSubview(cores)

            let bar = BarChartView(size: 9, horizontal: true)
            self.bar = bar

            let levels = NSStackView()
            levels.orientation = .horizontal
            levels.distribution = .fill

            let leftSpacer = NSView()

            self.memoryField = previewRow(levels, space: false, title: "\(localizedString("Memory")):", value: "")
            levels.addArrangedSubview(leftSpacer)
            #if arch(arm64)
            self.aneField = previewRow(levels, space: false, title: "ANE:", value: "")
            let rightSpacer = NSView()
            levels.addArrangedSubview(rightSpacer)
            self.fpsField = previewRow(levels, space: false, title: "FPS:", value: "")

            leftSpacer.widthAnchor.constraint(equalTo: rightSpacer.widthAnchor).isActive = true
            #endif
            self.memoryField?.widthAnchor.constraint(equalToConstant: 80).isActive = true
            self.aneField?.widthAnchor.constraint(equalToConstant: 40).isActive = true
            self.fpsField?.widthAnchor.constraint(equalToConstant: 32).isActive = true
            [self.memoryField, self.aneField, self.fpsField].forEach { $0?.alignment = .natural }

            view.addArrangedSubview(title)
            view.addArrangedSubview(bar)
            view.addArrangedSubview(levels)

            return view
        }()

        view.addArrangedSubview(circle)
        view.addArrangedSubview(details)

        return view
    }

    private func historyView(_ history: LineChartData, title: String) -> (NSView, LineChartView) {
        let view: NSStackView = NSStackView()
        view.orientation = .vertical
        view.distribution = .fill
        view.spacing = Constants.Settings.margin
        view.addArrangedSubview(LabelField(title))

        let chart = LineChartView(history: history)
        chart.heightAnchor.constraint(equalToConstant: 140).isActive = true
        chart.setLegend(x: true, y: true)
        view.addArrangedSubview(chart)

        return (view, chart)
    }

    private func topProcesses() -> NSView {
        let view = ProcessesView(
            values: [(localizedString("Usage"), nil)],
            n: self.numberOfProcesses,
            showPID: true,
            showChart: true
        )
        self.processes = view

        let section = PreferencesSection(title: localizedString("Top processes"), [view])
        section.isHidden = self.numberOfProcesses == 0
        self.processesSection = section

        return section
    }

    public func numberOfProcessesUpdated() {
        self.processes?.setLock(false)
        self.processes?.setNumberOfProcesses(self.numberOfProcesses)
        self.processesSection?.isHidden = self.numberOfProcesses == 0
        self.initializedProcesses = false
    }

    public func processCallback(_ list: [TopProcess]?) {
        guard let list else { return }

        self.latestProcesses = list
        guard self.contentLoaded else { return }
        self.renderProcesses(list)
    }

    private func renderProcesses(_ list: [TopProcess]) {
        guard (self.window?.isVisible ?? false) || !self.initializedProcesses, let view = self.processes else { return }

        for i in 0..<view.count {
            if list.indices.contains(i) {
                let process = list[i]
                view.set(i, process, [String(format: "%.1f%%", process.usage)], usage: ColorValue(min(process.usage / 100, 1), color: .systemBlue))
            } else {
                view.set(i, nil, [])
            }
        }
        self.initializedProcesses = true
    }

    func record(_ sample: GPUSample) {
        var fields: [String: Double] = [:]
        for gpu in sample.devices {
            fields["\(gpu.id).utilization"] = gpu.utilization
            fields["\(gpu.id).ane"] = gpu.aneUtilization
            fields["\(gpu.id).memory"] = gpu.memory
            fields["\(gpu.id).fps"] = gpu.fps
        }
        minutes.append(fields, at: sample.date)
    }

    func loadCallback(_ value: GPU_Info?, at date: Date) {
        let changed = latestLoad?.id != value?.id
        latestLoad = value
        hasSample = true
        historyControl?.updateHistory(refresh: changed)

        if changed {
            [utilizationHistory, aneHistory, memoryHistory, fpsHistory].forEach { $0.clear() }
        }
        if let value {
            utilizationHistory.append(DoubleValue(value.utilization, at: date))
            if let ane = value.aneUtilization { aneHistory.append(DoubleValue(ane, at: date)) }
            if let memory = value.memory { memoryHistory.append(DoubleValue(memory, at: date)) }
            if let fps = value.fps { fpsHistory.append(DoubleValue(fps, at: date)) }
        }
        guard contentLoaded else { return }
        [utilizationLineChart, aneLineChart, memoryLineChart, fpsLineChart].forEach { $0?.historyUpdated() }
        renderLoad(value)
    }

    private func renderLoad(_ value: GPU_Info?) {
        modelField?.stringValue = value?.model ?? localizedString("Unknown")
        coresField?.stringValue = value?.cores.map { localizedString("Number of cores", String($0)) } ?? ""
        circle?.toolTip = "\(localizedString("GPU utilization")): \(value?.usageText ?? "n/a")"
        circle?.setValue(value?.utilization ?? 0)
        circle?.setText(value == nil ? "n/a" : nil)
        bar?.setValue(ColorValue(value?.utilization ?? 0, color: .systemBlue))
        memoryField?.stringValue = value?.memoryText ?? "n/a"
        aneField?.stringValue = value?.aneText ?? "n/a"
        fpsField?.stringValue = value?.fpsText ?? "n/a"
    }
}
