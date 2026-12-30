import Combine
import SwiftData
import SwiftUI
import OSLog

@MainActor
final class AppPreferences: ObservableObject {
    static var shared: AppPreferences { SharedDataManager.preferences }
    private let container: ModelContainer
    private(set) var inputMethod: InputMethodConfiguration?
    @Published private var values: [String: Any]
    @Published private(set) var saveError: String?

    private let writePreference: (Any?, String, ModelContainer) throws -> Void

    init(container: ModelContainer, writePreference: @escaping (Any?, String, ModelContainer) throws -> Void = {
        try PreferenceScope.app.write($0, forKey: $1, in: $2)
    }) throws {
        self.container = container
        self.writePreference = writePreference
        let context = ModelContext(container)
        values = try PreferenceScope.app.values(in: context)
        inputMethod = try InputMethodStore.load(in: context)
    }

    func saveInputMethod(_ config: InputMethodConfiguration?) throws {
        let context = ModelContext(container)
        try InputMethodStore.replace(config, in: context)
        if context.hasChanges { try context.save() }
        inputMethod = config
    }

    func rememberSource(_ source: String, for bundleID: String) throws {
        let context = ModelContext(container)
        try InputMethodStore.remember(source, for: bundleID, in: context)
        if context.hasChanges { try context.save() }
        if inputMethod == nil { inputMethod = InputMethodConfiguration() }
        inputMethod?.rememberedSources[bundleID] = source
    }

    func object(forKey key: String) -> Any? { values[key] }

    func set(_ value: Any?, forKey key: String) {
        _ = savePreference(value, forKey: key)
    }

    func savePreference(_ value: Any?, forKey key: String) -> Bool {
        do {
            try writePreference(value, key, container)
            values[key] = value
            if saveError != nil { saveError = nil }
            return true
        } catch {
            saveError = error.localizedDescription
            Logger().error("Could not save preference: \(error.localizedDescription)")
            return false
        }
    }

    /// Restore and reset publish only after the menu and preferences commit together.
    func replace(_ values: [String: Any], inputMethod: InputMethodConfiguration?, snapshot: AppConfigData, config: ConfigService) throws {
        let known = Set(SettingsManagementService.preferenceKeys)
        let updated = self.values.filter { !known.contains($0.key) }.merging(values) { _, new in new }
        try config.save(snapshot) { context in
            try PreferenceScope.app.replace(updated, in: context)
            try InputMethodStore.replace(inputMethod, in: context)
        }
        self.inputMethod = inputMethod
        self.values = updated
        saveError = nil
    }
}

/// SwiftUI bindings use the same observable cache as the app's services.
@propertyWrapper
@MainActor
struct CatStorage<Value: Equatable>: DynamicProperty {
    @ObservedObject private var store: AppPreferences
    private let key: String
    private let decode: (Any?) -> Value
    private let encode: (Value) -> Any

    init(wrappedValue: Value, _ key: String, store: AppPreferences = .shared) {
        self.store = store
        self.key = key
        decode = { $0 as? Value ?? wrappedValue }
        encode = { $0 }
    }

    init(wrappedValue: Value, _ key: String, store: AppPreferences = .shared) where Value: RawRepresentable {
        self.store = store
        self.key = key
        decode = {
            guard let raw = $0 as? Value.RawValue else { return wrappedValue }
            return Value(rawValue: raw) ?? wrappedValue
        }
        encode = { $0.rawValue }
    }

    var wrappedValue: Value {
        get { decode(store.object(forKey: key)) }
        nonmutating set {
            // MenuBarExtra writes its current visibility back while updating the scene.
            // Publishing the same value here would trigger another scene update.
            guard wrappedValue != newValue else { return }
            store.set(encode(newValue), forKey: key)
        }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}
