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
        guard !query.isEmpty else { return true }
        if self == .archiveAssociations || self == .pgpAssociations {
            let formats = self == .archiveAssociations ? FileAssociationFormat.archives : FileAssociationFormat.pgp
            if formats.contains(where: { $0.id.localizedStandardContains(query) }) { return true }
        }
        if monitorKind?.settingsPane(matching: query) != nil { return true }
        let keywords: [String] = switch self {
        case .general: ["Startup & Menu Bar", "Finder Extension", "Launch at login", "Show Cat tools icon in menu bar"]
        case .monitorCPU, .monitorGPU, .monitorMemory, .monitorDisk, .monitorNetwork, .monitorSensors: ["Menu Bar"]
        case .management: ["Backup", "Export Settings", "Import Settings", "Logs", "Reset All Settings…"]
        case .actions: ActionSettingsGroup.common.defaults.map(\.name)
        case .archiveMenu: ActionSettingsGroup.archives.defaults.map(\.name)
        case .archives: ["Compression Level", "Compression CPU Threads", "Exclude Files", "Archive Format"]
        case .apps: ["Add App", "Toolbar", "Context Menu", "Icon Style"]
        case .newFile: ["File Types", "Choose Template File", "Default Open App"]
        case .cdirs: ["Add Folder", "Enable common folders"]
        case .inputMethods: ["Default Input Method", "Remember input method for each application"]
        case .inputRules: ["Add Application…"]
        case .archiveAssociations, .pgpAssociations: ["File Associations"]
        case .pgpKeys: ["Import Keys…", "New Key Pair…", "Export Public Key…"]
        case .pgpPreferences: ["PGP Encryption", "PGP Decryption", "Signature Verification", "Keyring Directory"]
        case .about: ["Check for Updates"]
        }
        return ([titleKey, module.titleKey] + keywords).contains { key in
            key.localizedStandardContains(query) || AppLocalization.localized(key).localizedStandardContains(query)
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

    @MainActor static func matching(_ search: String) -> [Self] {
        SettingsModule.allCases.compactMap { module in
            let tabs = module.tabs.filter { $0.matches(search) }
            return tabs.isEmpty ? nil : Self(module: module, tabs: tabs)
        }
    }
}
