import Foundation
import SwiftData
import Testing
@testable import Cat

@MainActor
struct RuntimeSettingsTests {
    @Test func settingsReplacementRefreshesServicesOnlyAfterSuccess() async throws {
        let suite = "cat-runtime-settings-\(UUID())"
        let backup = FileManager.default.temporaryDirectory.appendingPathComponent("\(suite).plist")
        defer { try? FileManager.default.removeItem(at: backup) }
        let container = try SharedDataManager.makeInMemoryContainer()
        let defaults = try AppPreferences(container: container)
        let state = AppState(configService: ConfigService(modelContext: ModelContext(container)), menuDefaults: defaults)
        let inputMethods = InputMethodService(defaults: defaults)
        let monitors = ResourceMonitorService(defaults: defaults, center: NotificationCenter())
        var resets = 0
        let runtime = RCRuntime(state: state, inputMethods: inputMethods, monitors: monitors) { service in
            // Keep the user's real Stats preferences untouched.
            service.resetConfiguration { resets += 1 }
        }
        inputMethods.update { $0.remember = true }
        monitors.setEnabled(true, for: .gpu)
        try await runtime.state.exportSettings(to: backup)

        try runtime.state.resetSettings()
        #expect(inputMethods.configuration == InputMethodConfiguration())
        #expect(!monitors.isEnabled(.gpu))
        #expect(resets == 1)

        try await runtime.state.restoreSettings(from: backup)
        #expect(inputMethods.configuration.remember)
        #expect(monitors.isEnabled(.gpu))
        #expect(resets == 1)

        // Make a spurious reload observable even though the invalid backup cannot be applied.
        defaults.set(nil, forKey: InputMethodService.storageKey)
        defaults.set(nil, forKey: ResourceMonitorKind.gpu.preferenceKey)
        let unsupported = SettingsBackup(version: 2, configuration: Data())
        try PropertyListEncoder().encode(unsupported).write(to: backup)
        await #expect(throws: SettingsBackupError.self) { try await runtime.state.restoreSettings(from: backup) }
        #expect(inputMethods.configuration.remember)
        #expect(monitors.isEnabled(.gpu))
        #expect(resets == 1)
    }
}
