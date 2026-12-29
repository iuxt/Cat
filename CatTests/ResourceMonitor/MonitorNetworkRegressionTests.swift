import SwiftUI
import Kit
import Testing
@testable import Net

private final class OfflineConnectivityReader: ConnectivityReader {
    var completions: [(Bool) -> Void] = []

    override func setup() { self.setInterval(60) }
    override var target: (mode: ConnectivityMode, host: String) { (.http, "test.invalid") }
    override func sendHead(_ request: URLRequest, completion: @escaping (Bool) -> Void) {
        completions.append(completion)
    }
}

@MainActor
struct MonitorNetworkRegressionTests {
    @Test func changingResetPolicyPreservesTotalsUntilStartup() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let past = now.addingTimeInterval(-60)
        #expect(NetworkUsageReset.action(for: .atStart, atStartup: false, next: nil, now: now) == .preserve)
        #expect(NetworkUsageReset.action(for: .atStart, atStartup: true, next: nil, now: now) == .reset)
        #expect(NetworkUsageReset.action(for: .never, atStartup: true, next: past, now: now) == .preserve)
        #expect(NetworkUsageReset.action(for: .oncePerDay, atStartup: false, next: nil, now: now) == .schedule)
        #expect(NetworkUsageReset.action(for: .oncePerDay, atStartup: false, next: past, now: now) == .reset)
    }

    @Test func onlyCompletedProbesContributeToConnectivityHistory() throws {
        var checks = ConnectivityChecks()
        let time = DispatchTime(uptimeNanoseconds: 1_000_000_000)
        func begin(at seconds: Int) throws -> UUID {
            let id = checks.begin(at: time + .seconds(seconds))
            return try #require(id)
        }
        let first = try begin(at: 0)
        #expect(checks.begin(at: time + .milliseconds(1)) == nil)
        let firstSample = checks.finish(first, online: true, at: time + .milliseconds(25))
        #expect(firstSample?.status == true && firstSample?.latency == 25)
        #expect(checks.finish(first, online: false, at: time + .seconds(5)) == nil)

        let timeout = try begin(at: 60)
        let failed = checks.finish(timeout, online: false, at: time + .seconds(65))
        #expect(failed?.status == false)
        let next = try begin(at: 120)
        #expect(checks.finish(timeout, online: true, at: time + .seconds(120)) == nil)
        let nextSample = checks.finish(next, online: true, at: time + .milliseconds(120_030))
        #expect(nextSample?.latency == 30 && nextSample?.jitter == 5)

        let oldTarget = try begin(at: 180)
        checks = ConnectivityChecks()
        let newTarget = try begin(at: 181)
        #expect(checks.finish(oldTarget, online: true, at: time + .seconds(182)) == nil)
        #expect(checks.finish(newTarget, online: true, at: time + .seconds(183))?.jitter == 0)
    }

    @Test func connectivityDeliversImmediatelyAndRejectsStaleCallbacks() async throws {
        var statuses: [Bool] = []
        let reader = OfflineConnectivityReader(.network) { sample in
            if let sample { statuses.append(sample.status) }
        }
        defer { reader.stop() }
        func drainCallbacks() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }

        reader.setChecksEnabled(true, moduleActive: true)
        reader.read()
        reader.read()
        try #require(reader.completions.count == 1)
        let first = reader.completions[0]
        #expect(statuses.isEmpty)
        first(true)
        first(false)
        await drainCallbacks()
        #expect(statuses == [true])

        reader.read()
        try #require(reader.completions.count == 2)
        let pending = reader.completions[1]
        await drainCallbacks()
        #expect(statuses == [true])
        pending(true)
        reader.targetChanged()
        reader.read()
        try #require(reader.completions.count == 3)
        pending(true)
        reader.completions[2](false)
        await drainCallbacks()
        #expect(statuses == [true, false])

        reader.read()
        let cancelled = try #require(reader.completions.last)
        reader.setChecksEnabled(false, moduleActive: true)
        cancelled(true)
        await drainCallbacks()
        #expect(statuses == [true, false])
    }

    @Test func hostDraftRevertsCancellationAndCommitsOnlyOnce() {
        var draft = ConnectivityHostDraft("old.invalid")
        draft.value = "partial.invalid"
        draft.cancel()
        #expect(draft.value == "old.invalid")
        #expect(draft.commit() == nil)

        draft.value = "new.invalid"
        #expect(draft.commit() == "new.invalid")
        #expect(draft.commit() == nil)
        draft.value = "discard.invalid"
        draft.cancel()
        #expect(draft.value == "new.invalid")

        draft.value = ""
        #expect(draft.commit() == "")
    }

    @Test func networkTogglesOnlyReflectConfirmedOptIns() {
        let settings = Net.Settings(.network)
        settings.publicIPBinding.wrappedValue = true
        settings.connectivityBinding.wrappedValue = true
        #expect(!settings.publicIPBinding.wrappedValue)
        #expect(!settings.connectivityBinding.wrappedValue)

        var requests: [Bool] = []
        settings.publicIPChanged = { requests.append($0) }
        settings.publicIPBinding.wrappedValue = true
        #expect(requests == [true])
        #expect(!settings.publicIPBinding.wrappedValue)
        settings.setNetworkOptions(publicIP: true, connectivity: false)
        #expect(settings.publicIPBinding.wrappedValue)
        #expect(!settings.connectivityBinding.wrappedValue)
        settings.setNetworkOptions(publicIP: false, connectivity: true)
        #expect(!settings.publicIPBinding.wrappedValue)
        #expect(settings.connectivityBinding.wrappedValue)
    }

    @Test func eachInterfaceScanReplacesBothAddressFamilies() {
        func scan(_ id: String, includeIPv4: Bool) -> NetworkInterfaceSnapshot {
            var snapshot = NetworkInterfaceSnapshot(id: id)
            func collect<Address>(_ address: inout Address, on name: String) {
                name.withCString { interfaceName in
                    withUnsafeMutablePointer(to: &address) { pointer in
                        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
                            var entry = ifaddrs()
                            entry.ifa_name = UnsafeMutablePointer(mutating: interfaceName)
                            entry.ifa_addr = raw
                            entry.ifa_flags = UInt32(IFF_UP)
                            snapshot.collect(entry) { _ in 0 }
                        }
                    }
                }
            }
            if includeIPv4 {
                var v4 = sockaddr_in()
                v4.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                v4.sin_family = UInt8(AF_INET)
                v4.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
                collect(&v4, on: "en0")
            }
            var v6 = sockaddr_in6()
            v6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            v6.sin6_family = UInt8(AF_INET6)
            v6.sin6_addr = in6addr_loopback
            collect(&v6, on: "en1")
            return snapshot
        }
        let first = scan("en0", includeIPv4: true)
        #expect(first.isUp && first.addresses.v4 == "127.0.0.1" && first.addresses.v6 == nil)
        let next = scan("en1", includeIPv4: true)
        #expect(next.isUp && next.addresses.v4 == nil && next.addresses.v6 == "::1")
        let missing = scan("en0", includeIPv4: false)
        #expect(!missing.isUp && missing.addresses.v4 == nil && missing.addresses.v6 == nil)
    }
}
