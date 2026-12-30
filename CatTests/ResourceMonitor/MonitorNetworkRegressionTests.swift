import AppKit
import Kit
import Testing
@testable import Net

@MainActor
struct MonitorNetworkRegressionTests {
    @Test func popupShowsBothRatesAndLocalAddressAfterReopening() throws {
        let popup = Net.Popup(.network)
        var usage = Network_Usage()
        usage.bandwidth = Bandwidth(upload: 1024, download: 2048)
        func containsAddress(_ view: NSView, _ address: String) -> Bool {
            if let field = view as? NSTextField, field.stringValue == address { return true }
            return view.subviews.contains { containsAddress($0, address) }
        }
        for address in ["192.0.2.1", "192.0.2.2"] {
            usage.laddr.v4 = address
            popup.usageCallback(usage)
            popup.prepareForDisplay()
            let dashboard = try #require(popup.arrangedSubviews.first as? NSStackView)
            #expect(dashboard.arrangedSubviews.count == 2)
            #expect(dashboard.arrangedSubviews.allSatisfy { $0.frame.width > 0 && $0.frame.height > 0 })
            #expect(containsAddress(popup, address))
            popup.releaseContent()
        }
    }

    @Test func resetsDiscardEarlierTrafficAndInFlightCounters() {
        var baseline = NetworkCounterBaseline()
        func record(_ count: Int64, _ generation: UInt64) -> Int64? {
            let sample = NetworkBandwidthSample(counters: .interface(Bandwidth(upload: count, download: count)), uptime: Double(count))
            return baseline.changes(sample, startedAt: generation, sourceChanged: false, interval: 1, adjustForVPN: false)?.bytes.download
        }
        let old = baseline.generation
        #expect(record(100, old) == 0)
        #expect(record(200, old) == 100)
        baseline.reset()
        let new = baseline.generation
        #expect(record(500, old) == nil)
        #expect(record(600, new) == 0)
        #expect(record(615, new) == 15)
        baseline.reset()
        #expect(record(800, baseline.generation) == 0)
    }

    @Test func changingResetPolicyPreservesTotalsUntilStartup() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let past = now.addingTimeInterval(-60)
        #expect(NetworkUsageReset.action(for: .atStart, atStartup: false, next: nil, now: now) == .preserve)
        #expect(NetworkUsageReset.action(for: .atStart, atStartup: true, next: nil, now: now) == .reset)
        #expect(NetworkUsageReset.action(for: .never, atStartup: true, next: past, now: now) == .preserve)
        #expect(NetworkUsageReset.action(for: .oncePerDay, atStartup: false, next: nil, now: now) == .schedule)
        #expect(NetworkUsageReset.action(for: .oncePerDay, atStartup: false, next: past, now: now) == .reset)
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
