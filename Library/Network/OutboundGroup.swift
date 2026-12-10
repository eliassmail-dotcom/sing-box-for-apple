import Foundation
import Libbox

public struct OutboundGroup: Codable, Hashable {
    public let tag: String
    public let type: String
    public let displayType: String
    public var selected: String
    public let selectable: Bool
    public var isExpand: Bool
    public var items: [OutboundGroupItem]
    // Optional for decoding snapshots produced by older versions.
    public var itemsTotal: Int32?
    public var checkRunning: Bool?
    public var checkUrgent: Bool?
    public var lastCheckTime: Int64?
    public var lastSwitchReason: String?
    public var intervalSeconds: Int64?

    public init(tag: String, type: String, selected: String, selectable: Bool, isExpand: Bool, items: [OutboundGroupItem]) {
        self.tag = tag
        self.type = type
        displayType = LibboxProxyDisplayType(type)
        self.selected = selected
        self.selectable = selectable
        self.isExpand = isExpand
        self.items = items
    }

    public init(_ goGroup: LibboxOutboundGroup) {
        var goItems = [OutboundGroupItem]()
        let itemIterator = goGroup.getItems()!
        while itemIterator.hasNext() {
            goItems.append(OutboundGroupItem(itemIterator.next()!))
        }
        self.init(
            tag: goGroup.tag,
            type: goGroup.type,
            selected: goGroup.selected,
            selectable: goGroup.selectable,
            isExpand: goGroup.isExpand,
            items: goItems
        )
        itemsTotal = goGroup.itemsTotal
        checkRunning = goGroup.checkRunning
        checkUrgent = goGroup.checkUrgent
        lastCheckTime = goGroup.lastCheckTime
        lastSwitchReason = goGroup.lastSwitchReason
        intervalSeconds = goGroup.intervalSeconds
    }
}

public struct OutboundGroupItem: Codable, Hashable {
    public let tag: String
    public let type: String
    public let displayType: String
    public let urlTestTime: Date
    public let urlTestDelay: UInt16
    public var penalties: Int32?

    public init(tag: String, type: String, urlTestTime: Date, urlTestDelay: UInt16) {
        self.tag = tag
        self.type = type
        displayType = LibboxProxyDisplayType(type)
        self.urlTestTime = urlTestTime
        self.urlTestDelay = urlTestDelay
    }

    public init(_ item: LibboxOutboundGroupItem) {
        self.init(
            tag: item.tag,
            type: item.type,
            urlTestTime: Date(timeIntervalSince1970: Double(item.urlTestTime)),
            urlTestDelay: UInt16(clamping: item.urlTestDelay)
        )
        penalties = item.penalties
    }

    public var delayString: String {
        "\(urlTestDelay)ms"
    }
}


/// Shared selection rules for the Dashboard and the Control Center command.
/// Keep these rules in Library so the packet tunnel and iOS UI agree.
public enum LXNextNodeSelection {
    // Must match group.LXNextNodeTag in the sing-box-lx Go core.
    public static let commandTag = "__lx_next_node__"
    public static let strategyGroupTag = "Стратегия"

    /// Resolve the actual selected node through nested selectors and URLTest
    /// groups. The outer Strategy tag is intentionally not a node identifier.
    /// Used to verify that a Control Center request really changed the route.
    public static func activeLeafTag(in groups: [OutboundGroup]) -> String? {
        let byTag = Dictionary(groups.map { ($0.tag, $0) },
                               uniquingKeysWith: { first, _ in first })
        guard let strategy = byTag[strategyGroupTag], strategy.type == "selector" else {
            return nil
        }
        var next = strategy.selected
        var visited: Set<String> = [strategyGroupTag]
        for _ in 0..<12 {
            guard !next.isEmpty, visited.insert(next).inserted else { return nil }
            guard let nested = byTag[next] else { return next }
            guard nested.type == "selector" || nested.type == "urltest" else {
                return next
            }
            next = nested.selected
        }
        return nil
    }

    public static func nextHealthyTag(
        current: String,
        candidates: [(tag: String, delayMs: UInt16)]
    ) -> String? {
        var seen = Set<String>()
        let healthy = candidates.compactMap { candidate -> String? in
            guard candidate.delayMs > 0, !seen.contains(candidate.tag) else { return nil }
            seen.insert(candidate.tag)
            return candidate.tag
        }
        guard !healthy.isEmpty else { return nil }
        if let index = healthy.firstIndex(of: current) {
            let next = healthy[(index + 1) % healthy.count]
            return next == current ? nil : next
        }
        return healthy.first
    }
}
