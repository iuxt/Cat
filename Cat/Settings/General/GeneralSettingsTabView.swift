//
//  GeneralSettingsTabView.swift
//  Cat
//
//  Created by 李旭 on 2024/4/10.
//

import FinderSync
import Observation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

@available(macOS 27, *)
struct GeneralSettingsTabView: View {
    let finderExtensionStatus: FinderExtensionStatus
    @AppStorage(PreferenceKeys.showMenuBarExtra, store: .group) private var showMenuBarExtra = true

    var body: some View {
        SettingsSection(
            "Startup & Menu Bar",
            footer: "Hiding the Cat tools icon leaves monitoring charts visible. Reopen Cat to access settings."
        ) {
            SettingsRow {
                LaunchAtLogin.Toggle { Text(appLocalized: "Launch at login") }
            }
            SettingsRow {
                SettingsSwitch("Show Cat tools icon in menu bar", isOn: $showMenuBarExtra)
            }
        }
        SettingsSection("Finder Extension", footer: finderExtensionStatus.instructions) {
            SettingsRow {
                SettingsItemLabel(title: finderExtensionStatus.description) {
                    Image(systemName: finderExtensionStatus.icon).foregroundStyle(finderExtensionStatus.color)
                }
                Spacer()
                FinderSettingsButton()
            }
        }
    }
}

// Backup and log operations may outlive the settings page that started them.
@MainActor @Observable
final class SettingsManagementState {
    @ObservationIgnored @AppLog(category: "settings-general") private var logger
    private(set) var isBusy = false
    private(set) var message: String?
    private(set) var failed = false

    var export: CatFileExport?

    func completeExport(_ result: Result<String, Error>) {
        switch result {
        case .success(let success):
            message = success
            failed = false
        case .failure(let error):
            message = error.localizedDescription
            failed = true
        }
    }

    func perform(_ operation: @escaping @MainActor () async throws -> String?) {
        guard !isBusy else { return }
        isBusy = true
        Task { @MainActor in
            defer { isBusy = false }
            do {
                message = try await operation()
                failed = false
            } catch {
                message = error.localizedDescription
                failed = true
                logger.error("Settings operation failed: \(error.localizedDescription)")
            }
        }
    }
}

struct SettingsManagementView: View {
    @Bindable var state: SettingsManagementState
    @EnvironmentObject private var appState: AppState
    @State private var confirmingReset = false
    @State private var backupToImport: URL?
    @State private var importing = false

    var body: some View {
        Group {
            SettingsSection(
                "Backup",
                footer: "Backups include settings and templates. Login items and file associations are managed separately. Back up OpenPGP keys separately before migrating."
            ) {
                SettingsRow {
                    Text(appLocalized: "Export Settings")
                    Spacer()
                    Button(AppLocalization.localized("Export…"), action: exportSettings)
                }
                SettingsRow {
                    Text(appLocalized: "Import Settings")
                    Spacer()
                    Button(AppLocalization.localized("Import…")) { importing = true }
                }
            }
            .disabled(state.isBusy)

            SettingsSection("Maintenance") {
                SettingsRow {
                    Text(appLocalized: "Logs")
                    Spacer()
                    Button(AppLocalization.localized("Export Logs…"), action: exportLogs)
                }
                SettingsRow {
                    Text(appLocalized: "Restore Defaults")
                    Spacer()
                    Button(AppLocalization.localized("Reset All Settings…")) { confirmingReset = true }
                }
            }
            .disabled(state.isBusy)

            if state.isBusy {
                ProgressView(AppLocalization.localized("Working on settings…"))
                    .controlSize(.small)
            } else if let message = state.message {
                Label(message, systemImage: state.failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(state.failed ? Color.orange : Color.secondary)
                    .textSelection(.enabled)
            }
        }
        .catFileExporter($state.export, completion: state.completeExport)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.propertyList]) { result in
            if case .success(let url) = result { backupToImport = url }
        }
        .alert(Text(appLocalized: "Reset All Settings?"), isPresented: $confirmingReset) {
            Button(AppLocalization.localized("Cancel"), role: .cancel) {}
            Button(AppLocalization.localized("Reset"), role: .destructive, action: resetAllSettings)
        } message: {
            Text(appLocalized: "This restores default app settings. Login items and file associations are kept. This action cannot be undone.")
        }
        .alert(Text(appLocalized: "Import Settings"), isPresented: Binding(
            get: { backupToImport != nil }, set: { if !$0 { backupToImport = nil } }
        ), presenting: backupToImport) { url in
            Button(AppLocalization.localized("Cancel"), role: .cancel) {}
            Button(AppLocalization.localized("Import…"), role: .destructive) { importSettings(from: url) }
        } message: { url in
            Text(url.lastPathComponent + "\n" + AppLocalization.localized("Importing a backup replaces the current app settings."))
        }
    }

    // MARK: - 设置管理

    private func exportSettings() {
        state.perform {
            state.export = try await CatFileExport(
                data: appState.settingsBackup(), filename: "Cat_Settings.plist", type: .propertyList,
                success: AppLocalization.localized("Settings exported. OpenPGP keys are not included.")
            )
            return nil
        }
    }

    private func importSettings(from url: URL) {
        state.perform { [appState] in
            try await appState.restoreSettings(from: url)
            return AppLocalization.localized("Settings imported.")
        }
    }

    private func exportLogs() {
        state.perform {
            state.export = try await CatFileExport(
                data: LogExporter.data(), filename: "Cat_Log.txt", type: .plainText,
                success: AppLocalization.localized("Logs exported.")
            )
            return nil
        }
    }

    private func resetAllSettings() {
        state.perform { [appState] in
            try appState.resetSettings()
            return AppLocalization.localized("Default settings restored.")
        }
    }
}

// MARK: - Finder 扩展状态

struct FinderSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(AppLocalization.localized("Open System Settings")) {
            openURL(FinderExtensionStatus.systemSettingsURL)
        }
    }
}

enum FinderExtensionStatus {
    case enabled
    case inactive
    case unknown

    static let checkInstructions = "Check Cat under Finder in System Settings > General > Login Items & Extensions. If it’s already on, check for duplicate copies of Cat."

    var instructions: String? {
        self == .inactive ? Self.checkInstructions : nil
    }

    static var current: Self {
        // Finder may not discover the installed extension even when the user
        // has enabled it. A negative result doesn't imply a permission denial.
        FIFinderSyncController.isExtensionEnabled ? .enabled : .inactive
    }

    static let systemSettingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!

    var icon: String {
        switch self {
        case .enabled:
            return "checkmark.circle.fill"
        case .inactive:
            return "circle"
        case .unknown:
            return "exclamationmark.triangle"
        }
    }

    var color: Color {
        switch self {
        case .enabled:
            return .green
        case .inactive:
            return .gray
        case .unknown:
            return .yellow
        }
    }

    var description: String {
        switch self {
        case .enabled:
            return AppLocalization.localized("Extension enabled")
        case .inactive:
            return AppLocalization.localized("Extension inactive")
        case .unknown:
            return AppLocalization.localized("Unknown")
        }
    }
}
