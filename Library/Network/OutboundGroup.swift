import Foundation
import Libbox

public struct OutboundGroup: Codable, Hashable, Sendable {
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

public struct OutboundGroupItem: Codable, Hashable, Sendable {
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

    /// A fast local probe can take less than a millisecond. An absent
    /// history entry has both fields zero. Keep legacy delay-only records.
    public var hasURLTestResult: Bool {
        urlTestDelay > 0 || urlTestTime.timeIntervalSince1970 > 0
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

    public static func nextHealthyTag(in group: OutboundGroup) -> String? {
        guard GroupDetailSnapshot.isComplete(group) else { return nil }
        return nextTag(current: group.selected, tags: group.items.filter(\.hasURLTestResult).map(\.tag))
    }

    public static func nextHealthyTag(
        current: String,
        candidates: [(tag: String, delayMs: UInt16)]
    ) -> String? {
        nextTag(current: current, tags: candidates.filter { $0.delayMs > 0 }.map { $0.tag })
    }

    private static func nextTag(current: String, tags: [String]) -> String? {
        var seen = Set<String>()
        let healthy = tags.filter { seen.insert($0).inserted }
        guard !healthy.isEmpty else { return nil }
        if let index = healthy.firstIndex(of: current) {
            let next = healthy[(index + 1) % healthy.count]
            return next == current ? nil : next
        }
        return healthy.first
    }
}


/// A newer refresh, push, or session boundary invalidates outstanding pulls.
struct GroupReadEpoch {
    private var value: UInt64 = 0

    @discardableResult
    mutating func advance() -> UInt64 {
        value &+= 1
        return value
    }

    func accepts(_ revision: UInt64) -> Bool { revision == value }
}

/// Ordinary LX.60 lists are previews. Apple requests full snapshots for
/// both streams and pulls. Legacy merges never run on the live graph.
public enum GroupDetailSnapshot {
    public static func isComplete(_ group: OutboundGroup) -> Bool {
        guard let total = group.itemsTotal, total != 0 else { return true }
        return group.items.count == Int(total)
    }

    public static func merge(preview: OutboundGroup, detail: OutboundGroup?) -> OutboundGroup {
        guard var detail, detail.tag == preview.tag, detail.type == preview.type, detail.selectable == preview.selectable,
              isComplete(detail), detail.items.count >= preview.items.count,
              Set(preview.items.map(\.tag)).isSubset(of: Set(detail.items.map(\.tag))) else {
            return preview
        }
        if let total = preview.itemsTotal, total > 0, detail.items.count != Int(total) {
            return preview
        }
        // With a complete lean snapshot (also old cores), reject outdated membership.
        if isComplete(preview), Set(preview.items.map(\.tag)) != Set(detail.items.map(\.tag)) {
            return preview
        }
        detail.selected = preview.selected
        detail.isExpand = preview.isExpand
        let latest = Dictionary(preview.items.map { ($0.tag, $0) }, uniquingKeysWith: { first, _ in first })
        detail.items = detail.items.map { item in
            guard item.hasURLTestResult, var recent = latest[item.tag], recent.urlTestTime > item.urlTestTime else { return item }
            recent.penalties = item.penalties
            return recent
        }
        detail.itemsTotal = Int32(clamping: detail.items.count)
        return detail
    }
}
