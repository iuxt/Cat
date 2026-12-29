import Network
import Testing
@testable import Kit

struct MonitorNetworkRefreshTests {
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
}
