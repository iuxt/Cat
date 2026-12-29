import Foundation
import Network
import Testing
@testable import Kit
@testable import Net

struct MonitorNetworkRefreshTests {
    // Local processes exercise the same pipe and cancellation path as curl
    // without sending a request or touching the user's network preferences.
    @MainActor
    @Test func publicIPLookupDrainsThePipeAndRequiresSuccessfulExit() async throws {
        func run(_ executable: String, _ arguments: [String], cancel: Bool = false) async throws -> Data? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let lookup = PublicIPLookup(process)
            defer { withExtendedLifetime(lookup) {} }
            return try await withCheckedThrowingContinuation { continuation in
                do {
                    try lookup.start(on: .main) { _, data in continuation.resume(returning: data) }
                    if cancel { lookup.cancel() }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }

        let reply = try await run("/bin/echo", ["192.0.2.1"])
        #expect(reply == Data("192.0.2.1\n".utf8))
        let oversized = try await run("/usr/bin/head", ["-c", "2097152", "/dev/zero"])
        #expect(oversized == nil)
        let failed = try await run("/usr/bin/false", [])
        #expect(failed == nil)
        let cancelled = try await run("/bin/sleep", ["10"], cancel: true)
        #expect(cancelled == nil)
    }

    @Test func identicalRoutesOnlyRefreshOnceAndReconnectAlwaysRefreshes() {
        let route = Reachability.Route.online(interfaces: [4], gateways: [], ipv4: true, ipv6: true, dns: true)
        var changes = Reachability.RouteChanges()
        func accept(_ route: Reachability.Route) -> Bool { changes.accept(route) }
        #expect(accept(route))
        for _ in 0..<100 { #expect(!accept(route)) }
        #expect(accept(.offline))
        #expect(!accept(.offline))
        #expect(accept(route))

        // Stopping a monitor discards its last route.
        changes = Reachability.RouteChanges()
        #expect(accept(route))
    }

    @Test func routingChangesAreDetectedWhileReachable() {
        let gateway = NWEndpoint.hostPort(host: "192.0.2.1", port: 1)
        var changes = Reachability.RouteChanges()
        func accept(_ route: Reachability.Route) -> Bool { changes.accept(route) }
        #expect(accept(.online(interfaces: [4], gateways: [], ipv4: true, ipv6: false, dns: true)))
        #expect(accept(.online(interfaces: [5], gateways: [], ipv4: true, ipv6: false, dns: true)))
        #expect(accept(.online(interfaces: [5], gateways: [gateway], ipv4: true, ipv6: false, dns: true)))
        #expect(accept(.online(interfaces: [5], gateways: [gateway], ipv4: true, ipv6: true, dns: true)))
        #expect(accept(.online(interfaces: [5], gateways: [gateway], ipv4: false, ipv6: true, dns: true)))
    }

    @Test func addressChangesRespectTheStartupSampleAndBothAddressFamilies() {
        var local = LocalAddressChanges()
        func changed(_ interface: String, _ addresses: Network_addr) -> Bool {
            local.changed(interface: interface, addresses: addresses)
        }
        var addresses = Network_addr()
        addresses.v4 = "192.0.2.1"
        #expect(!changed("en0", addresses))
        #expect(!changed("en0", Network_addr()))
        #expect(!changed("en0", addresses))
        addresses.v4 = "192.0.2.2"
        #expect(changed("en0", addresses))
        addresses.v6 = "2001:db8::1"
        #expect(changed("en0", addresses))
        addresses.v4 = nil
        #expect(changed("en0", addresses))
        #expect(changed("en1", addresses))
        #expect(!changed("en1", addresses))
    }
}
