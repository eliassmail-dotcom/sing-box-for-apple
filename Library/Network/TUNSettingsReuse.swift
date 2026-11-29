#if os(iOS)
import Darwin
import Foundation
import NetworkExtension

// Semantic key for the settings constructed by ExtensionPlatformInterface.
// Keep in sync with every setting assigned there. No JSON/proxy secrets logged.
struct TUNNetworkSettingsKey: Equatable {
    let fields: [String: [String]]

    init(_ settings: NEPacketTunnelNetworkSettings) {
        var f: [String: [String]] = ["remote": [settings.tunnelRemoteAddress]]
        f["mtu"] = settings.mtu.map { [$0.stringValue] }
        if let ip = settings.ipv4Settings {
            f["v4.address"] = ip.addresses
            f["v4.mask"] = ip.subnetMasks
            f["v4.in"] = ip.includedRoutes?.flatMap { [$0.destinationAddress, $0.destinationSubnetMask] }
            f["v4.out"] = ip.excludedRoutes?.flatMap { [$0.destinationAddress, $0.destinationSubnetMask] }
        }
        if let ip = settings.ipv6Settings {
            f["v6.address"] = ip.addresses
            f["v6.prefix"] = ip.networkPrefixLengths.map { $0.stringValue }
            f["v6.in"] = ip.includedRoutes?.flatMap { [$0.destinationAddress, $0.destinationNetworkPrefixLength.stringValue] }
            f["v6.out"] = ip.excludedRoutes?.flatMap { [$0.destinationAddress, $0.destinationNetworkPrefixLength.stringValue] }
        }
        if let dns = settings.dnsSettings {
            f["dns.servers"] = dns.servers
            f["dns.match"] = dns.matchDomains
            f["dns.noSearch"] = [String(dns.matchDomainsNoSearch)]
        }
        if let proxy = settings.proxySettings {
            f["proxy.enabled"] = [String(proxy.httpEnabled), String(proxy.httpsEnabled)]
            f["proxy.http"] = proxy.httpServer.map { [$0.address, String($0.port)] }
            f["proxy.https"] = proxy.httpsServer.map { [$0.address, String($0.port)] }
            f["proxy.exceptions"] = proxy.exceptionList
            f["proxy.match"] = proxy.matchDomains
        }
        fields = f
    }
}

// Cache only successfully installed NE settings within this provider lifetime.
// A concurrent invalidation must never re-arm a stale successful application.
final class TUNSettingsReuseState {
    static func isOpen(_ fd: Int32) -> Bool { fd >= 0 && fcntl(fd, F_GETFD) != -1 }

    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var applied: (key: TUNNetworkSettingsKey, fd: Int32)?

    @discardableResult
    func invalidate() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        applied = nil
        return generation
    }

    func recordApplied(_ key: TUNNetworkSettingsKey, fd: Int32, generation: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard self.generation == generation else { return }
        applied = (key, fd)
    }

    func matches(_ key: TUNNetworkSettingsKey, fd: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let applied else { return false }
        return applied.fd == fd && applied.key == key
    }
}
#endif
