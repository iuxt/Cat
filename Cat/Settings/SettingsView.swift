//
//  SettingsView.swift
//  Cat
//
//  Created by 李旭 on 2024/4/4.
//

import AppKit
import SwiftUI

struct SettingsRemoval: Identifiable {
    let id = UUID()
    let name: String
    let undo: () -> Void
}

/// Keep lightweight state and pending operations per window, independent of
/// which pages currently have controls mounted.
private final class SettingsPageStore {
    let management = SettingsManagementState()
    let archiveAssociations = FileAssociationState()
    let pgpAssociations = FileAssociationState()
    let pgpKeys = PGPKeyManagementState()
    private var states: [Tabs: SettingsPageState] = [:]

    subscript(tab: Tabs) -> SettingsPageState {
        if let state = states[tab] { return state }
        let state = SettingsPageState()
        states[tab] = state
        return state
    }
}

@available(macOS 27, *)
struct SettingsView: View {
    @State private var selectedTab: Tabs
    @State private var visibility: NavigationSplitViewVisibility = .all
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    @State private var removal: SettingsRemoval?
    @State private var monitorPane = MonitorSettingsPane.module
    @State private var pages = SettingsPageStore()
    @State private var finderExtensionStatus: FinderExtensionStatus = .unknown
    @Environment(\.isSettingsWindowVisible) private var windowVisible
    @Environment(\.controlActiveState) private var windowActivity
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var monitors: ResourceMonitorService
    @EnvironmentObject private var updateManager: UpdateManager

    private let decryption: PGPDecryptionWindowPresenter

    init(initialTab: Tabs = .actions, decryption: PGPDecryptionWindowPresenter) {
        self.decryption = decryption
        _selectedTab = State(initialValue: initialTab)
    }

    @ViewBuilder private func page(for tab: Tabs) -> some View {
        switch tab {
        case .inputMethods:
            InputMethodSettingsView(section: .preferences, removal: $removal)
        case .inputRules:
            InputMethodSettingsView(section: .applicationRules, removal: $removal)
        case .general:
            GeneralSettingsTabView(finderExtensionStatus: finderExtensionStatus)
        case .monitorCPU, .monitorGPU, .monitorMemory, .monitorDisk, .monitorNetwork, .monitorSensors:
            if let kind = tab.monitorKind {
                ResourceMonitorSettingsView(kind: kind, pane: $monitorPane, revealRequest: pages[tab].revealRequest)
            }
        case .management:
            SettingsManagementView(state: pages.management)
        case .apps:
            AppsSettingsTabView()
        case .actions:
            ActionSettingsTabView()
        case .archives:
            ArchiveSettingsTabView(section: .compression)
        case .archiveMenu:
            ArchiveSettingsTabView(section: .contextMenu)
        case .archiveAssociations:
            FileAssociationSettingsView(
                title: "Archive Formats",
                footer: "Choose formats to open with Cat by default. Double-clicking an associated archive opens the file browser and preview window.",
                formats: FileAssociationFormat.archives, state: pages.archiveAssociations
            )
        case .pgpPreferences:
            PGPSettingsView(decryption: decryption)
        case .pgpKeys:
            PGPKeyManagementView(state: pages.pgpKeys)
        case .pgpAssociations:
            FileAssociationSettingsView(
                title: "PGP Formats",
                footer: "Double-click an associated file in Finder to open the decryption window.",
                formats: FileAssociationFormat.pgp, state: pages.pgpAssociations
            )
        case .newFile:
            NewFileSettingsTabView()
        case .cdirs:
            CommonDirsSettingTabView(removal: $removal)
        case .about:
            AboutSettingsTabView(updateManager: updateManager)
        }
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 232, max: 300)
        } detail: {
            VStack(spacing: 0) {
                SettingsPageStack(selection: selectedTab) { tab in
                    if tab == .pgpKeys {
                        page(for: tab)
                            .padding(.horizontal, 24)
                            .padding(.top, 18)
                            .padding(.bottom, 24)
                    } else {
                        SettingsPageScroll(state: pages[tab]) {
                            VStack(alignment: .leading, spacing: 20) {
                                if finderExtensionStatus == .inactive && tab.showsFinderNotice {
                                    finderExtensionNotice
                                }
                                page(for: tab)
                            }
                            .frame(maxWidth: 780, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.top, 18)
                            .padding(.bottom, 24)
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                .disabled(appState.loadError != nil)
                .overlay {
                    if let error = appState.loadError {
                        ContentUnavailableView {
                            Label(AppLocalization.localized("Settings could not be loaded"), systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(error)
                        } actions: {
                            Button(AppLocalization.localized("Retry")) { appState.refresh() }
                        }
                        .background(.background)
                    }
                }
                if let removal, appState.loadError == nil {
                    Divider()
                    HStack {
                        Text(String(format: AppLocalization.localized("Removed “%@”"), removal.name))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button(AppLocalization.localized("Undo"), systemImage: "arrow.uturn.backward") {
                            self.removal = nil
                            removal.undo()
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 10)
                    .task(id: removal.id) {
                        do { try await Task.sleep(for: .seconds(8)) }
                        catch { return }
                        if self.removal?.id == removal.id { self.removal = nil }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(Text(appLocalized: selectedTab.titleKey))
            .buttonStyle(.automatic)
            .toggleStyle(.switch)
            .pickerStyle(.menu)
            .labeledContentStyle(SettingsValueStyle())
        }
        .navigationSplitViewStyle(.balanced)
        .onKeyPress(keys: ["f"], phases: .down) { event in
            guard event.modifiers == .command else { return .ignored }
            visibility = .all
            searchFocused = true
            return .handled
        }
        .onSubmit(of: .search) { submitSearch() }
        .onChange(of: selectedTab) { removal = nil }
        .onChange(of: monitors.requestedSettings, initial: true) {
            guard let kind = monitors.requestedSettings else { return }
            monitors.requestedSettings = nil
            search = ""
            searchFocused = false
            visibility = .all
            pages[kind.settingsTab].reveal()
            monitorPane = .module
            selectedTab = kind.settingsTab
        }
        .task(id: finderCheckActivity) {
            guard let activity = finderCheckActivity else { return }
            while !Task.isCancelled {
                finderExtensionStatus = .current
                // Only poll while the status is visible behind System Settings.
                // Regaining focus always triggers a fresh check.
                guard activity != .key else { return }
                do { try await Task.sleep(for: .seconds(2), tolerance: .milliseconds(400)) }
                catch { return }
            }
        }
        .alert(
            Text(appLocalized: "Settings could not be saved"),
            isPresented: Binding(
                get: { appState.lastSaveError != nil },
                set: { if !$0 { appState.clearSaveError() } }
            )
        ) {
            Button(AppLocalization.localized("OK"), role: .cancel) { appState.clearSaveError() }
        } message: {
            Text(appState.lastSaveError ?? "")
        }
    }

    private var finderCheckActivity: ControlActiveState? {
        guard windowVisible, selectedTab.showsFinderNotice || selectedTab == .general else { return nil }
        return windowActivity
    }

    private var finderExtensionNotice: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(appLocalized: "The Finder extension is inactive")
                    .fontWeight(.semibold)
                Text(appLocalized: FinderExtensionStatus.checkInstructions)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button(AppLocalization.localized("Open System Settings"), action: FinderExtensionStatus.openSystemSettings)
        }
        .padding(12)
        .background(.orange.opacity(0.09), in: .rect(cornerRadius: 8))
        .frame(maxWidth: .infinity)
    }

    private var sidebarSections: [SettingsSidebarSection] {
        SettingsSidebarSection.matching(search)
    }

    private func submitSearch() {
        guard let tab = SettingsSidebarSection.preferredTab(for: search) else { return }
        select(tab)
    }

    private func select(_ tab: Tabs) {
        if let kind = tab.monitorKind {
            if !search.isEmpty { pages[tab].reveal() }
            monitorPane = kind.settingsPane(matching: search) ?? .module
        }
        selectedTab = tab
    }

    private var sidebar: some View {
        let sections = sidebarSections
        // Filtering can remove the current row. Keep its detail alive until a new selection.
        let selection = Binding<Tabs?>(
            get: { sections.contains(where: { $0.tabs.contains(selectedTab) }) ? selectedTab : nil },
            set: { if let tab = $0 { select(tab) } }
        )
        return List(selection: selection) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.tabs) { tab in
                        HStack {
                            Label {
                                Text(appLocalized: tab.titleKey)
                                    .lineLimit(2)
                            } icon: {
                                Image(systemName: tab.icon)
                                    .foregroundStyle(section.module.color)
                            }
                            if let kind = tab.monitorKind, !monitors.isEnabled(kind) {
                                Spacer(minLength: 4)
                                Text(appLocalized: "Monitoring off")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .tag(tab)
                    }
                } header: {
                    Text(appLocalized: section.module.titleKey)
                }
            }
        }
        // Replace the section hierarchy as a unit when a query adds or removes
        // groups. This keeps AppKit from changing selection during a row update.
        .id(sections.map(\.id))
        .listStyle(.sidebar)
        .accessibilityLabel(AppLocalization.localized("Settings"))
        .overlay {
            if sections.isEmpty {
                Text(appLocalized: "No matching items").foregroundStyle(.secondary)
            }
        }
        .searchable(text: $search, placement: .sidebar, prompt: Text(appLocalized: "Search Settings"))
        .searchFocused($searchFocused)
    }
}

#Preview {
    SettingsView(decryption: PGPDecryptionWindowPresenter())
        .environmentObject(AppState())
        .environmentObject(InputMethodService())
        .environmentObject(ResourceMonitorService())
        .environmentObject(UpdateManager())
        .frame(width: 960, height: 700)
}
