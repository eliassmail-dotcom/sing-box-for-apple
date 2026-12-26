import Libbox
import Library
import SwiftUI

@MainActor
public class GroupListViewModel: BaseViewModel {
    @Published public var groups: [OutboundGroup] = []
    @Published public var testingGroups: Set<String> = []

    private weak var client: CommandClient?
    private var generation: UInt64 = 0
    private var changing = Set<String>()
    private var expanding = Set<String>()

    override public init() {
        super.init()
        isLoading = true
    }

    public func connect(_ client: CommandClient) {
        reset()
        self.client = client
        if Variant.screenshotMode {
            let selectorItems: [OutboundGroupItem] = [
                OutboundGroupItem(tag: "server", type: "Shadowsocks", urlTestTime: .now, urlTestDelay: 10),
                OutboundGroupItem(tag: "server2", type: "WireGuard", urlTestTime: .now, urlTestDelay: 20),
                OutboundGroupItem(tag: "auto", type: "URLTest", urlTestTime: .now, urlTestDelay: 30),
            ]
            let urlTestItems: [OutboundGroupItem] = (0 ..< 137).map { index in
                let tag = index == 0 ? "Tokyo" : "node-\(index)"
                let delay = UInt16(100 + index * 13)
                return OutboundGroupItem(tag: tag, type: "Shadowsocks", urlTestTime: .now, urlTestDelay: delay)
            }
            groups = [
                OutboundGroup(tag: "my_group", type: "selector", selected: "server", selectable: true, isExpand: true, items: selectorItems),
                OutboundGroup(tag: "Auto", type: "urltest", selected: "Tokyo", selectable: true, isExpand: false, items: urlTestItems),
            ]
            isLoading = false
            return
        }
        setGroups(client.groups)
        client.refreshGroups()
    }

    public func disconnect() {
        client = nil
        reset()
    }

    public func reset() {
        generation &+= 1
        changing.removeAll()
        expanding.removeAll()
        testingGroups.removeAll()
        groups = []
        isLoading = true
    }

    // One authoritative, complete graph for all views. Do not mix a lean
    // preview, a cached tail, and optimistic state from different sessions.
    public func setGroups(_ snapshot: [OutboundGroup]?) {
        guard !Variant.screenshotMode else { return }
        guard let snapshot, snapshot.allSatisfy(GroupDetailSnapshot.isComplete) else {
            reset()
            return
        }
        if snapshot.isEmpty {
            reset()
            isLoading = false
            return
        }
        if groups != snapshot { groups = snapshot }
        isLoading = false
    }

    public func selectOutbound(groupTag: String, outboundTag: String) {
        guard let group = groups.first(where: { $0.tag == groupTag }), group.selectable,
              group.items.contains(where: { $0.tag == outboundTag }),
              changing.insert(groupTag).inserted else { return }
        let epoch = generation
        Task {
            defer {
                if generation == epoch {
                    changing.remove(groupTag)
                    client?.refreshGroups()
                }
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try CommandTarget.standaloneClient().selectOutbound(groupTag, outboundTag: outboundTag)
                }.value
                // Selection is published by the core. Never mask a rejected
                // or subsequent external choice with a pending override.
            } catch {
                guard generation == epoch else { return }
                alert = AlertState(action: "select outbound", error: error)
            }
        }
    }

    public func toggleExpand(groupTag: String) {
        guard let current = groups.first(where: { $0.tag == groupTag }),
              expanding.insert(groupTag).inserted else { return }
        let isExpand = !current.isExpand
        let epoch = generation
        Task {
            defer {
                if generation == epoch { expanding.remove(groupTag) }
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try CommandTarget.standaloneClient().setGroupExpand(groupTag, isExpand: isExpand)
                }.value
                guard generation == epoch, let index = groups.firstIndex(where: { $0.tag == groupTag }) else { return }
                withAnimation(.easeInOut(duration: 0.25)) { groups[index].isExpand = isExpand }
                client?.refreshGroups()
            } catch {
                guard generation == epoch else { return }
                alert = AlertState(action: "update group expansion", error: error)
            }
        }
    }

    public func performGroupURLTest(_ groupTag: String) {
        performURLTest(groupTag)
    }

    public func performURLTest(_ tag: String) {
        guard testingGroups.insert(tag).inserted else { return }
        let epoch = generation
        Task {
            defer {
                if generation == epoch { testingGroups.remove(tag) }
            }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try CommandTarget.standaloneClient().urlTest(tag)
                }.value
                // The RPC only enqueues work. Live checkRunning/lastCheckTime
                // come from the full frames, including a final completion frame.
                guard generation == epoch else { return }
                client?.refreshGroups()
            } catch {
                guard generation == epoch else { return }
                alert = AlertState(action: "run URL test", error: error)
            }
        }
    }
}
