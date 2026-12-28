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

    public init() {}

    deinit { self.stop() }

    public func start(on queue: DispatchQueue, update: @escaping (Bool) -> Void) {
        self.lock.withLock {
            guard self.monitor == nil else { return }
            // A cancelled monitor cannot be restarted.
            let monitor = NWPathMonitor()
            self.monitor = monitor
            monitor.pathUpdateHandler = { [weak self, weak monitor] path in
                guard let self, let monitor,
                      self.lock.withLock({ self.monitor === monitor }) else { return }
                update(path.status == .satisfied)
            }
            monitor.start(queue: queue)
        }
    }

    public func stop() {
        let monitor = self.lock.withLock {
            defer { self.monitor = nil }
            return self.monitor
        }
        monitor?.cancel()
    }
}
