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
    var requests: [[Bool]] = []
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
    func configureNetwork(publicIP: Bool, connectivity: Bool) { requests.append([publicIP, connectivity]) }
}

@MainActor
struct ResourceMonitorServiceTests {
    private func withService(_ work: (ResourceMonitorService, NotificationCenter, UserDefaults,
                                       [ResourceMonitorKind: MonitorSpy]) throws -> Void) throws {
        let suite = "cat-monitor-test-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = NotificationCenter()
        let modules = Dictionary(uniqueKeysWithValues: ResourceMonitorKind.allCases.map { ($0, MonitorSpy()) })
        let service = ResourceMonitorService(defaults: defaults, center: center) { modules[$0]! }
        defer { service.stop() }
        try work(service, center, defaults, modules)
    }

    @Test func lifecycleAndNetworkOptInAreIndependentOfTheFileToolsMenu() throws {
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
            #expect(network.requests == [[false, false]])
            service.publicIPEnabled = true
            service.setEnabled(false, for: .network)
            service.connectivityEnabled = true
            #expect(network.requests.last == [true, false])
            #expect(service.module(for: .network)?.settingsView(for: 0) == nil)
            #expect(service.chartPreview(for: .network) == nil)
            service.setEnabled(true, for: .network)
            #expect(network.requests.last == [true, true])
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
            service.connectivityEnabled = true
            var created: [ResourceMonitorKind] = []
            let restored = ResourceMonitorService(defaults: defaults, center: center) { kind in
                created.append(kind)
                return modules[kind]!
            }
            restored.start()
            defer { restored.stop() }
            #expect(created == [.network, .memory, .cpu])
            #expect(!restored.isEnabled(.disk))
            #expect(modules[.network]?.requests == [[false, true]])
            for key in ResourceMonitorService.backupKeys { defaults.removeObject(forKey: key) }
            restored.reloadConfiguration()
            #expect(restored.isEnabled(.disk))
            #expect(restored.connectivityEnabled)
            var resets = 0
            restored.resetConfiguration { resets += 1 }
            #expect(resets == 1)
            #expect(modules[.network]?.events == ["enable", "terminate", "enable"])
            #expect(modules[.network]?.requests.last == [false, false])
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
            #expect(widgets[key] != nil)
            if kind == .gpu || kind == .sensors {
                let types: Set<String> = kind == .gpu
                    ? ["mini", "line_chart", "label", "bar_chart", "icon", "tachometer", "text"]
                    : ["mini", "sensors", "label", "bar_chart", "icon"]
                #expect(Set(widgets.allKeys.compactMap { $0 as? String }) == types)
            }
        }
        let kit = try #require(Bundle(url: frameworks.appendingPathComponent("Kit.framework")))
        for language in ["en", "es", "fr", "ja", "zh-Hans"] {
            #expect(kit.localizations.contains(language))
            #expect(Bundle.main.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language) != nil)
        }
        #expect(kit.url(forResource: "LICENSE", withExtension: nil) != nil)
    }
}
