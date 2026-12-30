import Foundation
import SwiftData

/// Monitor counters and scheduling state never enter portable settings backups.
@Model
nonisolated final class RuntimeState {
    @Attribute(.unique) var key: String
    var type: String
    var value: String?
    var data: Data?
    var updatedAt: Date

    init(key: String, stored: StoredValue) {
        self.key = key
        type = stored.type
        value = stored.value
        data = stored.data
        updatedAt = Date()
    }

    static func contains(_ key: String) -> Bool {
        key == "Network_usageTotals" || key == "Network_usageReset_next" || key.hasPrefix("NSStatusItem Restore Position ")
    }

    static func set(_ object: Any?, key: String, in context: ModelContext) throws {
        let row = try context.fetch(FetchDescriptor<RuntimeState>(predicate: #Predicate { $0.key == key })).first
        guard let object else {
            if let row { context.delete(row) }
            return
        }
        let stored = try StoredValue(object)
        if let row {
            guard row.type != stored.type || row.value != stored.value || row.data != stored.data else { return }
            row.type = stored.type
            row.value = stored.value
            row.data = stored.data
            row.updatedAt = Date()
        } else {
            context.insert(RuntimeState(key: key, stored: stored))
        }
    }
}
