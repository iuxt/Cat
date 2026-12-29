import SwiftUI

extension ResourceMonitorKind {
    var settingsTab: Tabs {
        switch self {
        case .cpu: .monitorCPU
        case .gpu: .monitorGPU
        case .sensors: .monitorSensors
        case .memory: .monitorMemory
        case .disk: .monitorDisk
        case .network: .monitorNetwork
        }
    }
}

enum Tabs: String, CaseIterable, Identifiable {
    // Declaration order determines the order within each sidebar group.
    // Monitor pages use ResourceMonitorKind.sidebarOrder.
    case actions = "Common Actions"
    case apps = "Open With"
    case newFile = "New File"
    case cdirs = "Common Dir"

    case archives = "Compression"
    case archiveMenu = "Archive Menu"
    case archiveAssociations = "Archive Associations"

    case pgpPreferences = "Signing & Encryption"
    case pgpKeys = "Key Management"
    case pgpAssociations = "PGP File Associations"

    case inputMethods = "Switching Preferences"
    case inputRules = "Application Rules"

    case monitorCPU = "CPU"
    case monitorGPU = "GPU"
    case monitorMemory = "Memory"
    case monitorDisk = "Disk"
    case monitorNetwork = "Network"
    case monitorSensors = "Sensors"

    case general = "Startup & Finder"
    case management = "Settings Management"
    case about = "About"

    var id: String { rawValue }
    var titleKey: String { rawValue }
    var monitorKind: ResourceMonitorKind? {
        ResourceMonitorKind.allCases.first { $0.settingsTab == self }
    }

    @MainActor func matches(_ search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty || Self.searchText[self]?.localizedStandardContains(query) == true
            || monitorKind?.settingsPane(matching: query) != nil
    }

    // English labels and their translations are fixed for the lifetime of the app.
    // Keep each label on its own line so a phrase cannot span adjacent controls.
    @MainActor private static let searchText = Dictionary(uniqueKeysWithValues: allCases.map { tab in
        let keys = [tab.titleKey, tab.module.titleKey] + tab.searchKeys
        var labels = keys.flatMap { [$0, AppLocalization.localized($0)] }
        if tab == .archiveAssociations { labels += FileAssociationFormat.archives.map(\.id) }
        if tab == .pgpAssociations { labels += FileAssociationFormat.pgp.map(\.id) }
        return (tab, labels.joined(separator: "\n"))
    })

    @MainActor private var searchKeys: [String] {
        switch self {
        case .general: ["Startup & Menu Bar", "Finder Extension", "Launch at login", "Show Cat tools icon in menu bar"]
        case .monitorCPU, .monitorGPU, .monitorMemory, .monitorDisk, .monitorNetwork, .monitorSensors: ["Menu Bar"]
        case .management: ["Backup", "Export Settings", "Import Settings", "Logs", "Export Logs…", "Reset All Settings…"]
        case .actions: ["Collapse actions menu", "Menu Items", "Restore Defaults"] + ActionSettingsGroup.common.defaults.map(\.name)
        case .archiveMenu: ["Collapse compression and extraction menu", "Menu Items", "Restore Defaults"]
            + ActionSettingsGroup.archives.defaults.map(\.name)
        case .archives: ["Compression Level", "Compression CPU Threads", "Exclude Files", "Archive Format",
                         "Exclude matching files", "Exclusion List", "Reset Compression Settings…"]
        case .apps: ["Add App", "Toolbar", "Context Menu", "Icon Style", "Collapse apps menu", "Menu Preview"]
        case .newFile: ["File Types", "Choose Template File", "Default Open App", "Collapse new file menu",
                        "Add File Type", "Edit File Type", "Delete File Type", "Restore Defaults"]
        case .cdirs: ["Add Folder", "Enable common folders", "Collapse common folders menu", "Remove Folder"]
        case .inputMethods: ["Automatically switch input methods", "Default Input Method", "Current Input Method",
                             "Refresh Input Methods", "Remember input method for each application"]
        case .inputRules: ["Add Application…", "Assigned Input Methods", "Enable Automatic Switching", "Remove Rule"]
        case .archiveAssociations: ["File Associations", "Archive Formats", "Associate Selected Formats"]
        case .pgpAssociations: ["File Associations", "PGP Formats", "Set as Default"]
        case .pgpKeys: ["Import Keys…", "New Key Pair…", "Export Public Key…"]
        case .pgpPreferences: ["PGP Encryption", "PGP Decryption", "Signature Verification", "Keyring Directory",
                               "Encrypted File Format", "Encrypt each file separately by default",
                               FileTool.encrypt.rawValue, FileTool.verify.rawValue, FileTool.decrypt.rawValue]
        case .about: ["Check for Updates"]
        }
    }

    var showsFinderNotice: Bool {
        switch self {
        case .actions, .apps, .newFile, .cdirs, .archiveMenu, .pgpPreferences: true
        default: false
        }
    }

    var icon: String {
        switch self {
        case .inputMethods: "character.bubble"
        case .inputRules: "app.badge"
        case .general: "power"
        case .monitorCPU, .monitorGPU, .monitorMemory, .monitorDisk, .monitorNetwork, .monitorSensors: monitorKind?.symbol ?? "waveform.path.ecg"
        case .management: "externaldrive"
        case .apps: "app.badge"
        case .actions: "bolt"
        case .archives: "archivebox"
        case .archiveMenu: "list.bullet"
        case .archiveAssociations: "doc.zipper"
        case .pgpPreferences: "lock.doc"
        case .pgpKeys: "key"
        case .pgpAssociations: "doc.badge.gearshape"
        case .newFile: "doc.badge.plus"
        case .cdirs: "folder"
        case .about: "info.circle"
        }
    }

    var module: SettingsModule {
        switch self {
        case .actions, .apps, .newFile, .cdirs: .rightClickTools
        case .archives, .archiveMenu, .archiveAssociations: .archives
        case .pgpPreferences, .pgpKeys, .pgpAssociations: .openPGP
        case .inputMethods, .inputRules: .inputMethods
        case .monitorCPU, .monitorGPU, .monitorMemory, .monitorDisk, .monitorNetwork, .monitorSensors: .resourceMonitor
        case .general, .management, .about: .general
        }
    }
}

enum SettingsModule: String, CaseIterable, Identifiable {
    case rightClickTools, archives, openPGP, inputMethods, resourceMonitor, general

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .rightClickTools: "Right-click Tools"
        case .archives: "Archive Tools"
        case .openPGP: "OpenPGP"
        case .inputMethods: "Input Method Switching"
        case .resourceMonitor: "Resource Monitor"
        case .general: "General"
        }
    }

    var color: Color {
        switch self {
        case .rightClickTools: .blue
        case .archives: .orange
        case .openPGP: .teal
        case .inputMethods: .purple
        case .resourceMonitor: .green
        case .general: .gray
        }
    }

    var tabs: [Tabs] {
        if self == .resourceMonitor { return ResourceMonitorKind.sidebarOrder.map(\.settingsTab) }
        return Tabs.allCases.filter { $0.module == self }
    }
}

struct SettingsSidebarSection: Identifiable {
    let module: SettingsModule
    let tabs: [Tabs]
    var id: SettingsModule { module }

    @MainActor private static let all = SettingsModule.allCases.map { Self(module: $0, tabs: $0.tabs) }

    @MainActor static func matching(_ search: String) -> [Self] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        return all.compactMap { section in
            let tabs = section.tabs.filter { $0.matches(query) }
            return tabs.isEmpty ? nil : Self(module: section.module, tabs: tabs)
        }
    }

    // Preserve sidebar order for browsing. Return should prefer a page named
    // by the query over an earlier keyword, e.g. CPU over Compression CPU Threads.
    @MainActor static func preferredTab(for search: String) -> Tabs? {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        if let monitor = ResourceMonitorKind.settingsAbbreviations[query.uppercased()] {
            return monitor.settingsTab
        }
        let sections = matching(query)
        let exact = sections.lazy.flatMap(\.tabs).first { tab in
            tab.titleKey.localizedCaseInsensitiveCompare(query) == .orderedSame
                || AppLocalization.localized(tab.titleKey).localizedCaseInsensitiveCompare(query) == .orderedSame
        }
        return exact ?? sections.first?.tabs.first
    }
}
