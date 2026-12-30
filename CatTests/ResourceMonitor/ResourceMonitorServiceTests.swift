import SwiftUI
import Combine
@testable import Kit
import Testing
@testable import Cat

@MainActor
final class MonitorSpy: ResourceMonitorModule {
    private(set) var detailRequests = 0
    var previewView: AnyView {
        detailRequests += 1
        return AnyView(Text("Details"))
    }
    private(set) var previewVisible = false
    var events: [String] = []
    let chartPreview: AnyView? = AnyView(Color.blue.frame(width: 40, height: 22))
    private(set) var mounted: Set<Int> = []

    func settingsView(for index: Int) -> AnyView? {
        guard let pane = MonitorSettingsPane(rawValue: index) else { return nil }
        return AnyView(Text(pane.titleKey)
            .onAppear { self.mounted.insert(index) }
            .onDisappear { self.mounted.remove(index) })
    }

    func setPreviewVisible(_ visible: Bool) { previewVisible = visible }
    func enable() { events.append("enable") }
    func disable() { events.append("disable") }
    func terminate() { events.append("terminate") }
}

@MainActor
struct ResourceMonitorServiceTests {
    private func withService(_ work: (ResourceMonitorService, NotificationCenter, AppPreferences,
                                       [ResourceMonitorKind: MonitorSpy]) throws -> Void) throws {
        let defaults = try AppPreferences(container: SharedDataManager.makeInMemoryContainer())
        let center = NotificationCenter()
        let modules = Dictionary(uniqueKeysWithValues: ResourceMonitorKind.allCases.map { ($0, MonitorSpy()) })
        let service = ResourceMonitorService(defaults: defaults, center: center) { modules[$0]! }
        defer { service.stop() }
        try work(service, center, defaults, modules)
    }

    @Test func failedMonitorWritesKeepRunningModulesAndSelectionUnchanged() throws {
        var attempts = 0
        let defaults = try AppPreferences(container: SharedDataManager.makeInMemoryContainer()) { _, _, _ in
            attempts += 1
            throw CocoaError(.fileWriteNoPermission)
        }
        let spies = Dictionary(uniqueKeysWithValues: ResourceMonitorKind.allCases.map { ($0, MonitorSpy()) })
        let service = ResourceMonitorService(defaults: defaults, center: NotificationCenter()) { spies[$0]! }
        service.start()
        defer { service.stop() }
        service.requestSettings(for: .network)
        service.setEnabled(false, for: .network)
        service.setEnabled(true, for: .gpu)
        #expect(defaults.saveError != nil)
        #expect(service.isEnabled(.network) && !service.isEnabled(.gpu))
        #expect(service.requestedSettings == .network)
        #expect(spies[.network]?.events == ["enable"])
        #expect(spies[.gpu]?.events == [])
        service.reloadConfiguration()
        #expect(attempts == 2)
    }

    @Test func monitorLifecycleIsIndependentOfTheFileToolsMenu() throws {
        try withService { service, _, defaults, modules in
            #expect(modules.values.allSatisfy { $0.events.isEmpty })
            defaults.set(false, forKey: PreferenceKeys.showMenuBarExtra)
            service.start()
            service.start()
            #expect(modules.count == 6)
            let enabled = Set(modules.filter { $0.value.events == ["enable"] }.keys)
            #expect(enabled == [.cpu, .memory, .disk, .network])
            for kind in [ResourceMonitorKind.gpu, .sensors] {
                #expect(!service.isEnabled(kind))
                #expect(modules[kind]?.events == [])
            }
            let network = try #require(modules[.network])
            service.setEnabled(false, for: .network)
            #expect(service.module(for: .network)?.settingsView(for: 0) == nil)
            #expect(service.chartPreview(for: .network) == nil)
            service.setEnabled(true, for: .network)
            #expect(service.module(for: .network)?.settingsView(for: 0) != nil)
            #expect(service.chartPreview(for: .network) != nil)
            service.stop()
            service.stop()
            #expect(network.events == ["enable", "disable", "enable", "terminate"])
            #expect(modules[.cpu]?.events == ["enable", "terminate"])
            #expect(!defaults.bool(forKey: PreferenceKeys.showMenuBarExtra))
        }
    }

    @Test func disabledModuleIsLazyAndSettingsSurviveRelaunch() throws {
        try withService { service, center, defaults, modules in
            service.setEnabled(false, for: .disk)
            var created: [ResourceMonitorKind] = []
            let restored = ResourceMonitorService(defaults: defaults, center: center) { kind in
                created.append(kind)
                return modules[kind]!
            }
            restored.start()
            defer { restored.stop() }
            #expect(created == [.network, .memory, .cpu])
            #expect(!restored.isEnabled(.disk))
            for key in ResourceMonitorService.backupKeys { defaults.set(nil, forKey: key) }
            restored.reloadConfiguration()
            #expect(restored.isEnabled(.disk))
            var resets = 0
            restored.resetConfiguration { resets += 1 }
            #expect(resets == 1)
            #expect(modules[.network]?.events == ["enable", "terminate", "enable"])
        }
    }

    @Test func popupRequestsCatSettingsDirectlyForEnabledModulesOnly() throws {
        try withService { service, center, defaults, modules in
            defaults.set(false, forKey: PreferenceKeys.showMenuBarExtra)
            var requests: [ResourceMonitorKind?] = []
            let subscription = center.publisher(for: .openSettingsRequested)
                .sink { _ in requests.append(service.requestedSettings) }
            defer { subscription.cancel() }

            service.start()
            for kind in ResourceMonitorKind.allCases {
                service.setEnabled(true, for: kind)
                center.post(name: .toggleSettings, object: nil, userInfo: ["module": kind.rawValue])
                #expect(service.requestedSettings == kind)
                #expect(modules.values.allSatisfy { !$0.previewVisible && $0.detailRequests == 0 })
                service.requestedSettings = nil
            }
            center.post(name: .toggleSettings, object: nil, userInfo: ["module": "unrelated"])
            service.setEnabled(false, for: .cpu)
            center.post(name: .toggleSettings, object: nil, userInfo: ["module": "CPU"])
            #expect(service.requestedSettings == nil)
            service.stop()
            center.post(name: .toggleSettings, object: nil, userInfo: ["module": "RAM"])
            #expect(service.requestedSettings == nil)
            #expect(requests == ResourceMonitorKind.allCases)
        }
    }

    @Test func pendingMonitorSettingsRequestClearsOnDisableAndReset() throws {
        try withService { service, _, _, _ in
            service.start()
            service.requestSettings(for: .memory)
            #expect(service.requestedSettings == .memory)
            service.setEnabled(false, for: .memory)
            #expect(service.requestedSettings == nil)
            service.requestSettings(for: .memory)
            #expect(service.requestedSettings == nil)
            service.requestSettings(for: .disk)
            service.resetConfiguration {}
            #expect(service.requestedSettings == nil)
        }
    }

    @Test func previewShowsReadOnlyDiskHistoryAndExcludesExpiredLiveSamples() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = PreviewSummary(
            reading: nil,
            primary: ([nil], .red),
            secondary: ([DoubleValue(0, at: date)], .blue)
        )
        #expect(summary.hasHistory(at: date, live: true))
        let later = date.addingTimeInterval(61)
        #expect(!summary.hasHistory(at: later, live: true))
        #expect(summary.hasHistory(at: later, live: false))
    }

    @Test func widgetsFitTheNativeStatusButton() {
        let widgets: [Kit.WidgetWrapper] = [
            Kit.LineChart(title: "CPU", config: [:]),
            Kit.Mini(title: "RAM", config: [:]),
            Kit.SpeedWidget(title: "Network", config: [:]),
            Kit.NetworkChart(title: "Disk", config: ["Title": "SSD"])
        ]
        let buttonHeight = NSStatusBar.system.thickness
        for widget in widgets {
            let size = NSHostingView(rootView: WidgetContent(model: widget)).fittingSize
            #expect(size.height == buttonHeight - 4)
            #expect(size.width >= 6)
            #expect(size.width <= 160)
        }
    }

    @Test func appEmbedsAllChartConfigurationsAndLocalizedResources() throws {
        let frameworks = try #require(Bundle.main.privateFrameworksURL)
        for kind in ResourceMonitorKind.allCases {
            let product = kind == .network ? "Net" : kind.rawValue
            let bundle = try #require(Bundle(url: frameworks.appendingPathComponent("\(product).framework")))
            let url = try #require(bundle.url(forResource: "config", withExtension: "plist"))
            let config = try #require(NSDictionary(contentsOf: url))
            #expect(config["Name"] as? String == kind.rawValue)
            let widgets = try #require(config["Widgets"] as? NSDictionary)
            let key = switch kind {
            case .cpu: "line_chart"
            case .memory, .gpu, .sensors: "mini"
            case .network: "speed"
            case .disk: "network_chart"
            }
            let types: Set<String> = switch kind {
            case .cpu: ["line_chart", "bar_chart", "mini", "pie_chart", "tachometer"]
            case .memory: ["mini", "line_chart", "bar_chart", "pie_chart", "memory"]
            case .disk: ["network_chart", "speed", "mini", "bar_chart", "pie_chart"]
            case .network: ["speed", "network_chart", "icon", "label"]
            case .gpu: ["mini", "line_chart", "label", "bar_chart", "icon", "tachometer", "text"]
            case .sensors: ["mini", "sensors", "label", "bar_chart", "icon"]
            }
            #expect(Set(widgets.allKeys.compactMap { $0 as? String }) == types)
            for type in types {
                let options = try #require(widgets[type] as? NSDictionary)
                #expect(options["Default"] as? Bool == (type == key))
            }
        }
        let kit = try #require(Bundle(url: frameworks.appendingPathComponent("Kit.framework")))
        for language in ["en", "es", "fr", "ja", "zh-Hans"] {
            #expect(kit.localizations.contains(language))
            let url = try #require(kit.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
            let strings = try #require(NSDictionary(contentsOf: url))
            for key in ["Network traffic", "Local IP", "Swap upload and download", "Menu bar display", "Ring chart",
                        "Icon width: %0 pt", "Bar chart contents", "Per core", "By core type", "Total usage",
                        "System and user", "Color by core type", "Read/write speeds", "Fan speed", "Sensor reading"] {
                #expect((strings[key] as? String)?.isEmpty == false)
            }
        }
        #expect(kit.url(forResource: "LICENSE", withExtension: nil) != nil)
    }
}
