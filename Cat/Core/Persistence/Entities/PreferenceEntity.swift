import Foundation
import SwiftData

/// Each key keeps its property-list type, including explicit false, zero,
/// input-method JSON data and arrays of monitor keyboard shortcuts.
@Model
nonisolated final class PreferenceEntity {
    #Unique<PreferenceEntity>([\.scope, \.key])
    var scope: String
    var key: String
    var payload: Data

    init(scope: String, key: String, payload: Data) {
        self.scope = scope
        self.key = key
        self.payload = payload
    }
}

nonisolated enum PreferenceScope: String {
    case app, monitor

    func values(in context: ModelContext) throws -> [String: Any] {
        var values: [String: Any] = [:]
        for row in try rows(in: context) {
            values[row.key] = try PropertyListSerialization.propertyList(from: row.payload, format: nil)
        }
        return values
    }

    private func rows(in context: ModelContext) throws -> [PreferenceEntity] {
        let scope = rawValue
        return try context.fetch(FetchDescriptor<PreferenceEntity>(predicate: #Predicate { $0.scope == scope }))
    }

    /// The caller owns the transaction. Never delete rows belonging to the other scope.
    func replace(_ values: [String: Any], in context: ModelContext) throws {
        var remaining = values
        for row in try rows(in: context) {
            if let value = remaining.removeValue(forKey: row.key) {
                let data = try encode(value)
                if data != row.payload { row.payload = data }
            } else {
                context.delete(row)
            }
        }
        for (key, value) in remaining {
            context.insert(PreferenceEntity(scope: rawValue, key: key, payload: try encode(value)))
        }
    }

    /// Monitor callbacks may run off the main thread. Keep the context and
    /// fetched model local to the calling queue and share only the container.
    func write(_ value: Any?, forKey key: String, in container: ModelContainer) throws {
        let scope = rawValue
        let context = ModelContext(container)
        let descriptor = FetchDescriptor<PreferenceEntity>(predicate: #Predicate {
            $0.scope == scope && $0.key == key
        })
        let row = try context.fetch(descriptor).first
        if let value {
            let data = try encode(value)
            if let row {
                if row.payload != data { row.payload = data }
            } else {
                context.insert(PreferenceEntity(scope: scope, key: key, payload: data))
            }
        } else if let row {
            context.delete(row)
        }
        if context.hasChanges { try context.save() }
    }

    private func encode(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }
}
