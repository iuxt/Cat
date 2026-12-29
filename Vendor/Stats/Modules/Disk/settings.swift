//
//  settings.swift
//  Disk
//
//  Created by Serhiy Mytrovtsiy on 12/05/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal class Settings: NSStackView, Settings_v {
    private let title: String

    private var removableState: Bool = false
    private var updateIntervalValue: Int = 1
    private var updateSMARTIntervalValue: Int = 30
    private var numberOfProcesses: Int = 5
    private var SMARTState: Bool = true
    private var ATASMARTState: Bool = false

    public var selectedDiskHandler: (String) -> Void = { _ in }
    public var callback: (() -> Void) = {}
    public var setInterval: ((_ value: Int) -> Void) = {_ in }
    public var setSMARTInterval: ((_ value: Int) -> Void) = {_ in }
    public var callbackWhenUpdateNumberOfProcesses: (() -> Void) = {}

    private var selectedDiskID: String?
    private weak var button: NSPopUpButton?
    private weak var healthSection: PreferencesSection?

    private var list: [(id: String, name: String)] = []

    public init(_ module: ModuleType) {
        self.title = module.stringValue

        self.removableState = Store.shared.bool(key: "\(self.title)_removable", defaultValue: self.removableState)
        self.updateIntervalValue = Store.shared.int(key: "\(self.title)_updateInterval", defaultValue: self.updateIntervalValue)
        self.updateSMARTIntervalValue = Store.shared.int(key: "\(self.title)_updateSMARTInterval", defaultValue: self.updateSMARTIntervalValue)
        self.numberOfProcesses = Store.shared.int(key: "\(self.title)_processes", defaultValue: self.numberOfProcesses)
        self.SMARTState = Store.shared.bool(key: "\(self.title)_SMART", defaultValue: self.SMARTState)
        self.ATASMARTState = Store.shared.bool(key: "\(self.title)_ATASMART", defaultValue: self.ATASMARTState)

        super.init(frame: NSRect.zero)

        self.orientation = .vertical
        self.spacing = Constants.Settings.margin
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func load(widgets: [widget_t]) {
        self.subviews.forEach{ $0.removeFromSuperview() }

        let button = self.selectView(action: #selector(self.handleSelection), items: [], selected: "")
        self.button = button
        self.updateDiskSelector()
        self.addArrangedSubview(PreferencesSection(group: "Disk monitoring", [
            PreferencesRow(localizedString("Disk to monitor"), component: button),
            PreferencesRow(localizedString("Show removable disks"), component: self.switchView(
                action: #selector(self.toggleRemovable),
                state: self.removableState
            )),
            PreferencesRow(localizedString("Capacity update interval"), component: self.selectView(
                action: #selector(self.changeUpdateInterval),
                items: ReaderUpdateIntervals,
                selected: "\(self.updateIntervalValue)"
            ))
        ]))

        self.addArrangedSubview(PreferencesSection(group: "Top processes", [
            self.processCountRow(self.numberOfProcesses, action: #selector(self.changeNumberOfProcesses))
        ]))

        let health = PreferencesSection(group: "Disk health", [
            PreferencesRow(localizedString("Read SMART data"), component: self.switchView(
                action: #selector(self.toggleSMART),
                state: self.SMARTState
            )),
            PreferencesRow(localizedString("Update interval"), component: self.selectView(
                action: #selector(self.changeSMARTUpdateInterval),
                items: ReaderUpdateIntervals,
                selected: "\(self.updateSMARTIntervalValue)"
            )),
            PreferencesRow("ATA SMART", component: self.switchView(
                action: #selector(self.toggleATASMART),
                state: self.ATASMARTState
            ))
        ])
        self.addArrangedSubview(health)
        self.healthSection = health
        self.updateHealthSettings()
    }

    private func updateHealthSettings() {
        self.healthSection?.setRowVisibility(1, newState: self.SMARTState)
        self.healthSection?.setRowVisibility(2, newState: self.SMARTState)
    }

    internal func setList(_ list: Disks, mainDiskID: String?) {
        let items = list.array.map { (id: $0.uuid, name: $0.mediaName) }
        guard self.selectedDiskID != mainDiskID || !self.list.elementsEqual(items, by: ==) else { return }
        self.selectedDiskID = mainDiskID
        self.list = items
        self.updateDiskSelector()
    }

    private func updateDiskSelector() {
        guard let button = self.button else { return }
        button.removeAllItems()
        for disk in self.list {
            let item = NSMenuItem(title: disk.name, action: nil, keyEquivalent: "")
            item.representedObject = disk.id
            button.menu?.addItem(item)
        }
        button.select(button.itemArray.first { ($0.representedObject as? String) == self.selectedDiskID })
    }

    @objc private func changeNumberOfProcesses(_ sender: NSMenuItem) {
        if let key = sender.representedObject as? String, let value = Int(key) {
            self.numberOfProcesses = value
            Store.shared.set(key: "\(self.title)_processes", value: value)
            self.callbackWhenUpdateNumberOfProcesses()
        }
    }
    @objc private func handleSelection(_ sender: NSPopUpButton) {
        guard let id = sender.selectedItem?.representedObject as? String else { return }
        self.selectedDiskID = id
        self.selectedDiskHandler(id)
    }
    @objc private func toggleRemovable(_ sender: NSControl) {
        self.removableState = controlState(sender)
        Store.shared.set(key: "\(self.title)_removable", value: self.removableState)
        self.callback()
    }
    @objc private func changeUpdateInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.setUpdateInterval(value: value)
    }
    @objc private func changeSMARTUpdateInterval(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String, let value = Int(key) else { return }
        self.updateSMARTIntervalValue = value
        Store.shared.set(key: "\(self.title)_updateSMARTInterval", value: value)
        self.setSMARTInterval(value)
    }
    public func setUpdateInterval(value: Int) {
        self.updateIntervalValue = value
        Store.shared.set(key: "\(self.title)_updateInterval", value: value)
        self.setInterval(value)
    }

    @objc private func toggleSMART(_ sender: NSControl) {
        self.SMARTState = controlState(sender)
        self.updateHealthSettings()
        Store.shared.set(key: "\(self.title)_SMART", value: self.SMARTState)
        self.callback()
    }
    @objc private func toggleATASMART(_ sender: NSControl) {
        self.ATASMARTState = controlState(sender)
        Store.shared.set(key: "\(self.title)_ATASMART", value: self.ATASMARTState)
        self.callback()
    }

}
