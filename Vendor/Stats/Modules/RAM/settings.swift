//
//  settings.swift
//  Memory
//
//  Created by Serhiy Mytrovtsiy on 11/07/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal class Settings: NSStackView, Settings_v {
    private var updateIntervalValue: Int = 1
    private var updateTopIntervalValue: Int = 1
    private var numberOfProcesses: Int = 8
    private var combinedProcessesState: Bool = false

    private let title: String
    private weak var processSection: PreferencesSection?

    public var callback: (() -> Void) = {}
    public var callbackWhenUpdateNumberOfProcesses: (() -> Void) = {}
    public var setInterval: ((_ value: Int) -> Void) = {_ in }
    public var setTopInterval: ((_ value: Int) -> Void) = {_ in }

    public init(_ module: ModuleType) {
        self.title = module.stringValue
        self.updateIntervalValue = Store.shared.int(key: "\(self.title)_updateInterval", defaultValue: self.updateIntervalValue)
        self.updateTopIntervalValue = Store.shared.int(key: "\(self.title)_updateTopInterval", defaultValue: self.updateTopIntervalValue)
        self.numberOfProcesses = Store.shared.int(key: "\(self.title)_processes", defaultValue: self.numberOfProcesses)
        self.combinedProcessesState = Store.shared.bool(key: "\(self.title)_combinedProcesses", defaultValue: self.combinedProcessesState)

        super.init(frame: NSRect.zero)

        self.orientation = .vertical
        self.spacing = Constants.Settings.margin
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func load(widgets: [widget_t]) {
        self.subviews.forEach{ $0.removeFromSuperview() }

        self.addArrangedSubview(PreferencesSection(group: "Data collection", [
            PreferencesRow(localizedString("Memory usage update interval"), component: self.selectView(
                action: #selector(self.changeUpdateInterval),
                items: ReaderUpdateIntervals,
                selected: "\(self.updateIntervalValue)"
            ))
        ]))

        let processes = PreferencesSection(group: "Top processes", [
            PreferencesRow(localizedString("Process update interval"), component: self.selectView(
                action: #selector(self.changeUpdateTopInterval),
                items: ReaderUpdateIntervals,
                selected: "\(self.updateTopIntervalValue)"
            )),
            self.processCountRow(self.numberOfProcesses, action: #selector(self.changeNumberOfProcesses)),
            PreferencesRow(localizedString("Combine processes from the same app"), component: self.switchView(
                action: #selector(self.toggleCombinedProcesses),
                state: self.combinedProcessesState
            ))
        ])
        self.addArrangedSubview(processes)
        self.processSection = processes
        self.updateProcessSummary()
    }

    private func updateProcessSummary() {
        self.processSection?.setFooter(self.numberOfProcesses == 0
            ? localizedString("The process list is hidden in the popup.")
            : localizedString("The popup shows up to %0 processes with the highest memory use. macOS may restrict access to some system processes.", String(self.numberOfProcesses)))
    }

    @objc private func changeUpdateInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.updateIntervalValue = value
        Store.shared.set(key: "\(self.title)_updateInterval", value: value)
        self.setInterval(value)
    }
    @objc private func changeUpdateTopInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.updateTopIntervalValue = value
        Store.shared.set(key: "\(self.title)_updateTopInterval", value: value)
        self.setTopInterval(value)
    }
    @objc private func changeNumberOfProcesses(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String, let value = Int(key) {
            self.numberOfProcesses = value
            Store.shared.set(key: "\(self.title)_processes", value: value)
            self.updateProcessSummary()
            self.callbackWhenUpdateNumberOfProcesses()
        }
    }
    @objc private func toggleCombinedProcesses(_ sender: NSControl) {
        self.combinedProcessesState = controlState(sender)
        Store.shared.set(key: "\(self.title)_combinedProcesses", value: self.combinedProcessesState)
        self.callback()
    }

}
