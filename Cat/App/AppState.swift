//
//  AppState.swift
//  Cat
//
//  运行时状态：持有配置数据的内存快照和菜单偏好设置。
//  配置持久化（SwiftData load/save）已抽到 ConfigService。
//

import Combine
import Foundation
import SwiftUI
import OSLog

@MainActor
final class AppState: ObservableObject, ActionStateProviding {
    @AppLog(category: "AppState")
    private var logger

    @Published private var snapshot = AppConfigData()
    @Published private(set) var loadError: String?
    @Published private(set) var lastSaveError: String?

    var apps: [OpenWithApp] { snapshot.apps }
    var actions: [RCAction] { snapshot.actions }
    var newFiles: [NewFile] { snapshot.newFiles }
    var cdirs: [CommonDir] { snapshot.commonDirs }

    private let configService: ConfigService
    private let management: SettingsManagementService
    private var preferenceErrors: AnyCancellable?
    private let menuDefaults: AppPreferences

    /// Called after a complete snapshot or preference change is visible to MenuService.
    var onMenuChange: (() -> Void)?

    enum SettingsReplacement { case restore, reset }

    /// Notify other services only after both the store and the menu have been updated.
    var onSettingsReplaced: ((SettingsReplacement) -> Void)?

    init(configService: ConfigService? = nil, menuDefaults: AppPreferences = .shared) {
        self.configService = configService ?? ConfigService()
        self.menuDefaults = menuDefaults
        self.management = SettingsManagementService(config: self.configService, defaults: self.menuDefaults)
        preferenceErrors = menuDefaults.$saveError.compactMap { $0 }.sink { [weak self] in self?.lastSaveError = $0 }
        // SharedDataManager commits defaults before exposing its container.
        refresh()
    }

    // MARK: - Menu preferences

    // Read the store directly so an import or reset is visible immediately.
    private func setMenuPreference(_ value: Any, forKey key: String) {
        objectWillChange.send()
        menuDefaults.set(value, forKey: key)
        onMenuChange?()
    }

    var foldAppsMenu: Bool {
        get { menuDefaults.object(forKey: PreferenceKeys.foldAppsMenu) as? Bool ?? false }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.foldAppsMenu) }
    }

    var foldActionsMenu: Bool {
        get { menuDefaults.object(forKey: PreferenceKeys.foldActionsMenu) as? Bool ?? false }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.foldActionsMenu) }
    }

    var foldArchivesMenu: Bool {
        get { menuDefaults.object(forKey: PreferenceKeys.foldArchivesMenu) as? Bool ?? true }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.foldArchivesMenu) }
    }

    var foldNewFileMenu: Bool {
        get { menuDefaults.object(forKey: PreferenceKeys.foldNewFileMenu) as? Bool ?? true }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.foldNewFileMenu) }
    }

    var foldCommonDirMenu: Bool {
        get { menuDefaults.object(forKey: PreferenceKeys.foldCommonDirMenu) as? Bool ?? true }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.foldCommonDirMenu) }
    }

    var showCommonDirs: Bool {
        get { menuDefaults.object(forKey: PreferenceKeys.showCommonDirs) as? Bool ?? false }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.showCommonDirs) }
    }

    var appIconStyle: Int {
        get { menuDefaults.object(forKey: PreferenceKeys.appIconStyle) as? Int ?? RCAppIconStyle.simple.rawValue }
        set { setMenuPreference(newValue, forKey: PreferenceKeys.appIconStyle) }
    }

    // MARK: - Settings management

    func exportSettings(to url: URL) async throws {
        try await management.export(snapshot, to: url)
    }

    func settingsBackup() async throws -> Data {
        try await management.backupData(snapshot)
    }

    func restoreSettings(from url: URL) async throws {
        applyConfiguration(try await management.restore(from: url))
        onSettingsReplaced?(.restore)
    }

    func resetSettings() throws {
        applyConfiguration(try management.reset())
        onSettingsReplaced?(.reset)
    }

    // MARK: - Apps

    func getAppItem(rid: String) -> OpenWithApp? {
        apps.first { $0.id == rid }
    }

    func addApp(item: OpenWithApp) {
        edit { $0.apps.append(item) }
    }

    func deleteApp(id: String) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        edit { $0.apps.remove(at: index) }
    }

    func moveApps(from source: IndexSet, to destination: Int) {
        edit { $0.apps.move(fromOffsets: source, toOffset: destination) }
    }

    func updateApp(id: String, itemName: String, arguments: [String], environment: [String: String],
                   opensNewInstance: Bool = false, opensContainingDir: Bool? = nil) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        edit { data in
            data.apps[index].itemName = itemName
            data.apps[index].arguments = arguments
            data.apps[index].environment = environment
            data.apps[index].opensNewInstance = opensNewInstance
            data.apps[index].opensContainingDir = opensContainingDir
        }
    }

    func updateAppVisibility(id: String, showInToolbar: Bool, showInContextMenu: Bool) {
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        edit { data in
            data.apps[index].showInToolbar = showInToolbar
            data.apps[index].showInContextMenu = showInContextMenu
        }
    }

    // MARK: - New files

    func getFileType(rid: String) -> NewFile? {
        newFiles.first { $0.id == rid }
    }

    func addNewFile(_ item: NewFile) {
        edit { $0.newFiles.append(item) }
    }

    func deleteNewFile(id: String) {
        guard let index = newFiles.firstIndex(where: { $0.id == id }) else { return }
        edit { $0.newFiles.remove(at: index) }
    }

    func moveNewFiles(from source: IndexSet, to destination: Int) {
        edit { $0.newFiles.move(fromOffsets: source, toOffset: destination) }
    }

    func updateNewFile(_ file: NewFile) {
        guard let index = newFiles.firstIndex(where: { $0.id == file.id }) else { return }
        edit { $0.newFiles[index] = file }
    }

    func setNewFileEnabled(id: String, enabled: Bool) {
        guard let index = newFiles.firstIndex(where: { $0.id == id }), newFiles[index].enabled != enabled else { return }
        edit { $0.newFiles[index].enabled = enabled }
    }

    func resetFiletypeItems() {
        edit { $0.newFiles = NewFile.all }
    }

    // MARK: - Common directories

    @discardableResult
    func addCommonDirectory(_ folder: CommonDir, at index: Int? = nil) -> Bool {
        guard !cdirs.contains(where: {
            $0.id == folder.id || $0.url.standardizedFileURL == folder.url.standardizedFileURL
        }) else { return false }
        let position = min(max(0, index ?? cdirs.count), cdirs.count)
        return edit { $0.commonDirs.insert(folder, at: position) }
    }

    func removeCommonDirectory(id: String) -> Int? {
        guard let index = cdirs.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = edit { $0.commonDirs.remove(at: index) }
        return removed ? index : nil
    }

    func moveCommonDirectories(from source: IndexSet, to destination: Int) {
        edit { $0.commonDirs.move(fromOffsets: source, toOffset: destination) }
    }

    // MARK: - Actions

    func getActionItem(rid: String) -> RCAction? {
        actions.first { $0.id == rid }
    }

    func setActionItemEnabled(rid: String, enabled: Bool) {
        guard let index = actions.firstIndex(where: { $0.id == rid }), actions[index].enabled != enabled else { return }
        edit { $0.actions[index].enabled = enabled }
    }

    func actionItems(in group: ActionSettingsGroup) -> [RCAction] {
        actions.filter { group.contains($0) }
    }

    /// Reorder only the visible group, retaining every other action's slot.
    func moveActions(from source: IndexSet, to destination: Int, in group: ActionSettingsGroup) {
        let slots = actions.indices.filter { group.contains(actions[$0]) }
        var items = slots.map { actions[$0] }
        items.move(fromOffsets: source, toOffset: destination)
        edit { data in
            for (slot, item) in zip(slots, items) { data.actions[slot] = item }
        }
    }

    func resetActionItems(in group: ActionSettingsGroup) {
        var defaults = group.defaults.makeIterator()
        var restored = actions.compactMap { group.contains($0) ? defaults.next() : $0 }
        // Older configurations may be missing some built-in actions.
        while let action = defaults.next() { restored.append(action) }
        edit { $0.actions = restored }
    }

    // MARK: - Persistence

    func refresh() {
        do {
            applyConfiguration(try configService.load())
        } catch {
            loadError = error.localizedDescription
            logger.error("Could not load settings: \(error.localizedDescription)")
        }
    }

    /// Install all four lists together after a successful load, restore or reset.
    func applyConfiguration(_ data: AppConfigData) {
        if loadError != nil { loadError = nil }
        clearSaveError()
        snapshot = data
        onMenuChange?()
    }

    func clearSaveError() {
        if lastSaveError != nil { lastSaveError = nil }
    }

    /// Publish one complete edit. Finder follows the in-memory snapshot even
    /// when the write fails and the settings window must report the error.
    @discardableResult
    private func edit(_ change: (inout AppConfigData) -> Void) -> Bool {
        guard loadError == nil else { return false }
        var updated = snapshot
        change(&updated)
        updated.reindexMenuItems()
        snapshot = updated
        do {
            try configService.save(updated)
            clearSaveError()
        } catch {
            lastSaveError = error.localizedDescription
            logger.error("Could not save settings: \(error.localizedDescription)")
        }
        onMenuChange?()
        return true
    }
}
