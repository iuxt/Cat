//
//  CommonDirEntity.swift
//  Cat
//
//  Created by Claude on 2026/01/16.
//

import SwiftData
import Foundation

/// 常用目录实体 - 用于存储快速访问目录
@Model
final class CommonDirEntity {
    @Attribute(.unique) var id: String
    var name: String
    var pathString: String
    var pathEncodingVersion: Int = 0
    var icon: String
    var sortOrder: Int
    var isEnabled: Bool
    var createdAt: Date
    var updatedAt: Date

    init(id: String = UUID().uuidString,
         name: String,
         path: URL,
         icon: String = "folder",
         sortOrder: Int = 0,
         isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.pathString = path.path
        self.pathEncodingVersion = 1
        self.icon = icon
        self.sortOrder = sortOrder
        self.isEnabled = isEnabled
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var path: URL {
        get {
            URL(fileURLWithPath: pathEncodingVersion == 0 ? (pathString.removingPercentEncoding ?? pathString) : pathString)
        }
        set {
            pathString = newValue.path
            pathEncodingVersion = 1
        }
    }

    /// Decode old URL.path() storage exactly once, then repair only untouched
    /// built-in shortcuts that still point into this app's sandbox home.
    @discardableResult
    func migratePath(sandboxHome: URL = LegacySandboxMigration.legacyDataDirectory,
                     realHome: URL = SharedAppGroup.realHomeDirectory) -> Bool {
        guard pathEncodingVersion == 0 else { return false }
        path = self.path
        let suffixes = ["home": "", "desktop": "Desktop", "documents": "Documents", "downloads": "Downloads"]
        if sandboxHome.pathComponents != realHome.pathComponents, let suffix = suffixes[id] {
            let old = suffix.isEmpty ? sandboxHome : sandboxHome.appendingPathComponent(suffix)
            if path.standardizedFileURL.pathComponents == old.standardizedFileURL.pathComponents {
                path = suffix.isEmpty ? realHome : realHome.appendingPathComponent(suffix)
            }
        }
        return true
    }

    convenience init(from directory: CommonDir, sortOrder: Int) {
        self.init(id: directory.id, name: directory.name, path: directory.url,
                  icon: directory.icon, sortOrder: sortOrder)
    }
}
