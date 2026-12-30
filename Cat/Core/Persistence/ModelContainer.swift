//
//  ModelContainer.swift
//  Cat
//
//  Created by 李旭 on 2025/10/3.
//

import Foundation
import SwiftData
import Kit

@MainActor
enum SharedDataManager {
    private static var opened: (container: ModelContainer, preferences: AppPreferences)?

    static var sharedModelContainer: ModelContainer { store.container }
    static var preferences: AppPreferences { store.preferences }

    private static var store: (container: ModelContainer, preferences: AppPreferences) {
        do { return try open() }
        catch { StartupFailure.presentAndExit(error) }
    }

    @discardableResult
    static func bootstrap() throws -> ModelContainer { try open().container }

    private static func open() throws -> (container: ModelContainer, preferences: AppPreferences) {
        if let opened { return opened }
        let container = try makeSharedModelContainer()
        let preferences = try AppPreferences(container: container)
        try attachMonitorStore(.shared, to: container)
        opened = (container, preferences)
        return (container, preferences)
    }

    static func attachMonitorStore(_ store: Kit.Store, to container: ModelContainer) throws {
        let values = try PreferenceScope.monitor.values(in: ModelContext(container))
        store.configure(values: values) { change in
            switch change {
            case .set(let key, let value):
                try PreferenceScope.monitor.write(value, forKey: key, in: container)
            case .reset(let retained):
                let context = ModelContext(container)
                try PreferenceScope.monitor.replace(retained, in: context)
                try context.save()
            }
        }
    }

    /// Use the same schema for the live database, temporary files and in-memory tests.
    static func makeContainer(configuration: ModelConfiguration) throws -> ModelContainer {
        try ModelContainer(
            for: AppEntity.self, ActionEntity.self, NewFileTypeEntity.self,
                 CommonDirEntity.self, BookmarkEntity.self, DataVersion.self, PreferenceEntity.self,
                 InputMethodRuleEntity.self, RuntimeState.self,
            configurations: configuration
        )
    }

    static func makeInMemoryContainer() throws -> ModelContainer {
        try makeContainer(configuration: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// 定位容器目录并打开 ModelContainer。不做任何 trap，失败一律抛给调用方。
    static func makeSharedModelContainer() throws -> ModelContainer {
        // The test host launches the app too. Its startup must never restore or
        // mutate folder grants from the user's real database.
        if ProcessInfo.processInfo.environment["CAT_TESTING"] == "1" {
            let container = try makeInMemoryContainer()
            try initializeDefaultData(context: ModelContext(container))
            return container
        }
        return try UnifiedStoreMigration.open(at: CatPaths.database, legacy: UnifiedStoreMigration.legacy)
    }

    static let defaultsVersionKey = "default-configuration-initialized"

    /// The marker and seed rows commit together. An existing store (including a
    /// deliberately empty legacy store) must never be repopulated on launch.
    static func initializeDefaultData(context: ModelContext, isExistingStore: Bool = false) throws {
        let key = defaultsVersionKey
        guard try context.fetchCount(FetchDescriptor<DataVersion>(predicate: #Predicate { $0.key == key })) == 0 else { return }
        let hasData = try context.fetchCount(FetchDescriptor<AppEntity>()) > 0
            || context.fetchCount(FetchDescriptor<ActionEntity>()) > 0
            || context.fetchCount(FetchDescriptor<NewFileTypeEntity>()) > 0
            || context.fetchCount(FetchDescriptor<CommonDirEntity>()) > 0
            || context.fetchCount(FetchDescriptor<BookmarkEntity>()) > 0
        do {
            try context.transaction {
                if !isExistingStore && !hasData {
                    let defaults = AppConfigData.defaults
                    for action in defaults.actions { context.insert(ActionEntity(from: action)) }
                    for file in defaults.newFiles { context.insert(NewFileTypeEntity(from: file)) }
                    for (index, app) in defaults.apps.enumerated() {
                        context.insert(AppEntity(from: app, sortOrder: index))
                    }
                    for (index, directory) in defaults.commonDirs.enumerated() {
                        context.insert(CommonDirEntity(from: directory, sortOrder: index))
                    }
                }
                context.insert(DataVersion(key: key, version: 1))
                try context.save()
            }
        } catch {
            context.rollback()
            throw error
        }
    }
}
