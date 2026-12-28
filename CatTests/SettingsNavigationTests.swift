import AppKit
import Combine
import Kit
import SwiftUI
import Testing
@testable import Cat

@MainActor
struct SettingsNavigationTests {
    @Test func searchFindsTitlesCommandsAndFileFormats() {
        #expect(Tabs.allCases.allSatisfy { $0.matches("  ") })
        #expect(Tabs.general.matches("finder"))
        #expect(Tabs.actions.matches(AppLocalization.localized("Move To")))
        #expect(Tabs.archiveAssociations.matches("zip"))
        #expect(Tabs.management.matches("  Export Settings "))
        #expect(!Tabs.about.matches("copy path"))
    }

    @Test func settingsPagesHaveDistinctLocalizedTitlesAndScopedFinderNotices() {
        let titles = Tabs.allCases.map { AppLocalization.localized($0.titleKey) }
        #expect(Set(titles).count == Tabs.allCases.count)
        #expect(Set(Tabs.allCases.filter(\.showsFinderNotice)) ==
                [.actions, .apps, .newFile, .cdirs, .archiveMenu, .pgpPreferences])
    }

    @Test func finderInstructionsOnlyAppearWhenTheExtensionIsInactive() {
        #expect(FinderExtensionStatus.unknown.instructions == nil)
        #expect(FinderExtensionStatus.enabled.instructions == nil)
        #expect(FinderExtensionStatus.inactive.instructions == FinderExtensionStatus.checkInstructions)
        #expect(FinderExtensionStatus.enabled.description == AppLocalization.localized("Extension enabled"))
        #expect(FinderExtensionStatus.inactive.description == AppLocalization.localized("Extension inactive"))
    }

    @Test func resourceMonitorSearchFindsMenuLabelsAndLocalizedControls() {
        let monitors = SettingsModule.resourceMonitor.tabs
        for (label, tab) in [("CPU", Tabs.monitorCPU), ("ram", .monitorMemory), (" SSD ", .monitorDisk), ("net", .monitorNetwork),
                              ("GPU", .monitorGPU), ("Sensors", .monitorSensors)] {
            #expect(monitors.filter { $0.matches(label) } == [tab])
            #expect(tab.matches(AppLocalization.localized(tab.titleKey)))
            #expect(tab.monitorKind?.settingsTab == tab)
        }
        for key in ["Look up public IP address", "Check Internet connectivity"] {
            #expect(monitors.filter { $0.matches(Kit.localizedString(key)) } == [.monitorNetwork])
        }
        #expect(monitors.allSatisfy { $0.matches("Stats") && $0.matches(AppLocalization.localized("Resource Monitor")) })
        for kind in ResourceMonitorKind.allCases {
            #expect(kind.settingsPane(matching: Kit.localizedString("Keyboard shortcut")) == .popup)
            #expect(kind.settingsPane(matching: AppLocalization.localized("Widgets")) == .widgets)
        }
        #expect(ResourceMonitorKind.gpu.settingsPane(matching: Kit.localizedString("GPU to show")) == .module)
        #expect(ResourceMonitorKind.gpu.settingsPane(matching: "Tachometer") == .widgets)
        #expect(ResourceMonitorKind.sensors.settingsPane(matching: Kit.localizedString("HID sensors")) == .module)
        #expect(ResourceMonitorKind.sensors.settingsPane(matching: Kit.localizedString("Temperature units")) == .module)
        #expect(ResourceMonitorKind.sensors.settingsPane(matching: "Stack widget") == .widgets)
        #expect(ResourceMonitorKind.cpu.settingsPane(matching: "Line chart widget") == .widgets)
        #expect(ResourceMonitorKind.memory.settingsPane(matching: Kit.localizedString("Show RAM label")) == .widgets)
        #expect(ResourceMonitorKind.disk.settingsPane(matching: "SMART") == .module)
        #expect(ResourceMonitorKind.network.settingsPane(matching: Kit.localizedString("Address display")) == .popup)
    }

    @Test func monitorSettingsMountOnlyTheRequestedNativeControls() async throws {
        let suite = "cat-monitor-navigation-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let modules = Dictionary(uniqueKeysWithValues: ResourceMonitorKind.allCases.map { ($0, MonitorSpy()) })
        let monitors = ResourceMonitorService(defaults: defaults, center: NotificationCenter()) { modules[$0]! }
        monitors.start()
        defer { monitors.stop() }

        // A gear request can arrive before the settings scene exists.
        monitors.requestSettings(for: .cpu)
        let content = SettingsView(initialTab: .monitorDisk, decryption: PGPDecryptionWindowPresenter())
            .environmentObject(monitors)
            .environmentObject(AppState(menuDefaults: defaults))
            .frame(width: 960, height: 700)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }

        func checkMounted(_ kind: ResourceMonitorKind?) async throws {
            let target = kind.flatMap { modules[$0]?.controls.first }
            for _ in 0..<60 {
                host.layoutSubtreeIfNeeded()
                let mounted = modules.values.flatMap(\.controls).filter { $0.window === window }
                if monitors.requestedSettings == nil,
                   mounted.count == (target == nil ? 0 : 1), mounted.first === target { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Unexpected native settings controls for \(String(describing: kind))")
        }
        try await checkMounted(.cpu)
        for kind in [ResourceMonitorKind.memory, .disk, .network, .gpu, .sensors, .cpu] {
            monitors.setEnabled(true, for: kind)
            monitors.requestSettings(for: kind)
            try await checkMounted(kind)
        }
        monitors.setEnabled(false, for: .cpu)
        try await checkMounted(nil)
        monitors.setEnabled(true, for: .cpu)
        try await checkMounted(.cpu)
        #expect(modules.values.allSatisfy { !$0.previewVisible })
    }

    @Test func monitorPreviewGearRequestsTheMatchingSettingsPage() async throws {
        let suite = "cat-monitor-window-\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let center = NotificationCenter()
        let requests = SettingsWindowRequests(center: center)
        let monitors = ResourceMonitorService(defaults: defaults, center: center) { _ in MonitorSpy() }
        monitors.start()
        defer { monitors.stop() }

        for (index, kind) in ResourceMonitorKind.allCases.enumerated() {
            monitors.setEnabled(true, for: kind)
            monitors.openModule(kind)
            let window = try #require(monitors.monitorWindow)
            let module = try #require(monitors.module(for: kind))
            #expect(module.previewView.window === window)
            monitors.setEnabled(false, for: kind)
            #expect(module.previewView.window == nil)
            monitors.setEnabled(true, for: kind)
            #expect(module.previewView.window === window)
            window.openSettings()
            #expect(!window.isVisible)
            #expect(module.previewView.window == nil)
            #expect(monitors.requestedSettings == kind)
            for _ in 0..<50 {
                if requests.generation == index + 1 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(requests.generation == index + 1)
        }
    }

    @Test func settingsTabsAreGroupedByFeatureModule() {
        let groupedTabs = SettingsModule.allCases.flatMap(\.tabs)

        #expect(groupedTabs.count == Tabs.allCases.count)
        #expect(Set(groupedTabs) == Set(Tabs.allCases))
        #expect(SettingsModule.rightClickTools.tabs == [.actions, .apps, .newFile, .cdirs])
        #expect(SettingsModule.resourceMonitor.tabs == [.monitorCPU, .monitorGPU, .monitorMemory, .monitorDisk, .monitorNetwork, .monitorSensors])
        #expect(SettingsModule.general.tabs == [.general, .management, .about])
        #expect(SettingsModule.archives.tabs == [.archives, .archiveMenu, .archiveAssociations])
        #expect(SettingsModule.openPGP.tabs == [.pgpPreferences, .pgpKeys, .pgpAssociations])
        #expect(SettingsModule.inputMethods.tabs == [.inputMethods, .inputRules])
        #expect(SettingsModule.allCases.allSatisfy { module in
            module.tabs.allSatisfy { $0.module == module }
        })
        #expect(SettingsModule.allCases.allSatisfy { $0.defaultTab.module == $0 })
    }

    @Test func settingsRequestsAreDeliveredWithoutMountedViews() async throws {
        // No MenuBarExtra or settings content is mounted. The Scene's receiver
        // must still deliver every manual launch/reopen request.
        let center = NotificationCenter()
        let requests = SettingsWindowRequests(center: center)
        for expected in 1...3 {
            center.post(name: .openSettingsRequested, object: nil)
            for _ in 0..<50 {
                if requests.generation == expected { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(requests.generation == expected)
        }
    }

    @Test func navigationRetainsPageStateAndOnlyActivatesTheSelectedPage() async throws {
        let model = NavigationProbe()
        let host = NSHostingView(rootView: NavigationHarness(model: model))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }

        func render(_ tab: Tabs) async throws {
            model.selection = tab
            host.layoutSubtreeIfNeeded()
            // Let SwiftUI finish appearance/environment callbacks between clicks.
            for _ in 0..<50 {
                if model.active[tab] == true && model.active.values.filter({ $0 }).count == 1 { return }
                try await Task.sleep(for: .milliseconds(10))
                host.layoutSubtreeIfNeeded()
            }
            Issue.record("The selected settings page did not become active")
        }

        try await render(.actions)
        let actionState = try #require(model.states[.actions])
        #expect(model.states.count == 1)

        try await render(.archives)
        let archiveState = try #require(model.states[.archives])
        #expect(model.active[.actions] == false)
        #expect(model.states.count == 2)

        try await render(.actions)
        #expect(model.states[.actions] == actionState)
        #expect(model.active[.archives] == false)
        try await render(.archives)
        #expect(model.states[.archives] == archiveState)
        #expect(model.appearances[.actions] == 1)
        #expect(model.appearances[.archives] == 1)
        #expect(model.states.count == 2)
    }
}

@MainActor
private final class NavigationProbe: ObservableObject {
    @Published var selection: Tabs = .actions
    var states: [Tabs: UUID] = [:]
    var active: [Tabs: Bool] = [:]
    var appearances: [Tabs: Int] = [:]
}

private struct NavigationHarness: View {
    @ObservedObject var model: NavigationProbe

    var body: some View {
        SettingsPageStack(selection: model.selection) { tab in
            NavigationProbePage(tab: tab, model: model)
        }
    }
}

private struct NavigationProbePage: View {
    let tab: Tabs
    let model: NavigationProbe
    @State private var state = UUID()
    @Environment(\.isSettingsPageActive) private var isActive

    var body: some View {
        Form { Text(tab.rawValue) }
            .onAppear { model.appearances[tab, default: 0] += 1 }
            .onChange(of: isActive, initial: true) {
                model.active[tab] = isActive
                model.states[tab] = state
            }
    }
}
