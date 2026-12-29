//
//  reader.swift
//  Kit
//
//  Created by Serhiy Mytrovtsiy on 10/04/2020.
//  Using Swift 5.0.
//  Running on macOS 10.15.
//
//  Copyright © 2020 Serhiy Mytrovtsiy. All rights reserved.
//

import Foundation

public protocol Reader_p {
    var popup: Bool { get }
    func initStoreValues(title: String)
    func start()
    func stop()
    func terminate()
}

// Keep the originating run through synchronous reads and their child Tasks.
// A slow sample must not be delivered to a newly re-enabled module.
private enum ReaderRun {
    @TaskLocal static var id: UUID?
}

open class Reader<T: Codable>: NSObject, Reader_p {
    public var log: NextLog {
        NextLog.shared.copy(category: "\(String(describing: self))")
    }

    public var defaultInterval = 1
    public var popup: Bool
    private let callbackHandler: (T?) -> Void
    private let worker: DispatchQueue
    private let lock = NSLock()
    private var lastValue: T?
    private var intervalSeconds: Int?
    private var repeatTask: Repeater?
    private var run: UUID?

    public var value: T? {
        self.lock.withLock { self.lastValue }
    }
    public var active: Bool {
        self.lock.withLock { self.repeatTask != nil }
    }
    public var interval: Double? {
        self.lock.withLock { self.intervalSeconds.map(Double.init) }
    }

    public init(_ module: ModuleType, popup: Bool = false, callback: @escaping (T?) -> Void = {_ in }) {
        self.popup = popup
        self.callbackHandler = callback
        self.worker = DispatchQueue(label: "Cat.Monitor.\(module.stringValue).\(String(describing: T.self))", qos: .utility)
        super.init()
        self.setup()
    }

    public func initStoreValues(title: String) {
        guard self.interval == nil else { return }
        self.setInterval(Store.shared.int(key: "\(title)_updateInterval", defaultValue: self.defaultInterval))
    }

    public func callback(_ value: T?) {
        let run = self.lock.withLock { () -> UUID? in
            if let source = ReaderRun.id, source != self.run { return nil }
            // Direct startup reads can populate the cache without a running timer.
            self.lastValue = value
            return self.run
        }
        guard let run else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lock.withLock({ self.run == run }) else { return }
            self.callbackHandler(value)
        }
    }

    open func read() {}
    open func setup() {}
    open func terminate() {}

    // Serialize baseline cleanup with in-flight reads and the next start.
    // The main thread never waits for a slow sample to finish.
    open func resetSamples() {}

    // Periodic reads and manual refreshes share one serial queue per reader.
    public func refresh() {
        guard let run = self.lock.withLock({ self.run }) else { return }
        self.worker.async { [weak self] in self?.sample(run) }
    }

    // Rate readers need two samples before they can replace cached rows.
    // Move the next tick forward once, keeping the configured cadence after it.
    public func scheduleAfterBaseline(_ delay: DispatchTimeInterval = .milliseconds(120)) {
        self.lock.withLock {
            guard let run = ReaderRun.id, self.run == run else { return }
            self.repeatTask?.reset(seconds: self.intervalSeconds ?? self.defaultInterval, after: delay)
        }
    }

    private func sample(_ run: UUID) {
        guard self.lock.withLock({ self.run == run }) else { return }
        ReaderRun.$id.withValue(run) { self.read() }
    }

    open func start() {
        self.lock.withLock {
            guard self.repeatTask == nil else { return }
            let interval = self.intervalSeconds ?? self.defaultInterval
            let run = UUID()
            self.run = run
            self.repeatTask = Repeater(seconds: interval, queue: self.worker) { [weak self] in
                self?.sample(run)
            }
        }
    }

    open func pause() { cancel() }

    open func stop() { cancel() }

    private func cancel() {
        self.lock.withLock {
            guard self.run != nil else { return }
            self.run = nil
            self.repeatTask = nil
            self.worker.async { [weak self] in self?.resetSamples() }
        }
    }

    public func setInterval(_ value: Int) {
        self.lock.withLock {
            let seconds = max(1, value)
            self.intervalSeconds = seconds
            self.repeatTask?.reset(seconds: seconds)
        }
    }
}
