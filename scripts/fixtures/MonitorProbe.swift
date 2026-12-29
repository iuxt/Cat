import AppKit
import Combine
import Kit
import GPU
import Sensors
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

private final class ProbeNavigation: ObservableObject {
    @Published var pane = MonitorSettingsPane.module
    var size = CGSize.zero
}

private struct MonitorSettingsProbe: View {
    let kind: ResourceMonitorKind
    @ObservedObject var navigation: ProbeNavigation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ResourceMonitorSettingsView(kind: kind, pane: $navigation.pane)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { navigation.size = $0 }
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

    static func checkChart(_ module: Kit.Module, width: CGFloat?) {
        let widget = module.menuBar.activeWidgets.first!
        let button = widget.menuBarItem!.button!
        button.layoutSubtreeIfNeeded()
        // SF Symbols round glyph bounds to the display's pixels. Detached
        // hosting views default to 1x even when the menu bar is on Retina.
        let scale = button.window!.backingScaleFactor
        let expected = NSHostingView(rootView: module.menuBar.preview.environment(\.displayScale, scale)).fittingSize
        guard let frame = button.subviews.first(where: {
            $0.bounds.height == expected.height && $0.bounds.width == ceil(expected.width)
        })?.frame else {
            preconditionFailure("\(module.name) \(widget.type) expected \(expected), found \(button.subviews.map(\.frame))")
        }
        if let width { precondition(frame.width >= width, "\(module.name): \(frame.width)") }
        precondition(frame.width == widget.menuBarItem!.length)
        precondition(frame.width > 0 && frame.height == NSStatusBar.system.thickness - 4)
        precondition(button.bounds.contains(frame), "\(module.name) clipped: \(frame) inside \(button.bounds)")
        precondition(frame.midY == button.bounds.midY)
    }

    static func checkSettingsPreview(_ module: Kit.Module, kind: ResourceMonitorKind) {
        let preview = module.preview
        precondition(!preview.contentLoaded)
        for _ in 0..<60 where preview.summary(hours: 0, at: Date())?.reading == nil {
            wait(0.05)
        }
        precondition(PreviewHistoryControl.ranges == [0, 1, 6, 12, 24])
        for hours in PreviewHistoryControl.ranges {
            guard let summary = preview.summary(hours: hours, at: Date()) else {
                let unavailable = (module as? Sensors)?.readings.isEmpty == true ||
                    (module is GPU && (module as? GPU)?.selectedGPU == nil)
                precondition(unavailable, "Unexpectedly unavailable \(kind)")
                continue
            }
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

    static func checkSettingsButton(_ panel: PopupWindow, kind: ResourceMonitorKind,
                                    service: ResourceMonitorService, pinned: Bool = false) {
        var requests: [ResourceMonitorKind?] = []
        let subscription = NotificationCenter.default.publisher(for: .openSettingsRequested)
            .sink { _ in requests.append(service.requestedSettings) }
        defer { subscription.cancel() }
        precondition(service.requestedSettings == nil && panel.isVisible)
        let command = button(panel, "openSettings")
        precondition(command.accessibilityLabel() == localizedString("Open module settings"))
        command.performClick(nil)
        wait()
        precondition(requests == [kind] && service.requestedSettings == kind)
        precondition(panel.isVisible == pinned)
        // The probe hasn't presented the Cat settings page yet.
        precondition(!NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) && !($0 is NSPanel) },
                     "Unexpected intermediate window for \(kind)")
        service.requestedSettings = nil
    }

    static func checkPopupShortcut(_ module: Kit.Module) {
        let page = NSHostingView(rootView: ScrollView { module.settingsView(for: 2)!.padding(16) })
        let host = settingsWindow(page)
        defer { host.close() }
        func tap() {
            let buttons = page.descendants.compactMap { $0 as? NSButton }.filter {
                $0.isEnabled && $0.window === host && !$0.isHiddenOrHasHiddenAncestor
            }
            let recorder = buttons.max { $0.convert($0.bounds, to: nil).midY < $1.convert($1.bounds, to: nil).midY }!
            precondition(host.frame.height - recorder.convert(recorder.bounds, to: nil).midY < 130)
            recorder.performClick(nil)
            wait(0.08)
        }
        func typeKey(_ flags: NSEvent.ModifierFlags) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                        timestamp: 0, windowNumber: host.windowNumber, context: nil,
                                        characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
            precondition(event.window === host)
            NSApp.sendEvent(event)
        }

        tap()
        typeKey([])
        tap()
        precondition(module.popupKeyboardShortcut.isEmpty)
        tap()
        typeKey([.control, .shift, .command, .option])
        tap()
        let matches = ResourceMonitorKind.allCases.map { "\($0.rawValue)_popup_keyboardShortcut" }.filter {
            Kit.Store.shared.array(key: $0, defaultValue: []) as? [UInt16] == [59, 60, 55, 58, 6]
        }
        precondition(matches == ["\(module.name)_popup_keyboardShortcut"], "Only the selected module should save the shortcut: \(module.name) \(module.popupKeyboardShortcut) \(matches)")
        tap()
        tap()
        precondition(module.popupKeyboardShortcut.isEmpty)
        precondition(Kit.Store.shared.array(key: matches[0], defaultValue: []).isEmpty)
    }

    static func pageSize(_ module: any ResourceMonitorModule, index: Int) -> CGSize {
        let controls = module.settingsView(for: index)!
        let host = NSHostingView(rootView: controls.frame(width: 620))
        let size = host.fittingSize
        precondition(size.width == 620 && size.height > 40, "Clipped settings pane \(index): \(size)")
        return size
    }

    static func checkSpeedOptions(_ module: Kit.Module) {
        let speed = module.menuBar.activeWidgets.first!.item as! SpeedWidget
        let expanded = pageSize(module, index: 1).height
        speed.iconBinding.wrappedValue = "none"
        wait()
        precondition(pageSize(module, index: 1).height < expanded && speed.speedBinding.wrappedValue)
        speed.speedBinding.wrappedValue = false
        wait()
        precondition(speed.iconBinding.wrappedValue == "dots")
        precondition(Kit.Store.shared.string(key: "Network_speed_icon", defaultValue: "") == "dots")
        checkChart(module, width: nil)
        speed.iconBinding.wrappedValue = "none"
        precondition(speed.speedBinding.wrappedValue && Kit.Store.shared.bool(key: "Network_speed_value", defaultValue: false))
        speed.iconBinding.wrappedValue = "dots"
        wait()
        precondition(pageSize(module, index: 1).height == expanded)
    }

    static func settingsWindow(_ view: NSView) -> NSWindow {
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 710, height: 650),
                            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = view
        host.center()
        NSApp.activate()
        host.makeKeyAndOrderFront(nil)
        wait()
        host.layoutIfNeeded()
        return host
    }

    // Leave the module stopped so editing the target never starts a network check.
    static func checkNetworkPreferences() {
        let store = Kit.Store.shared
        let totals = Data(#"{"total":{"upload":55555,"download":99999},"lastReset":0}"#.utf8)
        store.set(key: "Network_usageTotals", value: totals)
        let network = ResourceMonitorKind.network.makeModule()
        network.configureNetwork(publicIP: false, connectivity: true)
        let controls = NSHostingView(rootView: ScrollView { network.settingsView(for: 0)!.padding(16) })
        let host = settingsWindow(controls)
        let preferences = MonitorPreferences(.network)
        preferences.string("usageReset", default: "Never").wrappedValue = "At start"
        precondition(store.string(key: "Network_usageReset", defaultValue: "") == "At start")
        precondition(store.data(key: "Network_usageTotals") == totals)

        let field = controls.descendants.compactMap { $0 as? NSTextField }.first {
            $0.isEditable && $0.stringValue == "https://captive.apple.com"
        }!
        let original = field.stringValue
        func edit(_ text: String) -> NSTextView {
            precondition(host.makeFirstResponder(field))
            let editor = field.currentEditor() as! NSTextView
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            wait(0.05)
            return editor
        }
        let draft = edit("partial.invalid")
        precondition(!store.exist(key: "Network_HTTPHost"))
        draft.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        wait()
        precondition(field.stringValue == original && !store.exist(key: "Network_HTTPHost"))
        let final = edit("complete.invalid")
        final.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        wait()
        precondition(store.string(key: "Network_HTTPHost", defaultValue: "") == "complete.invalid")
        host.close()
        network.terminate()

        let restarted = ResourceMonitorKind.network.makeModule()
        let data = store.data(key: "Network_usageTotals")!
        let saved = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(saved["total"] as? [String: Int] == ["upload": 0, "download": 0])
        restarted.terminate()
        store.resetPreferences()
        store.remove("Network_usageTotals")
        print("PASS network reset on startup only and target editing, cancel and commit")
    }

    static func checkWidgetSelection(_ module: Kit.Module) {
        let original = module.menuBar.activeWidgets.first!
        let statusItem = original.menuBarItem!
        for widget in module.menuBar.widgets.dropFirst() + [original] {
            module.menuBar.select(widget)
            wait(0.15)
            precondition(module.menuBar.activeWidgets.count == 1 && widget.menuBarItem === statusItem)
            precondition(Kit.Store.shared.string(key: "\(module.name)_widget", defaultValue: "") == widget.type.rawValue)
            _ = pageSize(module, index: 1)
            _ = pageSize(module, index: 0)
            checkChart(module, width: nil)
        }
    }

    static func checkReadings(_ module: Kit.Module) {
        if let gpu = module as? GPU, let device = gpu.selectedGPU {
            precondition(!device.model.isEmpty && (0...1).contains(device.utilization))
            precondition([device.renderUtilization, device.tilerUtilization, device.aneUtilization].compactMap { $0 }
                .allSatisfy { (0...1).contains($0) })
            let summary = gpu.preview.summary(hours: 0, at: Date())!
            precondition(summary.primary.points.compactMap { $0 }.last?.value == device.utilization)
            print("PASS \(device.model) utilization \(device.utilization), memory in bytes \(String(describing: device.memory)), FPS \(String(describing: device.fps))")
        }
        if let sensors = module as? Sensors {
            let readings = sensors.readings
            precondition(Set(readings.map(\.key)).count == readings.count)
            precondition(readings.allSatisfy { $0.value.isFinite && !$0.formattedPopupValue.isEmpty })
            for sensor in readings where sensor.type == .temperature {
                precondition(sensor.value > 0 && sensor.value <= 120)
            }
            for sensor in readings where sensor.type == .fan {
                precondition(sensor.value >= 0)
            }
            for name in ["CPU", "GPU"] {
                if let mean = readings.first(where: { $0.key == "Average " + name }),
                   let peak = readings.first(where: { $0.key == "Hottest " + name }) {
                    precondition(mean.value <= peak.value + 0.0001)
                }
            }
            print("PASS \(readings.count) sensors", readings.filter {
                ["PSTR", "Average CPU", "Average GPU", "F0Ac", "F1Ac"].contains($0.key)
            }.map { "\($0.key) \($0.formattedPopupValue)" })
        }
    }

    static func checkDeviceOptions(_ module: Kit.Module) {
        if let gpu = module as? GPU, let id = gpu.selectedGPU?.id {
            let device = MonitorPreferences(.GPU).string("gpu", default: "automatic")
            device.wrappedValue = id
            precondition(gpu.selectedGPU?.id == id && Store.shared.string(key: "GPU_gpu", defaultValue: "") == id)
            device.wrappedValue = "automatic"
        }
        if let sensors = module as? Sensors, !sensors.readings.isEmpty {
            let preferences = MonitorPreferences(.sensors)
            let sensor = preferences.string("sensor", default: "")
            let units = preferences.string(fullKey: "temperature_units", default: "system")
            let fanValue = preferences.string("fanValue", default: "percentage")
            defer { Store.shared.remove("Sensors_sensor") }
            if let key = sensors.readings.first(where: { $0.type == .temperature })?.key {
                sensor.wrappedValue = key
                for (unit, symbol) in [("fahrenheit", "°F"), ("celsius", "°C")] {
                    units.wrappedValue = unit
                    guard case .sensors(let labels) = sensors.preview.summary(hours: 0, at: Date())?.reading else {
                        fatalError("Missing temperature preview")
                    }
                    precondition(labels.first?.value.hasSuffix(symbol) == true)
                }
                units.wrappedValue = "system"
            }
            if let fan = sensors.readings.first(where: { $0.type == .fan }) {
                sensor.wrappedValue = fan.key
                fanValue.wrappedValue = "rpm"
                guard case .sensors(let labels) = sensors.preview.summary(hours: 0, at: Date())?.reading else {
                    fatalError("Missing fan preview")
                }
                precondition(labels.first?.value.hasSuffix(" RPM") == true)
                fanValue.wrappedValue = "percentage"
            }
        }
    }

    static func checkSettings(_ kind: ResourceMonitorKind, service: ResourceMonitorService) {
        let module = service.module(for: kind)! as! Kit.Module
        let navigation = ProbeNavigation()
        let view = NSHostingView(rootView: MonitorSettingsProbe(kind: kind, navigation: navigation).environmentObject(service))
        let host = settingsWindow(view)
        defer { host.close() }
        precondition(navigation.size.width > 540 && navigation.size.height > 180)
        checkDeviceOptions(module)
        func switches() -> [NSSwitch] {
            host.layoutIfNeeded()
            return view.descendants.compactMap { $0 as? NSSwitch }.sorted {
                $0.convert($0.bounds, to: nil).midY > $1.convert($1.bounds, to: nil).midY
            }
        }
        if kind == .disk {
            let expanded = navigation.size.height
            let smart = switches()[2]
            precondition(smart.state == .on)
            for enabled in [false, true] {
                smart.state = enabled ? .on : .off
                smart.sendAction(smart.action, to: smart.target)
                wait()
                precondition(Store.shared.bool(key: "Disk_SMART", defaultValue: !enabled) == enabled)
                precondition(enabled ? navigation.size.height == expanded : navigation.size.height < expanded)
            }
        }
        for pane in [MonitorSettingsPane.module, .widgets, .popup, .module] {
            navigation.pane = pane
            wait(0.15)
            host.layoutIfNeeded()
            let size = pageSize(module, index: pane.rawValue)
            precondition(navigation.size.height >= size.height, "Clipped settings for \(kind) \(pane)")
            if kind == .network && pane == .widgets { checkSpeedOptions(module) }
            if pane == .widgets && module.menuBar.widgets.count > 1 {
                checkWidgetSelection(module)
            }
        }
        func switchFrame() -> CGRect {
            let toggle = switches().first!
            return toggle.convert(toggle.bounds, to: view)
        }
        let enabledHeight = navigation.size.height
        service.setEnabled(false, for: kind)
        wait()
        precondition(navigation.size.height < enabledHeight && switches().count == 1)
        let disabledFrame = switchFrame()
        service.setEnabled(true, for: kind)
        wait()
        precondition(switchFrame() == disabledFrame, "Enabling \(kind) moved the module switch")
        let point = view.convert(NSPoint(x: disabledFrame.minX - 34, y: disabledFrame.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            NSApp.sendEvent(event)
        }
        wait()
        precondition(module.preview.contentLoaded)
        precondition(switchFrame() == disabledFrame)
        let ranges = view.descendants.compactMap { $0 as? NSSegmentedControl }.first { $0.segmentCount == 5 }!
        for segment in [1, 4, 0] {
            ranges.selectedSegment = segment
            ranges.sendAction(ranges.action, to: ranges.target)
            wait(0.05)
            let key = "\(kind.rawValue)_previewRange"
            precondition(Store.shared.int(key: key, defaultValue: -1) == PreviewHistoryControl.ranges[segment])
        }
        service.requestSettings(for: kind)
        wait()
        service.requestedSettings = nil
        precondition(!module.preview.contentLoaded)
        checkPopupShortcut(module)
    }

    static func populatedCPURow(_ panel: PopupWindow) -> (ProcessView, NSButton)? {
        for row in panel.contentView!.descendants.compactMap({ $0 as? ProcessView }) {
            if let action = row.descendants.compactMap({ $0 as? NSButton }).first(where: {
                $0.action.map(NSStringFromSelector) == "kill" && $0.isEnabled
            }) {
                return (row, action)
            }
        }
        return nil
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
        guard let (row, action) = populatedCPURow(panel) else {
            fatalError("CPU processes must appear before the regular refresh")
        }
        row.mouseDown(with: event(.leftMouseDown))
        precondition(!action.isHidden)
        row.mouseDown(with: event(.leftMouseDown))
        precondition(action.isHidden)
        print("PASS early CPU process list, history hover and process row lock")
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
        #if MONITOR_BENCHMARK
        if let index = CommandLine.arguments.firstIndex(of: "--benchmark") {
            let benchmark = MonitorBenchmark()
            Task {
                await benchmark.run(CommandLine.arguments[index + 1], seconds: Double(CommandLine.arguments[index + 2])!)
                CFRunLoopStop(CFRunLoopGetMain())
            }
            // Polling for completion would affect the idle wakeup count.
            CFRunLoopRun()
            return
        }
        #endif
        checkNetworkPreferences()
        // The first list must arrive even with a long user-selected interval.
        Kit.Store.shared.set(key: "CPU_updateTopInterval", value: 5)
        var modules: [ResourceMonitorKind: Kit.Module] = [:]
        let service = ResourceMonitorService { kind in
            let module = kind.makeModule() as! Kit.Module
            modules[kind] = module
            return module
        }
        defer { service.stop() }
        let widths: [ResourceMonitorKind: CGFloat] = [.cpu: 32, .memory: 31, .network: 55, .disk: 30]
        let names: [ResourceMonitorKind: String] = [
            .cpu: "CPU_line_chart", .memory: "RAM_mini", .network: "Network_speed", .disk: "Disk_network_chart",
            .gpu: "GPU_mini", .sensors: "Sensors_mini"
        ]
        precondition(!service.publicIPEnabled && !service.connectivityEnabled)
        service.start()
        precondition(modules[.gpu] == nil && modules[.sensors] == nil)
        service.setEnabled(true, for: .gpu)
        service.setEnabled(true, for: .sensors)
        wait(2.2)
        func click(_ kind: ResourceMonitorKind, settle: Double = 0.2) {
            let status = modules[kind]!.menuBar.activeWidgets.first!.menuBarItem!
            precondition(status.button?.window != nil)
            status.button!.performClick(nil)
            wait(settle)
        }

        for kind in ResourceMonitorKind.allCases {
            let module = modules[kind]!
            precondition(module.available && module.enabled && module.name == kind.rawValue)
            let width = widths[kind]
            precondition(module.menuBar.activeWidgets.first?.menuBarItem?.autosaveName == names[kind])
            checkChart(module, width: width)
            checkReadings(module)
            checkSettingsPreview(module, kind: kind)
            let thumbnail = NSHostingView(rootView: service.chartPreview(for: kind)!)
            precondition(ceil(thumbnail.fittingSize.width) == module.menuBar.activeWidgets.first!.menuBarItem!.length)
            click(kind)
            let initialHeight = panels.first?.frame.height
            wait(0.65)
            precondition(panels.count == 1 && panels.first?.title == module.name)
            let panel = panels.first!
            let content = panel.contentView!.descendants
            let minimumHeight: CGFloat = kind == .sensors ? 40 : 240
            precondition(panel.frame.width == 296 && panel.frame.height > minimumHeight)
            if let display = panel.screen {
                precondition(panel.frame.minY >= display.visibleFrame.minY - 1)
            }
            let popup = content.compactMap { $0 as? PopupWrapper }.first!
            precondition(popup.contentLoaded && !module.preview.contentLoaded)
            precondition(content.contains { $0 is NSScrollView })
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
            precondition(panels.isEmpty && !popup.contentLoaded && popup.arrangedSubviews.isEmpty, "Second click must close \(module.name)")
            click(kind, settle: kind == .cpu ? 0.05 : 0.2)
            if kind == .cpu {
                precondition(populatedCPURow(panel) != nil, "Baseline cleared the cached CPU process list")
            }
            checkSettingsButton(panel, kind: kind, service: service)
            precondition(panels.isEmpty && !module.preview.contentLoaded)
            checkSettings(kind, service: service)
            precondition(!module.preview.contentLoaded)
            print("PASS \(module.name) chart, \(panel.frame.size) popup, toggle, direct Cat settings and tabs")
        }

        click(.cpu)
        click(.memory)
        precondition(panels.map(\.title) == ["RAM"])
        let ram = panels.first!
        ram.windowWillMove(Notification(name: NSWindow.willMoveNotification, object: ram))
        checkSettingsButton(ram, kind: .memory, service: service, pinned: true)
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
            let width = widths[kind]
            checkChart(module, width: width)
            service.setEnabled(false, for: kind)
            precondition(module.menuBar.activeWidgets.isEmpty)
            service.setEnabled(true, for: kind)
            precondition(module.menuBar.activeWidgets.count == 1)
            checkChart(module, width: width)
        }
        Store.shared.set(key: "Network_HTTPHost", value: "https://example.invalid")
        // The host clears its backup keys before resetting module preferences.
        for key in ResourceMonitorService.backupKeys { UserDefaults.standard.removeObject(forKey: key) }
        service.resetConfiguration()
        precondition(!Store.shared.exist(key: "Network_HTTPHost"))
        precondition(!service.isEnabled(.gpu) && !service.isEnabled(.sensors))
        precondition(!Store.shared.exist(key: "GPU_widget") && !Store.shared.exist(key: "Sensors_widget"))
        click(.network)
        service.stop()
        wait()
        precondition(panels.isEmpty && modules.values.allSatisfy { !$0.enabled && $0.menuBar.activeWidgets.isEmpty })
        print("PASS switching, pinning, dismissal, SwiftUI widget dimensions, re-enable, reset and shutdown")
    }
}
