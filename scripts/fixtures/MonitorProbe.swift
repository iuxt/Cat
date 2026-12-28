import AppKit
import Kit
import SwiftUI

// Stand-ins for the Cat host. The monitor service and framework code are real.
extension UserDefaults {
    static var group: UserDefaults { .standard }
}

extension Notification.Name {
    static let openSettingsRequested = Notification.Name("Cat.openSettingsRequested")
}

extension EnvironmentValues {
    @Entry var isSettingsPageActive = true
}

private struct MonitorSettingsProbe: View {
    let kind: ResourceMonitorKind
    @State private var pane = MonitorSettingsPane.module

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ResourceMonitorSettingsView(kind: kind, showPreview: true, pane: $pane)
            }
            .padding(24)
        }
        .toggleStyle(.switch)
    }
}

extension NSView {
    var descendants: [NSView] { [self] + subviews.flatMap { $0.descendants } }
}

@main
@MainActor
struct MonitorProbe {
    static func wait(_ duration: Double = 0.2) {
        RunLoop.main.run(until: Date().addingTimeInterval(duration))
    }

    static var panels: [PopupWindow] {
        NSApp.windows.compactMap { $0 as? PopupWindow }.filter(\.isVisible)
    }

    static func checkChart(_ module: Kit.Module, width: CGFloat) {
        let widget = module.menuBar.activeWidgets.first!
        let button = widget.menuBarItem!.button!
        let frame = widget.item.frame
        precondition(frame.width == width && frame.height == NSStatusBar.system.thickness - 4)
        precondition(button.bounds.contains(frame), "\(module.name) clipped: \(frame) inside \(button.bounds)")
        precondition(frame.midY == button.bounds.midY)
    }

    static func checkSettingsPreview(_ module: Kit.Module, kind: ResourceMonitorKind) {
        let preview = module.preview
        precondition(!preview.contentLoaded && preview.window == nil)
        for hours in PreviewHistoryControl.ranges {
            let summary = preview.summary(hours: hours, at: Date())!
            precondition(summary.reading != nil, "Missing \(kind) reading")
            let series = [summary.primary, summary.secondary].compactMap { $0 }
            precondition(series.count == (kind == .network || kind == .disk ? 2 : 1))
            for line in series {
                if hours > 0 { precondition(line.points.count == hours * 60) }
                precondition(line.points.contains { $0?.value.isFinite == true }, "Missing \(kind) history")
            }
        }
        precondition(!preview.contentLoaded)
    }

    static func button(_ panel: PopupWindow, _ action: String) -> NSButton {
        let buttons = panel.contentView!.descendants.compactMap { $0 as? NSButton }
        guard let button = buttons.first(where: { $0.action.map(NSStringFromSelector) == action }) else {
            fatalError("Missing \(action) in \(panel.title)")
        }
        return button
    }

    static func checkPopupShortcut(_ view: NSView, in host: NSWindow) {
        let visible = view.descendants.compactMap { $0 as? KeyboardShartcutView }.filter {
            $0.window === host && !$0.isHiddenOrHasHiddenAncestor
        }
        precondition(visible.count == 1, "Expected one visible popup shortcut recorder")
        let button = visible[0].descendants.compactMap { $0 as? NSButton }.first!
        let label = visible[0].descendants.compactMap { $0 as? NSTextField }.first!
        func tap(_ action: String) {
            precondition(button.isEnabled && button.action.map(NSStringFromSelector) == action)
            button.performClick(nil)
        }
        func typeKey(_ flags: NSEvent.ModifierFlags) {
            // Send only to this probe's settings window. No system-wide keystrokes.
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                        timestamp: 0, windowNumber: host.windowNumber, context: nil,
                                        characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
            precondition(event.window === host)
            NSApp.sendEvent(event)
        }

        tap("startListening")
        precondition(label.stringValue == localizedString("Listening..."))
        typeKey([])
        precondition(label.stringValue == localizedString("Unavailable"))
        typeKey([.control, .shift, .command, .option])
        tap("stopListening")
        let matches = ResourceMonitorKind.allCases.map { "\($0.rawValue)_popup_keyboardShortcut" }.filter {
            Kit.Store.shared.array(key: $0, defaultValue: []) as? [UInt16] == [59, 60, 55, 58, 6]
        }
        precondition(matches.count == 1, "Only the selected module should save the shortcut")

        // Stats clears a shortcut when recording is stopped without pressing a key.
        tap("startListening")
        tap("stopListening")
        precondition(label.stringValue == localizedString("Disabled"))
        precondition(Kit.Store.shared.array(key: matches[0], defaultValue: []).isEmpty)
    }

    static func checkSpeedOptions(_ controls: NSView, service: ResourceMonitorService) {
        let icon = controls.descendants.compactMap { $0 as? NSPopUpButton }.first {
            $0.action.map(NSStringFromSelector) == "toggleIcon:"
        }!
        let speed = controls.descendants.compactMap { $0 as? NSSwitch }.first {
            $0.action.map(NSStringFromSelector) == "toggleValue:"
        }!
        func selectIcon(_ key: String) {
            icon.select(icon.itemArray.first { $0.representedObject as? String == key }!)
            icon.sendAction(icon.action, to: icon.target)
            wait()
        }
        let expanded = controls.bounds.height
        selectIcon("none")
        precondition(controls.bounds.height < expanded && speed.state == .on)
        speed.state = .off
        speed.sendAction(speed.action, to: speed.target)
        wait()
        precondition(icon.selectedItem?.representedObject as? String == "dots")
        precondition(Kit.Store.shared.string(key: "Network_speed_icon", defaultValue: "") == "dots")
        precondition(service.chartPreview(for: .network)!.size.width > 0)
        selectIcon("none")
        precondition(speed.state == .on && Kit.Store.shared.bool(key: "Network_speed_value", defaultValue: false))
        selectIcon("dots")
        precondition(controls.bounds.height == expanded)
    }

    static func checkSettings(_ kind: ResourceMonitorKind, service: ResourceMonitorService) {
        let module = service.module(for: kind)!
        let view = NSHostingView(rootView: MonitorSettingsProbe(kind: kind).environmentObject(service))
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 650),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        host.center()
        host.makeKeyAndOrderFront(nil)
        defer { host.close() }
        wait()
        host.layoutIfNeeded()
        let tabs = view.descendants.compactMap { $0 as? NSSegmentedControl }.first!
        precondition(tabs.segmentCount == 3)
        if kind == .disk {
            let disk = module.settingsView(for: 0)!
            let toggle = disk.descendants.compactMap { $0 as? NSSwitch }.first {
                $0.action.map(NSStringFromSelector) == "toggleSMART:"
            }!
            let expanded = disk.bounds.height
            for enabled in [false, true] {
                toggle.state = enabled ? .on : .off
                toggle.sendAction(toggle.action, to: toggle.target)
                wait()
                host.layoutIfNeeded()
                precondition(abs(disk.fittingSize.height - disk.bounds.height) < 2)
                precondition(enabled ? disk.bounds.height == expanded : disk.bounds.height < expanded)
            }
        }
        for index in [0, 1, 2, 0] {
            tabs.selectedSegment = index
            tabs.sendAction(tabs.action, to: tabs.target)
            wait(0.15)
            host.layoutIfNeeded()
            let controls = module.settingsView(for: index)!
            precondition(controls.window === host && !controls.isHiddenOrHasHiddenAncestor)
            precondition(controls.bounds.width > 540 && controls.bounds.height > 40)
            precondition(abs(controls.fittingSize.height - controls.bounds.height) < 2, "Clipped settings for \(kind) \(index)")
            if kind == .network && index == 1 { checkSpeedOptions(controls, service: service) }
            if index == 2 { checkPopupShortcut(view, in: host) }
        }
        service.setEnabled(false, for: kind)
        wait()
        precondition(module.settingsView(for: 0)?.window == nil)
        service.setEnabled(true, for: kind)
        wait()
        precondition(module.settingsView(for: 0)?.window === host)
    }

    static func checkCPUInteractions(_ panel: PopupWindow) {
        let content = panel.contentView!.descendants
        let chart = content.compactMap { $0 as? LineChartView }.first!
        let point = chart.convert(NSPoint(x: chart.bounds.midX, y: chart.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                               clickCount: 1, pressure: 0)!
        }
        chart.mouseMoved(with: event(.mouseMoved))
        chart.mouseDown(with: event(.leftMouseDown))
        chart.displayIfNeeded()
        chart.mouseUp(with: event(.leftMouseUp))
        chart.mouseExited(with: event(.mouseMoved))

        // Click the row itself twice. Never send the process action.
        let rows = content.compactMap { $0 as? ProcessView }
        for _ in 0..<20 {
            for row in rows {
                let action = row.descendants.compactMap { $0 as? NSButton }.first {
                    $0.action.map(NSStringFromSelector) == "kill" && $0.isEnabled
                }
                guard let action else { continue }
                row.mouseDown(with: event(.leftMouseDown))
                precondition(!action.isHidden)
                row.mouseDown(with: event(.leftMouseDown))
                precondition(action.isHidden)
                print("PASS history hover and process row lock")
                return
            }
            wait(0.1)
        }
        fatalError("No populated CPU process rows")
    }

    static func main() {
        let id = Bundle.main.bundleIdentifier!
        precondition(id.hasPrefix("iuxt.cat.monitortest."))
        defer {
            UserDefaults.standard.removePersistentDomain(forName: id)
            UserDefaults.standard.removePersistentDomain(forName: id + ".resource-monitor")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        // Mirror SwiftUI's main menu. Without it, AppKit reports no menu bar
        // height and a tall menu bar can go undetected on a notched display.
        app.mainMenu = NSMenu(title: "Main Menu")
        app.mainMenu?.addItem(withTitle: "Cat", action: nil, keyEquivalent: "")
        app.finishLaunching()
        var modules: [ResourceMonitorKind: Kit.Module] = [:]
        let service = ResourceMonitorService { kind in
            let module = kind.makeModule() as! Kit.Module
            modules[kind] = module
            return module
        }
        defer { service.stop() }
        let widths: [ResourceMonitorKind: CGFloat] = [.cpu: 32, .memory: 31, .network: 55, .disk: 30]
        let names: [ResourceMonitorKind: String] = [
            .cpu: "CPU_line_chart", .memory: "RAM_mini", .network: "Network_speed", .disk: "Disk_network_chart"
        ]
        precondition(!service.publicIPEnabled && !service.connectivityEnabled)
        service.start()
        wait(2.2)
        func click(_ kind: ResourceMonitorKind) {
            let status = modules[kind]!.menuBar.activeWidgets.first!.menuBarItem!
            precondition(status.button?.window != nil)
            status.button!.performClick(nil)
            wait()
        }

        for kind in ResourceMonitorKind.allCases {
            let module = modules[kind]!
            precondition(module.available && module.enabled && module.name == kind.rawValue)
            let width = widths[kind]!
            precondition(module.menuBar.activeWidgets.first?.menuBarItem?.autosaveName == names[kind])
            checkChart(module, width: width)
            checkSettingsPreview(module, kind: kind)
            precondition(service.chartPreview(for: kind)?.size == module.menuBar.widgets.first!.item.bounds.size)
            click(kind)
            let initialHeight = panels.first?.frame.height
            wait(0.65)
            precondition(panels.count == 1 && panels.first?.title == module.name)
            let panel = panels.first!
            let content = panel.contentView!.descendants
            precondition(panel.frame.width == 296 && panel.frame.height > 240)
            precondition(content.contains { ($0 as? PopupWrapper)?.contentLoaded == true })
            _ = button(panel, "openActivityMonitor")
            if kind == .cpu {
                precondition(initialHeight == panel.frame.height, "CPU height changed after opening")
                let fields = content.compactMap { $0 as? PopupValuesBlocks }.flatMap(\.descendants)
                    .compactMap { $0 as? NSTextField }.filter { $0.font?.pointSize == 16 }
                precondition(fields.count == 3)
                for field in fields {
                    let parts = field.stringValue.split(separator: ".")
                    precondition(Double(field.stringValue) != nil && (parts.count == 1 || parts.last!.count <= 2))
                    precondition(field.intrinsicContentSize.width <= field.bounds.width)
                }
                checkCPUInteractions(panel)
            }
            if kind == .network || kind == .disk {
                let tip = localizedString(kind == .disk ? "Disk details" : "Details")
                let details = content.compactMap { $0 as? PopupButton }.first { $0.toolTip == tip }!
                let state = details.currentState
                details.performClick(nil)
                wait()
                precondition(details.currentState != state)
                details.performClick(nil)
            }
            click(kind)
            precondition(panels.isEmpty, "Second click must close \(module.name)")
            click(kind)
            button(panel, "openSettings").performClick(nil)
            wait()
            let window = service.monitorWindow!
            precondition(panels.isEmpty && window.selected == kind && window.isVisible)
            precondition(module.preview.contentLoaded && module.preview.window === window)
            let ranges = module.preview.descendants.compactMap { $0 as? PreviewHistoryControl }.first!
            for segment in [1, 4, 0] {
                ranges.selectedSegment = segment
                ranges.sendAction(ranges.action, to: ranges.target)
                wait(0.05)
            }
            let gear = window.toolbar!.items.compactMap { $0.view as? NSButton }.first!
            gear.performClick(nil)
            wait()
            precondition(service.requestedSettings == kind)
            service.requestedSettings = nil
            precondition(!module.preview.contentLoaded && !window.isVisible)
            checkSettings(kind, service: service)
            precondition(!module.preview.contentLoaded)
            print("PASS \(module.name) chart, \(panel.frame.size) popup, toggle and settings tabs")
        }

        click(.cpu)
        click(.memory)
        precondition(panels.map(\.title) == ["RAM"])
        let ram = panels.first!
        ram.windowWillMove(Notification(name: NSWindow.willMoveNotification, object: ram))
        click(.disk)
        precondition(panels.count == 2)
        button(ram, "closePopup").performClick(nil)
        wait()
        precondition(!ram.isVisible)
        for panel in panels {
            panel.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        }
        precondition(panels.isEmpty)
        wait()
        for kind in ResourceMonitorKind.allCases {
            let module = modules[kind]!
            let width = widths[kind]!
            checkChart(module, width: width)
            service.setEnabled(false, for: kind)
            precondition(module.menuBar.activeWidgets.isEmpty)
            service.setEnabled(true, for: kind)
            precondition(module.menuBar.activeWidgets.count == 1)
            checkChart(module, width: width)
        }
        Store.shared.set(key: "Network_HTTPHost", value: "https://example.invalid")
        service.resetConfiguration()
        precondition(!Store.shared.exist(key: "Network_HTTPHost"))
        click(.network)
        service.stop()
        wait()
        precondition(panels.isEmpty && modules.values.allSatisfy { !$0.enabled && $0.menuBar.activeWidgets.isEmpty })
        print("PASS switching, pinning, dismissal, native widget dimensions, re-enable, reset and shutdown")
    }
}
