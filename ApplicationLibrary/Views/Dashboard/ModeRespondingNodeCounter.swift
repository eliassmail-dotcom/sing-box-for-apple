import Foundation
import Library

/// Counts unique leaf outbounds with a successful recorded URLTest delay.
/// Group outbounds (selector / urltest) are containers, never counted as nodes.
/// The result describes the last known probe results, not an active connectivity check.
public struct ModeLatencyItem: Hashable {
    public let tag: String
    public let delayMs: UInt16

    public let measured: Bool

    public init(tag: String, delayMs: UInt16, measured: Bool? = nil) {
        self.measured = measured ?? (delayMs > 0)
        self.tag = tag
        self.delayMs = delayMs
    }
}

public struct ModeLatencyGroup: Hashable {
    public let tag: String
    public let members: [ModeLatencyItem]

    public init(tag: String, members: [ModeLatencyItem]) {
        self.tag = tag
        self.members = members
    }
}

public enum ModeRespondingNodeCounter {
    /// Use the same logical provider nodes as Groups. Visibility preferences
    /// are cosmetic and cannot remove a tier from the live route graph.
    public static func count(rootTag: String, liveGroups: [OutboundGroup]) -> Int? {
        guard liveGroups.contains(where: { $0.tag == rootTag }),
              liveGroups.allSatisfy(GroupDetailSnapshot.isComplete) else { return nil }
        let graph = GroupPresentationSettings().displayedGroups(liveGroups).map { group in
            ModeLatencyGroup(tag: group.tag, members: group.items.map {
                ModeLatencyItem(tag: $0.tag, delayMs: $0.urlTestDelay, measured: $0.hasURLTestResult)
            })
        }
        return count(rootTag: rootTag, groups: graph)
    }

    public static func count(rootTag: String, groups: [ModeLatencyGroup]) -> Int {
        let groupsByTag = Dictionary(groups.map { ($0.tag, $0) }, uniquingKeysWith: { first, _ in first })
        var visitedGroups = Set<String>()
        var respondingNodes = Set<String>()

        func visit(_ tag: String) {
            guard visitedGroups.insert(tag).inserted,
                  let group = groupsByTag[tag] else { return }
            for item in group.members {
                if groupsByTag[item.tag] != nil {
                    visit(item.tag)
                } else if item.measured {
                    respondingNodes.insert(item.tag)
                }
            }
        }

        visit(rootTag)
        return respondingNodes.count
    }
}
