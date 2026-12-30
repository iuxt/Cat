import Foundation
import SwiftData

/// App and Kit keep separate caches. The module enable switches belong to the app.
nonisolated enum PreferenceScope {
    case app, monitor

    private func externalKey(_ path: PreferencePath) -> String? {
        switch self {
        case .app: path.appKey
        case .monitor: path.isMonitorOption ? path.key : nil
        }
    }

    func values(in context: ModelContext) throws -> [String: Any] {
        var result: [String: Any] = [:]
        for row in try context.fetch(FetchDescriptor<PreferenceEntity>()) {
            if let key = externalKey(row.path) { result[key] = try row.stored.decoded() }
        }
        if self == .monitor {
            for row in try context.fetch(FetchDescriptor<RuntimeState>()) {
                result[row.key] = try StoredValue(type: row.type, value: row.value, data: row.data).decoded()
            }
        }
        return result
    }

    func set(_ value: Any?, key: String, in context: ModelContext) throws {
        if self == .monitor, RuntimeState.contains(key) {
            try RuntimeState.set(value, key: key, in: context)
        } else {
            let path = self == .app ? PreferencePath.app(key) : .monitor(key)
            try PreferenceEntity.set(value, at: path, in: context)
        }
    }

    func replace(_ values: [String: Any], in context: ModelContext) throws {
        var remaining = values
        for row in try context.fetch(FetchDescriptor<PreferenceEntity>()) {
            guard let key = externalKey(row.path) else { continue }
            if let object = remaining.removeValue(forKey: key) {
                row.stored = try StoredValue(object)
            } else {
                context.delete(row)
            }
        }
        if self == .monitor {
            for row in try context.fetch(FetchDescriptor<RuntimeState>()) where values[row.key] == nil {
                context.delete(row)
            }
        }
        for (key, value) in remaining { try set(value, key: key, in: context) }
    }

    /// Kit callbacks may arrive on a worker queue. Only the container is shared.
    func write(_ value: Any?, forKey key: String, in container: ModelContainer) throws {
        let context = ModelContext(container)
        try set(value, key: key, in: context)
        if context.hasChanges { try context.save() }
    }
}
