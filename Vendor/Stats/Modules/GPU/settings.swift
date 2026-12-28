//
//  settings.swift
//  GPU
//
//  Created by Serhiy Mytrovtsiy on 17/08/2020.
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Cocoa
import Kit

internal final class Settings: NSStackView, Settings_v, NSTextFieldDelegate {
    private let title: String
    private var updateIntervalValue: Int
    private var updateTopIntervalValue: Int
    private var numberOfProcesses: Int
    private(set) var selectedGPU: String
    private(set) var showTypeValue: Bool
    private(set) var textValue: String

    var selectedGPUHandler: () -> Void = {}
    var callback: () -> Void = {}
    var callbackWhenUpdateNumberOfProcesses: () -> Void = {}
    var setInterval: (Int) -> Void = { _ in }
    var setTopInterval: (Int) -> Void = { _ in }

    private struct Device: Equatable {
        let id: String
        let name: String
    }
    private var devices: [Device] = []
    private weak var button: NSPopUpButton?
    private weak var processSection: PreferencesSection?

    init(_ module: ModuleType) {
        self.title = module.stringValue
        self.selectedGPU = Store.shared.string(key: "\(title)_gpu", defaultValue: "automatic")
        self.updateIntervalValue = Store.shared.int(key: "\(title)_updateInterval", defaultValue: 1)
        self.updateTopIntervalValue = Store.shared.int(key: "\(title)_updateTopInterval", defaultValue: 1)
        self.numberOfProcesses = Store.shared.int(key: "\(title)_processes", defaultValue: 8)
        self.showTypeValue = Store.shared.bool(key: "\(title)_showType", defaultValue: false)
        self.textValue = Store.shared.string(key: "\(title)_textWidgetValue", defaultValue: "$usage - $fps")

        super.init(frame: .zero)
        self.orientation = .vertical
        self.spacing = Constants.Settings.margin
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func load(widgets: [widget_t]) {
        self.subviews.forEach { $0.removeFromSuperview() }

        let button = self.selectView(action: #selector(handleSelection), items: [], selected: "")
        self.button = button
        updateMenu()
        var rows = [
            PreferencesRow(localizedString("GPU to show"), component: button),
            PreferencesRow(localizedString("Update interval"), component: self.selectView(
                action: #selector(changeUpdateInterval), items: ReaderUpdateIntervals, selected: "\(updateIntervalValue)"
            ))
        ]
        #if arch(x86_64)
        if widgets.contains(.mini) {
            rows.append(PreferencesRow(localizedString("Show GPU type"), component: self.switchView(
                action: #selector(toggleShowType), state: showTypeValue
            )))
        }
        #endif
        let collection = PreferencesSection(group: "Data collection", rows)
        self.addArrangedSubview(collection)

        #if arch(arm64)
        collection.setFooter(localizedString("ANE utilization is estimated from power. FPS counts display swaps across all displays."))
        let processes = PreferencesSection(group: "Top processes", [
            PreferencesRow(localizedString("Process update interval"), component: self.selectView(
                action: #selector(changeUpdateTopInterval), items: ReaderUpdateIntervals, selected: "\(updateTopIntervalValue)"
            )),
            self.processCountRow(numberOfProcesses, action: #selector(changeNumberOfProcesses))
        ])
        self.addArrangedSubview(processes)
        processSection = processes
        updateProcessSummary()
        #endif
    }

    func widgetSettings(for type: widget_t) -> NSView? {
        guard type == .text else { return nil }
        let field = NSTextField(string: textValue)
        field.delegate = self
        field.placeholderString = "$usage - $fps"
        field.widthAnchor.constraint(equalToConstant: 216).isActive = true
        field.usesSingleLineMode = true
        let section = PreferencesSection(group: "Text widget", [
            PreferencesRow(localizedString("Text widget value"), component: field)
        ])
        section.setFooter("$usage   $render   $tiler   $ane   $memory   $fps")
        return section
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        textValue = field.stringValue.isEmpty ? "$usage - $fps" : field.stringValue
        Store.shared.set(key: "\(title)_textWidgetValue", value: textValue)
        callback()
    }

    func setList(_ gpus: [GPU_Info]) {
        let devices = gpus.map { Device(id: $0.id, name: $0.model) }
        guard devices != self.devices else { return }
        self.devices = devices
        updateMenu()
    }

    private func updateMenu() {
        guard let button else { return }
        button.removeAllItems()
        button.addItem(withTitle: localizedString("Automatic"))
        button.lastItem?.representedObject = "automatic"
        if !devices.isEmpty { button.menu?.addItem(.separator()) }
        for device in devices {
            let matches = devices.filter { $0.name == device.name }
            let index = matches.firstIndex(of: device) ?? 0
            let title = matches.count > 1 ? "\(device.name) #\(index + 1)" : device.name
            button.addItem(withTitle: title)
            button.lastItem?.representedObject = device.id
        }
        let selected = button.indexOfItem(withRepresentedObject: selectedGPU)
        button.selectItem(at: selected >= 0 ? selected : 0)
    }

    private func updateProcessSummary() {
        processSection?.setFooter(numberOfProcesses == 0
            ? localizedString("The process list is hidden in the popup.")
            : localizedString("The popup lists the %0 processes using the most GPU time.", String(numberOfProcesses)))
    }

    @objc private func changeUpdateInterval(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let value = Int(key) else { return }
        updateIntervalValue = value
        Store.shared.set(key: "\(title)_updateInterval", value: value)
        setInterval(value)
    }

    @objc private func handleSelection(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String else { return }
        selectedGPU = key
        Store.shared.set(key: "\(title)_gpu", value: key)
        selectedGPUHandler()
    }

    @objc private func changeUpdateTopInterval(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let value = Int(key) else { return }
        updateTopIntervalValue = value
        Store.shared.set(key: "\(title)_updateTopInterval", value: value)
        setTopInterval(value)
    }

    @objc private func changeNumberOfProcesses(_ sender: NSPopUpButton) {
        guard let key = sender.selectedItem?.representedObject as? String, let value = Int(key) else { return }
        numberOfProcesses = value
        Store.shared.set(key: "\(title)_processes", value: value)
        updateProcessSummary()
        callbackWhenUpdateNumberOfProcesses()
    }

    @objc private func toggleShowType(_ sender: NSControl) {
        showTypeValue = controlState(sender)
        Store.shared.set(key: "\(title)_showType", value: showTypeValue)
        callback()
    }
}
