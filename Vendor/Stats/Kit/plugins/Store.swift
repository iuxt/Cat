//
//  store.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation
import OSLog

public class Store {
    public static let shared = Store()
    public enum Change {
        case set(String, Any?)
        case reset([String: Any])
    }

    private var persist: (@Sendable (Change) throws -> Void)?
    private var cache: [String: Any] = [:]
    private let cacheQueue = DispatchQueue(label: "eu.exelban.Stats.Store.cache", attributes: .concurrent)

    public init() {}

    /// The host attaches its database before constructing any modules.
    /// Standalone previews and tests have independent in-memory stores.
    public func configure(values: [String: Any], persist: @escaping @Sendable (Change) throws -> Void) {
        cacheQueue.sync(flags: .barrier) {
            self.cache = values
            self.persist = persist
        }
    }

    private func getValue<T>(for key: String, type: T.Type) -> T? {
        return self.cacheQueue.sync {
            return self.cache[key] as? T
        }
    }

    private func setValue(_ value: Any?, for key: String) {
        self.cacheQueue.sync(flags: .barrier) {
            do {
                try self.persist?(.set(key, value))
                self.cache[key] = value
            } catch {
                Logger().error("Could not save monitor setting: \(error.localizedDescription)")
            }
        }
    }

    /// Traffic totals have a separate reset action in the network popup.
    public func resetPreferences() {
        self.cacheQueue.sync(flags: .barrier) {
            let retained = self.cache.filter { $0.key == "Network_usageTotals" }
            do {
                try self.persist?(.reset(retained))
                self.cache = retained
            } catch {
                Logger().error("Could not reset monitor settings: \(error.localizedDescription)")
            }
        }
    }

    public func exist(key: String) -> Bool {
        return self.cacheQueue.sync {
            self.cache.keys.contains(key)
        }
    }

    public func remove(_ key: String) {
        self.setValue(nil, for: key)
    }

    public func bool(key: String, defaultValue value: Bool) -> Bool {
        return self.getValue(for: key, type: Bool.self) ?? value
    }

    public func string(key: String, defaultValue value: String) -> String {
        return self.getValue(for: key, type: String.self) ?? value
    }

    public func int(key: String, defaultValue value: Int) -> Int {
        return self.getValue(for: key, type: Int.self) ?? value
    }

    public func array(key: String, defaultValue value: [Any]) -> [Any] {
        return self.getValue(for: key, type: [Any].self) ?? value
    }

    public func data(key: String) -> Data? {
        return self.getValue(for: key, type: Data.self)
    }

    public func set(key: String, value: Bool) {
        self.setValue(value, for: key)
    }

    public func set(key: String, value: String) {
        self.setValue(value, for: key)
    }

    public func set(key: String, value: Int) {
        self.setValue(value, for: key)
    }

    public func set(key: String, value: Data) {
        self.setValue(value, for: key)
    }

    public func set(key: String, value: [Any]) {
        self.setValue(value, for: key)
    }

}
