import Foundation
import SwiftData

@Model
final class InputMethodRuleEntity {
    #Unique<InputMethodRuleEntity>([\.bundleID, \.ruleType])
    var bundleID: String
    var ruleType: String
    var appName: String?
    var sourceID: String
    var sortOrder: Int
    var updatedAt: Date

    init(bundleID: String, ruleType: String, appName: String? = nil, sourceID: String, sortOrder: Int = 0) {
        self.bundleID = bundleID
        self.ruleType = ruleType
        self.appName = appName
        self.sourceID = sourceID
        self.sortOrder = sortOrder
        self.updatedAt = Date()
    }
}

@MainActor
enum InputMethodStore {
    private static let manual = "manual"
    private static let remembered = "remembered"

    static func load(in context: ModelContext) throws -> InputMethodConfiguration? {
        let options = try context.fetch(FetchDescriptor<PreferenceEntity>(predicate: #Predicate {
            $0.scope == "inputMethod"
        }))
        let rules = try context.fetch(FetchDescriptor<InputMethodRuleEntity>(sortBy: [SortDescriptor(\.sortOrder)]))
        guard !options.isEmpty || !rules.isEmpty else { return nil }
        var config = InputMethodConfiguration()
        for option in options {
            let value = try option.stored.decoded()
            switch option.key {
            case "enabled": config.enabled = value as? Bool ?? false
            case "remember": config.remember = value as? Bool ?? false
            case "defaultSourceID": config.defaultSourceID = value as? String ?? ""
            default: break
            }
        }
        for row in rules {
            switch row.ruleType {
            case manual:
                config.rules.append(InputMethodRule(bundleID: row.bundleID, name: row.appName ?? row.bundleID,
                                                    sourceID: row.sourceID))
            case remembered: config.rememberedSources[row.bundleID] = row.sourceID
            default: throw CocoaError(.fileReadCorruptFile)
            }
        }
        return config
    }

    /// A source change is frequent. Update only the remembered row, even if a
    /// manual override for the same application also exists.
    static func remember(_ source: String, for bundleID: String, in context: ModelContext) throws {
        let kind = remembered
        let match = FetchDescriptor<InputMethodRuleEntity>(predicate: #Predicate {
            $0.bundleID == bundleID && $0.ruleType == kind
        })
        if let row = try context.fetch(match).first {
            guard row.sourceID != source else { return }
            row.sourceID = source
            row.updatedAt = Date()
        } else {
            context.insert(InputMethodRuleEntity(bundleID: bundleID, ruleType: kind, sourceID: source))
        }
    }

    static func replace(_ config: InputMethodConfiguration?, in context: ModelContext) throws {
        try PreferenceEntity.set(config?.enabled, at: PreferencePath("inputMethod", "enabled"), in: context)
        try PreferenceEntity.set(config?.remember, at: PreferencePath("inputMethod", "remember"), in: context)
        try PreferenceEntity.set(config?.defaultSourceID, at: PreferencePath("inputMethod", "defaultSourceID"), in: context)

        var overrides: [String: (Int, InputMethodRule)] = [:]
        for (index, rule) in (config?.rules ?? []).enumerated() {
            guard overrides.updateValue((index, rule), forKey: rule.bundleID) == nil else {
                throw SettingsBackupError.invalidBackup
            }
        }
        var history = config?.rememberedSources ?? [:]
        for row in try context.fetch(FetchDescriptor<InputMethodRuleEntity>()) {
            if row.ruleType == manual, let (index, rule) = overrides.removeValue(forKey: row.bundleID) {
                guard row.sourceID != rule.sourceID || row.appName != rule.name || row.sortOrder != index else { continue }
                row.appName = rule.name
                row.sourceID = rule.sourceID
                row.sortOrder = index
            } else if row.ruleType == remembered, let source = history.removeValue(forKey: row.bundleID) {
                guard row.sourceID != source else { continue }
                row.sourceID = source
            } else {
                context.delete(row)
                continue
            }
            row.updatedAt = Date()
        }
        for (index, rule) in overrides.values {
            context.insert(InputMethodRuleEntity(bundleID: rule.bundleID, ruleType: manual, appName: rule.name,
                                                 sourceID: rule.sourceID, sortOrder: index))
        }
        for (bundleID, source) in history {
            context.insert(InputMethodRuleEntity(bundleID: bundleID, ruleType: remembered, sourceID: source))
        }
    }
}
