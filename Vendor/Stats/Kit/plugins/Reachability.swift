//
//  Reachability.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 15/10/2021.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.
//  Inspired by https://gist.github.com/saeed-rz/d9827b312915e0dc145497532e514470 and https://github.com/ashleymills/Reachability.swift

import Foundation
import Network

/// Observes system routing changes without contacting a host.
public final class Reachability {
    private let lock = NSLock()
    private var monitor: NWPathMonitor?
    private var changes = RouteChanges()

    // NWPathMonitor may send multiple satisfied updates for the same route.
    // A change of link quality alone doesn't warrant another address lookup.
    enum Route: Equatable {
        case offline
        case online(interfaces: [Int], gateways: Set<NWEndpoint>, ipv4: Bool, ipv6: Bool, dns: Bool)

        init(_ path: NWPath) {
            guard path.status == .satisfied else { self = .offline; return }
            let interfaces = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
            self = .online(interfaces: interfaces.map(\.index), gateways: Set(path.gateways),
                           ipv4: path.supportsIPv4, ipv6: path.supportsIPv6, dns: path.supportsDNS)
        }
    }

    struct RouteChanges {
        private var last: Route?

        mutating func accept(_ route: Route) -> Bool {
            guard last != route else { return false }
            last = route
            return true
        }
    }

    public init() {}

    deinit { self.stop() }

    public func start(on queue: DispatchQueue, update: @escaping (Bool) -> Void) {
        self.lock.withLock {
            guard self.monitor == nil else { return }
            // A cancelled monitor cannot be restarted.
            let monitor = NWPathMonitor()
            self.monitor = monitor
            monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                guard let self, let monitor else { return }
                let route = Route(path)
                let changed = self.lock.withLock {
                    self.monitor === monitor && self.changes.accept(route)
                }
                if changed { update(route != .offline) }
            }
            monitor.start(queue: queue)
        }
    }

    public func stop() {
        let monitor = self.lock.withLock {
            defer {
                self.monitor = nil
                self.changes = RouteChanges()
            }
            return self.monitor
        }
        monitor?.cancel()
    }
}
