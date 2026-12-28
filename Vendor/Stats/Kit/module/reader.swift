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

import Cocoa

public protocol Reader_p {
    var popup: Bool { get }
    func initStoreValues(title: String)
    func start()
    func stop()
    func terminate()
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
        self.lock.withLock { self.lastValue = value }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.active else { return }
            self.callbackHandler(value)
        }
    }

    open func read() {}
    open func setup() {}
    open func terminate() {}

    // Periodic reads and manual refreshes share one serial queue per reader.
    public func refresh() {
        self.worker.async { [weak self] in
            guard let self, self.active else { return }
            self.read()
        }
    }

    open func start() {
        self.lock.withLock {
            guard self.repeatTask == nil else { return }
            let interval = self.intervalSeconds ?? self.defaultInterval
            self.repeatTask = Repeater(seconds: interval, queue: self.worker) { [weak self] in
                guard let self, self.active else { return }
                self.read()
            }
        }
    }

    open func pause() {
        self.lock.withLock { self.repeatTask = nil }
    }

    open func stop() {
        self.lock.withLock { self.repeatTask = nil }
    }

    public func setInterval(_ value: Int) {
        self.lock.withLock {
            let seconds = max(1, value)
            self.intervalSeconds = seconds
            self.repeatTask?.reset(seconds: seconds)
        }
    }
}
