import Foundation

public struct Connection: Codable, Hashable, Equatable {
    public let id: String
    public let inbound: String
    public let inboundType: String
    public let ipVersion: Int32
    public let network: String
    public let source: String
    public let destination: String
    public let domain: String
    public let displayDestination: String
    public let protocolName: String
    public let user: String
    public let fromOutbound: String
    public let createdAt: Date
    public let closedAt: Date?
    public var upload: Int64
    public var download: Int64
    public var uploadTotal: Int64
    public var downloadTotal: Int64
    public let rule: String
    public let outbound: String
    public let outboundType: String
    public let chain: [String]

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(upload)
        hasher.combine(download)
        hasher.combine(uploadTotal)
        hasher.combine(downloadTotal)
        hasher.combine(closedAt)
    }

    public static func == (lhs: Connection, rhs: Connection) -> Bool {
        lhs.id == rhs.id &&
            lhs.upload == rhs.upload &&
            lhs.download == rhs.download &&
            lhs.uploadTotal == rhs.uploadTotal &&
            lhs.downloadTotal == rhs.downloadTotal &&
            lhs.closedAt == rhs.closedAt
    }

    // Search the observed route, not just the destination. Only recognized
    // prefixes are parsed as fields, so IPv6 and host:port remain searchable.
    func performSearch(_ content: String) -> Bool {
        let filters: [String: [String]] = [
            "network": [network], "inbound": [inbound], "inbound.type": [inboundType],
            "source": [source], "destination": [destination, displayDestination],
            "domain": [domain], "protocol": [protocolName], "outbound": [outbound, fromOutbound],
            "outbound.type": [outboundType], "rule": [rule], "chain": chain,
            "ip": [String(ipVersion)], "state": [closedAt == nil ? "active" : "closed"]
        ]
        let exact: Set<String> = ["network", "inbound.type", "outbound.type", "ip", "state"]
        return content.split(whereSeparator: { $0.isWhitespace }).allSatisfy { word in
            let token = String(word)
            if let colon = token.firstIndex(of: ":") {
                let field = String(token[..<colon]).lowercased()
                if let values = filters[field] {
                    let value = String(token[token.index(after: colon)...])
                    guard !value.isEmpty else { return false }
                    return values.contains {
                        exact.contains(field) ? $0.caseInsensitiveCompare(value) == .orderedSame : $0.localizedCaseInsensitiveContains(value)
                    }
                }
            }
            return [destination, displayDestination, domain, outbound, fromOutbound, rule]
                .contains { $0.localizedCaseInsensitiveContains(token) } ||
                chain.contains { $0.localizedCaseInsensitiveContains(token) }
        }
    }
}
