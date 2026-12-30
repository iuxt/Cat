import Foundation
import SwiftData

/// The existing preference keys are also the public keys in version 1 backups.
nonisolated struct PreferencePath: Hashable {
    let scope: String
    let key: String

    init(_ scope: String, _ key: String) {
        self.scope = scope
        self.key = key
    }

    private static let modules = ResourceMonitorKind.allCases.map(\.rawValue)
    private static let appPaths: [String: Self] = {
        var paths: [String: Self] = [
            PreferenceKeys.archiveCompressionFormat: Self("archive", "compressionFormat"),
            PreferenceKeys.archiveCompressionLevel: Self("archive", "compressionLevel"),
            PreferenceKeys.archiveCompressionThreads: Self("archive", "compressionThreads"),
            PreferenceKeys.archiveExcludeFiles: Self("archive", "excludeFiles"),
            PreferenceKeys.archiveExclusionList: Self("archive", "exclusionList"),
            PGPOutputFormat.preferenceKey: Self("pgp", "outputFormat"),
            PGPOutputFormat.separateFilesKey: Self("pgp", "encryptSeparately"),
        ]
        for key in [PreferenceKeys.foldAppsMenu, PreferenceKeys.foldActionsMenu, PreferenceKeys.foldArchivesMenu,
                    PreferenceKeys.foldNewFileMenu, PreferenceKeys.foldCommonDirMenu, PreferenceKeys.showCommonDirs,
                    PreferenceKeys.appIconStyle, PreferenceKeys.globalApplicationArgumentsString,
                    PreferenceKeys.globalApplicationEnvironmentString] {
            paths[key] = Self("finder", key)
        }
        for module in modules {
            paths["resourceMonitor.\(module).enabled"] = Self("monitor.\(module.lowercased())", "enabled")
        }
        return paths
    }()
    private static let externalKeys = Dictionary(uniqueKeysWithValues: appPaths.map { ($1, $0) })

    static func app(_ key: String) -> Self { appPaths[key] ?? Self("general", key) }

    // Vendor keys are opaque, including disk UUIDs and widget identifiers.
    static func monitor(_ key: String) -> Self {
        let module = modules.first { key.hasPrefix($0 + "_") }
        return Self(module.map { "monitor." + $0.lowercased() } ?? "monitor", key)
    }

    var appKey: String? { scope == "general" ? key : Self.externalKeys[self] }
    var isMonitorOption: Bool { (scope == "monitor" || scope.hasPrefix("monitor.")) && appKey == nil }
}

nonisolated struct StoredValue: Equatable {
    let type: String
    var value: String?
    var data: Data?

    init(type: String, value: String? = nil, data: Data? = nil) {
        self.type = type
        self.value = value
        self.data = data
    }

    init(_ object: Any) throws {
        switch object {
        case let number as NSNumber:
            // NSNumber(0) and NSNumber(1) can also cast to Bool.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self.init(type: "bool", value: String(number.boolValue))
            } else if ["f", "d"].contains(String(cString: number.objCType)) {
                self.init(type: "double", value: number.stringValue)
            } else {
                self.init(type: "int", value: number.stringValue)
            }
        case let string as String:
            self.init(type: "string", value: string)
        case let bytes as Data:
            self.init(type: "data", data: bytes)
        default:
            if JSONSerialization.isValidJSONObject(object) {
                let bytes = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                self.init(type: "json", value: String(decoding: bytes, as: UTF8.self))
            } else {
                // Preserve legacy property lists containing dates or nested Data.
                self.init(type: "plist", data: try PropertyListSerialization.data(
                    fromPropertyList: object, format: .binary, options: 0))
            }
        }
    }

    func decoded() throws -> Any {
        switch type {
        case "bool": if let value, let flag = Bool(value) { return flag }
        case "int":
            if let value, let integer = Int(value) { return integer }
            if let value, let unsigned = UInt64(value) { return unsigned }
        case "double": if let value, let number = Double(value) { return number }
        case "string": if let value { return value }
        case "json": if let value { return try JSONSerialization.jsonObject(with: Data(value.utf8)) }
        case "data": if let data { return data }
        case "plist", "legacy":
            if let data { return try PropertyListSerialization.propertyList(from: data, format: nil) }
        default: break
        }
        throw CocoaError(.propertyListReadCorrupt)
    }
}

@Model
nonisolated final class PreferenceEntity {
    #Unique<PreferenceEntity>([\.scope, \.key])
    var scope: String
    var key: String
    var type: String = "legacy"
    var value: String?
    @Attribute(originalName: "payload") var data: Data?
    var updatedAt: Date = Date()

    init(_ path: PreferencePath, _ stored: StoredValue) {
        scope = path.scope
        key = path.key
        type = stored.type
        value = stored.value
        data = stored.data
    }

    var path: PreferencePath { PreferencePath(scope, key) }
    var stored: StoredValue {
        get { StoredValue(type: type, value: value, data: data) }
        set {
            guard stored != newValue else { return }
            type = newValue.type
            value = newValue.value
            data = newValue.data
            updatedAt = Date()
        }
    }

    static func set(_ object: Any?, at path: PreferencePath, in context: ModelContext) throws {
        let scope = path.scope, key = path.key
        let row = try context.fetch(FetchDescriptor<PreferenceEntity>(predicate: #Predicate {
            $0.scope == scope && $0.key == key
        })).first
        if let object {
            let stored = try StoredValue(object)
            if let row { row.stored = stored }
            else { context.insert(PreferenceEntity(path, stored)) }
        } else if let row {
            context.delete(row)
        }
    }
}
