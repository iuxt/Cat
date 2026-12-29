import Foundation

// NetworkStatistics is a private macOS framework. Bind the complete API or
// leave process traffic unavailable. The default interface reader is separate.
private struct NetworkStatisticsAPI {
    typealias Ref = OpaquePointer
    typealias Added = @convention(block) (Ref) -> Void
    typealias DataHandler = @convention(block) (NSDictionary) -> Void
    typealias Done = @convention(block) () -> Void
    typealias Create = @convention(c) (CFAllocator?, DispatchQueue, @escaping Added) -> Ref?
    typealias Action = @convention(c) (Ref) -> Void
    typealias Handler = @convention(c) (Ref, @escaping DataHandler) -> Void
    typealias Completion = @convention(c) (Ref, @escaping Done) -> Void

    let create: Create
    let destroy: Action
    let addTCP: Action
    let addUDP: Action
    let query: Completion
    let description: Handler
    let counts: Handler
    let removed: Completion

    static let shared: Self? = {
        let path = "/System/Library/PrivateFrameworks/NetworkStatistics.framework/NetworkStatistics"
        guard let library = dlopen(path, RTLD_LOCAL | RTLD_LAZY) else { return nil }
        func load<T>(_ name: String, _: T.Type) -> T? {
            guard let symbol = dlsym(library, name) else { return nil }
            return unsafeBitCast(symbol, to: T.self)
        }
        guard let create = load("NStatManagerCreate", Create.self),
              let destroy = load("NStatManagerDestroy", Action.self),
              let addTCP = load("NStatManagerAddAllTCP", Action.self),
              let addUDP = load("NStatManagerAddAllUDP", Action.self),
              let query = load("NStatManagerQueryAllSourcesUpdate", Completion.self),
              let description = load("NStatSourceSetDescriptionBlock", Handler.self),
              let counts = load("NStatSourceSetCountsBlock", Handler.self),
              let removed = load("NStatSourceSetRemovedBlock", Completion.self) else {
            dlclose(library)
            return nil
        }
        return Self(create: create, destroy: destroy, addTCP: addTCP, addUDP: addUDP,
                    query: query, description: description, counts: counts, removed: removed)
    }()
}

// NStat reports cumulative bytes per flow. Retain the final counts of closed
// flows while the process still has traffic, so closing a large connection
// cannot cancel bytes on a surviving one. No endpoint information is stored.
final class ProcessTrafficTable {
    typealias ID = NetworkBandwidthSample.ProcessID
    private var active: [UInt: (ID, Bandwidth)] = [:]
    private var closed: [ID: Bandwidth] = [:]
    private var recentlyClosed = Set<ID>()

    func update(_ flow: UInt, owner: ID, bytes: Bandwidth) {
        active[flow] = (owner, bytes)
    }

    func remove(_ flow: UInt) {
        guard let (id, bytes) = active.removeValue(forKey: flow) else { return }
        recentlyClosed.insert(id)
        closed[id, default: Bandwidth()].upload += bytes.upload
        closed[id, default: Bandwidth()].download += bytes.download
    }

    func snapshot() -> [ID: Bandwidth] {
        // Preserve the baseline across an immediate reconnect. Drop it once
        // a full interval passes without an open or newly closed flow.
        var result: [ID: Bandwidth] = [:]
        for (id, bytes) in active.values {
            result[id, default: Bandwidth()].upload += bytes.upload
            result[id, default: Bandwidth()].download += bytes.download
        }
        closed = closed.filter { result[$0.key] != nil || recentlyClosed.contains($0.key) }
        recentlyClosed.removeAll(keepingCapacity: true)
        for (id, bytes) in closed {
            result[id, default: Bandwidth()].upload += bytes.upload
            result[id, default: Bandwidth()].download += bytes.download
        }
        return result
    }
}

final class ProcessTraffic {
    private let api: NetworkStatisticsAPI
    private let manager: OpaquePointer
    private let queue = DispatchQueue(label: "Cat.Monitor.Network.Traffic", qos: .utility)
    private let table = ProcessTrafficTable()

    init?() {
        guard let api = NetworkStatisticsAPI.shared else { return nil }
        let table = self.table
        guard let manager = api.create(nil, queue, { source in
            let flow = UInt(bitPattern: source)
            var owner: NetworkBandwidthSample.ProcessID?
            api.description(source) { properties in
                guard let pid = (properties["processID"] as? NSNumber)?.int32Value, pid > 0,
                      let unique = (properties["uniqueProcessID"] as? NSNumber)?.uint64Value, unique > 0 else {
                    owner = nil
                    return
                }
                owner = .init(pid: pid, unique: unique)
            }
            api.counts(source) { counters in
                guard let owner,
                      let rx = (counters["rxBytes"] as? NSNumber)?.int64Value, rx >= 0,
                      let tx = (counters["txBytes"] as? NSNumber)?.int64Value, tx >= 0 else { return }
                table.update(flow, owner: owner, bytes: Bandwidth(upload: tx, download: rx))
            }
            api.removed(source) { table.remove(flow) }
        }) else { return nil }
        self.manager = manager
        self.api = api
        api.addTCP(manager)
        api.addUDP(manager)
    }

    deinit {
        // Destroy stops monitoring. The Create rule also gives the caller a
        // retained manager, which the opaque C binding does not release for us.
        api.destroy(manager)
        Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(manager)).release()
    }

    // Called on Reader's background worker. NStat serializes all source and
    // completion callbacks on its own queue, including final close events.
    func snapshot() -> [NetworkBandwidthSample.ProcessID: Bandwidth]? {
        let ready = DispatchSemaphore(value: 0)
        var result: [NetworkBandwidthSample.ProcessID: Bandwidth]?
        api.query(manager) { [table] in
            result = table.snapshot()
            ready.signal()
        }
        guard ready.wait(timeout: .now() + .milliseconds(750)) == .success else { return nil }
        return result
    }
}
