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

    @Test func submittingSearchPrioritizesExactTitlesAndMonitorAbbreviations() {
        let results = SettingsSidebarSection.matching("CPU").flatMap(\.tabs)
        #expect(results.contains(.archives))
        #expect(results.contains(.monitorCPU))
        for (query, tab) in [(" cpu ", Tabs.monitorCPU), ("Gpu", .monitorGPU), ("ram", .monitorMemory),
                             ("SSD", .monitorDisk), ("NET", .monitorNetwork)] {
            #expect(SettingsSidebarSection.preferredTab(for: query) == tab)
        }
        for tab in Tabs.allCases {
            #expect(SettingsSidebarSection.preferredTab(for: tab.titleKey) == tab)
            #expect(SettingsSidebarSection.preferredTab(for: AppLocalization.localized(tab.titleKey)) == tab)
        }
        #expect(SettingsSidebarSection.preferredTab(for: "Compression CPU Threads") == .archives)
        #expect(SettingsSidebarSection.preferredTab(for: "File Associations") == .archiveAssociations)
        #expect(SettingsSidebarSection.preferredTab(for: "  ") == nil)
        #expect(SettingsSidebarSection.preferredTab(for: "no such setting") == nil)
    }

    @Test func searchFindsVisibleControlLabelsInEnglishAndTheAppLanguage() {
        for (label, tab) in [("Automatically switch input methods", Tabs.inputMethods),
                             ("Collapse actions menu", .actions), ("Collapse apps menu", .apps),
                             ("Collapse new file menu", .newFile), ("Add File Type", .newFile),
                             ("Collapse common folders menu", .cdirs),
                             ("Collapse compression and extraction menu", .archiveMenu),
                             ("Exclude matching files", .archives)] {
            for query in [label, AppLocalization.localized(label)] {
                #expect(SettingsSidebarSection.preferredTab(for: query) == tab)
            }
        }
    }

    @Test func sidebarSearchPreservesOrderAndOmitsEmptySections() {
        let all = SettingsSidebarSection.matching("  ")
        #expect(all.map(\.module) == SettingsModule.allCases)
        #expect(all.flatMap(\.tabs) == SettingsModule.allCases.flatMap(\.tabs))

        let associations = SettingsSidebarSection.matching("File Associations")
        #expect(associations.map(\.module) == [.archives, .openPGP])
        #expect(associations.flatMap(\.tabs) == [.archiveAssociations, .pgpAssociations])
        #expect(SettingsSidebarSection.matching("no such setting").isEmpty)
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
        for key in ["Traffic source", "Network interface"] {
            #expect(monitors.filter { $0.matches(Kit.localizedString(key)) } == [.monitorNetwork])
        }
        #expect(monitors.allSatisfy { $0.matches("Stats") && $0.matches(AppLocalization.localized("Resource Monitor")) })
        for kind in ResourceMonitorKind.allCases {
            #expect(kind.settingsPane(matching: "Keyboard shortcut") == nil)
            #expect(kind.settingsPane(matching: "Open popup") == nil)
            #expect(kind.settingsPane(matching: AppLocalization.localized("Popup")) == (kind == .gpu ? nil : .popup))
            #expect(kind.settingsPane(matching: AppLocalization.localized("Widgets")) == .widgets)
        }
        #expect(ResourceMonitorKind.gpu.settingsPane(matching: Kit.localizedString("GPU to show")) == .module)
        #expect(ResourceMonitorKind.gpu.settingsPane(matching: "Tachometer") == .widgets)
        #expect(ResourceMonitorKind.sensors.settingsPane(matching: Kit.localizedString("HID sensors")) == .module)
        #expect(ResourceMonitorKind.sensors.settingsPane(matching: Kit.localizedString("Temperature units")) == .module)
        #expect(ResourceMonitorKind.sensors.settingsPane(matching: "Stack widget") == .widgets)
        #expect(ResourceMonitorKind.cpu.settingsPane(matching: "Line chart widget") == .widgets)
        #expect(ResourceMonitorKind.memory.settingsPane(matching: Kit.localizedString("Show RAM label")) == .widgets)
        for key in ["Bar chart widget", "Color by core type", "Ring chart", "Per core"] {
            #expect(ResourceMonitorKind.cpu.settingsPane(matching: Kit.localizedString(key)) == .widgets)
        }
        #expect(ResourceMonitorKind.disk.settingsPane(matching: "Read/write speeds") == .widgets)
        #expect(ResourceMonitorKind.network.settingsPane(matching: "Network chart widget") == .widgets)
        #expect(ResourceMonitorKind.disk.settingsPane(matching: "SMART") == .module)
        #expect(ResourceMonitorKind.network.settingsPane(matching: Kit.localizedString("Swap upload and download")) == .popup)
    }

    @Test func monitorSettingsMountOnlyTheRequestedSwiftUIPane() async throws {
        let defaults = try AppPreferences(container: SharedDataManager.makeInMemoryContainer())
        let modules = Dictionary(uniqueKeysWithValues: ResourceMonitorKind.allCases.map { ($0, MonitorSpy()) })
        let center = NotificationCenter()
        let monitors = ResourceMonitorService(defaults: defaults, center: center) { modules[$0]! }
        monitors.start()
        defer { monitors.stop() }

        // A popup request can arrive before the settings scene exists.
        center.post(name: .toggleSettings, object: nil, userInfo: ["module": "CPU"])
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
            for _ in 0..<60 {
                host.layoutSubtreeIfNeeded()
                if monitors.requestedSettings == nil,
                   modules.allSatisfy({ key, module in
                       module.mounted == (key == kind ? [MonitorSettingsPane.module.rawValue] : [])
                   }) { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Unexpected settings panes for \(String(describing: kind))")
        }
        try await checkMounted(.cpu)
        for kind in [ResourceMonitorKind.memory, .disk, .network, .gpu, .sensors, .cpu] {
            monitors.setEnabled(true, for: kind)
            center.post(name: .toggleSettings, object: nil, userInfo: ["module": kind.rawValue])
            try await checkMounted(kind)
        }
        monitors.setEnabled(false, for: .cpu)
        try await checkMounted(nil)
        monitors.setEnabled(true, for: .cpu)
        try await checkMounted(.cpu)
        #expect(modules.values.allSatisfy { !$0.previewVisible })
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
        #expect(SettingsModule.allCases.allSatisfy { $0.tabs.first?.module == $0 })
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

        var previous = Tabs.archives
        for tab in Tabs.allCases where tab != .actions {
            try await render(tab)
            #expect(model.mounted == [previous, tab])
            previous = tab
        }
        try await render(.actions)
        #expect(model.mounted == [previous, .actions])
        #expect(model.states[.actions] != actionState)
        #expect(model.appearances[.actions] == 2)
    }

    @Test(arguments: [false, true])
    func remountedSettingsScrollRestoresPositionAndCanRevealTopAgain(keyTable: Bool) async throws {
        let state = SettingsPageState()
        let position = KeyTablePosition()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        defer { window.contentView = nil }
        func mount() -> NSHostingView<ScrollProbe> {
            let host = NSHostingView(rootView: ScrollProbe(state: state, table: keyTable ? position : nil))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return host
        }
        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for subview in view.subviews {
                if let scroll = scrollView(in: subview) { return scroll }
            }
            return nil
        }
        func waitFor(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
            for _ in 0..<80 {
                window.contentView?.layoutSubtreeIfNeeded()
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            let origin = window.contentView.flatMap(scrollView)?.contentView.bounds.origin
            Issue.record("Settings scroll position did not settle at \(String(describing: origin))", sourceLocation: sourceLocation)
        }
        let host = mount()
        let first = try #require(scrollView(in: host))
        try await waitFor { (first.documentView?.bounds.height ?? 0) >= 1200 }
        let targetX: CGFloat = keyTable ? 125 : 0
        if keyTable { try await waitFor { position.centerID != nil } }
        let firstCenter = position.centerID
        first.contentView.scroll(to: CGPoint(x: targetX, y: 780))
        first.reflectScrolledClipView(first.contentView)
        try await waitFor { abs(first.contentView.bounds.minY - 780) < 1 && (keyTable || abs(state.offset - 780) < 1) }
        if keyTable {
            try await waitFor { position.centerID != nil && position.centerID != firstCenter }
            position.save()
        } else {
            // Monitor controls detach while the page is inactive.
            host.rootView.active = false
            try await waitFor { (first.documentView?.bounds.height ?? 1200) <= 300 }
            #expect(abs(state.offset - 780) < 1)
            host.rootView.active = true
            try await waitFor { abs(first.contentView.bounds.minY - 780) < 1 }
        }
        window.contentView = nil
        let restored = try #require(scrollView(in: mount()))
        #expect(restored !== first)
        try await waitFor {
            abs(restored.contentView.bounds.minY - 780) < 1 && abs(restored.contentView.bounds.minX - targetX) < 1
        }
        if !keyTable {
            state.reveal()
            try await waitFor { abs(restored.contentView.bounds.minY) < 1 }
        }
    }
}

private struct ScrollProbe: View {
    struct Row: Identifiable { let id: String }
    let state: SettingsPageState
    let table: KeyTablePosition?
    var active = true

    var body: some View {
        if let table {
            Table((0..<100).map { Row(id: String($0)) }) {
                TableColumn("Name") { row in
                    Text(row.id).keyTableCell(row.id, in: table)
                }
                .width(min: 700, ideal: 700)
            }
            .preservingKeyTablePosition(table)
        } else {
            SettingsPageScroll(state: state) {
                if active { Color.clear.frame(width: 450, height: 1200) }
            }
            .environment(\.isSettingsPageActive, active)
        }
    }
}

@MainActor
private final class NavigationProbe: ObservableObject {
    @Published var selection: Tabs = .actions
    var states: [Tabs: UUID] = [:]
    var active: [Tabs: Bool] = [:]
    var appearances: [Tabs: Int] = [:]
    var mounted: Set<Tabs> = []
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
            .onAppear {
                model.appearances[tab, default: 0] += 1
                model.mounted.insert(tab)
            }
            .onDisappear { model.mounted.remove(tab) }
            .onChange(of: isActive, initial: true) {
                model.active[tab] = isActive
                model.states[tab] = state
            }
    }
}
