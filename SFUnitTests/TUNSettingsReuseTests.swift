#if os(iOS)
import NetworkExtension
import XCTest
@testable import Library

final class TUNSettingsReuseTests: XCTestCase {
    private func settings() -> NEPacketTunnelNetworkSettings {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        s.mtu = 1500
        let ip = NEIPv4Settings(addresses: ["172.19.0.1"], subnetMasks: ["255.255.255.252"])
        ip.includedRoutes = [NEIPv4Route.default()]
        s.ipv4Settings = ip
        s.dnsSettings = NEDNSSettings(servers: ["172.19.0.2"])
        return s
    }

    func testOnlySameAppliedSettingsAndDescriptorAreReusable() {
        let state = TUNSettingsReuseState()
        let key = TUNNetworkSettingsKey(settings())
        XCTAssertFalse(state.matches(key, fd: 7))
        let generation = state.invalidate()
        state.recordApplied(key, fd: 7, generation: generation)
        XCTAssertTrue(state.matches(TUNNetworkSettingsKey(settings()), fd: 7))
        XCTAssertFalse(state.matches(key, fd: 8))
        let changed = settings()
        changed.mtu = 1400
        XCTAssertFalse(state.matches(TUNNetworkSettingsKey(changed), fd: 7))
        changed.mtu = 1500
        changed.ipv4Settings?.excludedRoutes = [NEIPv4Route(destinationAddress: "192.168.0.0", subnetMask: "255.255.255.0")]
        XCTAssertFalse(state.matches(TUNNetworkSettingsKey(changed), fd: 7))
        changed.ipv4Settings?.excludedRoutes = nil
        changed.dnsSettings = NEDNSSettings(servers: ["1.1.1.1"])
        XCTAssertFalse(state.matches(TUNNetworkSettingsKey(changed), fd: 7))
        state.invalidate()
        XCTAssertFalse(state.matches(key, fd: 7))
        state.recordApplied(key, fd: 7, generation: generation)
        XCTAssertFalse(state.matches(key, fd: 7))
    }

    func testManualRoutingOnlyInstallsConnectedIPv4Subnets() {
        let routes = ExtensionPlatformInterface.connectedIPv4Routes(
            addresses: ["172.19.0.5", "10.8.0.7", "192.0.2.1", "invalid", "10.0.0.1", "10.0.0.1"],
            masks: ["255.255.255.252", "255.255.255.0", "255.255.255.255", "255.255.255.0", "0.0.0.0", "255.0.255.0"])
        XCTAssertEqual(routes.map(\.destinationAddress), ["172.19.0.4", "10.8.0.0"])
        XCTAssertEqual(routes.map(\.destinationSubnetMask), ["255.255.255.252", "255.255.255.0"])
    }

    func testProxyAndIPv6ChangesInvalidateKey() {
        let s = settings()
        let key = TUNNetworkSettingsKey(s)
        let proxy = NEProxySettings()
        proxy.httpEnabled = true
        proxy.httpServer = NEProxyServer(address: "127.0.0.1", port: 8080)
        s.proxySettings = proxy
        XCTAssertNotEqual(key, TUNNetworkSettingsKey(s))
        s.proxySettings = nil
        s.ipv6Settings = NEIPv6Settings(addresses: ["fd00::1"], networkPrefixLengths: [64])
        XCTAssertNotEqual(key, TUNNetworkSettingsKey(s))
    }
}
#endif
