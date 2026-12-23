import Libbox
import Library
import SwiftUI

@MainActor
public class GroupListViewModel: BaseViewModel {
    @Published public var groups: [OutboundGroup] = []
    @Published public var testingGroups: Set<String> = []

    private var pendingSelections: [String: String] = [:]
    private var pendingExpands: [String: Bool] = [:]
    private var previews: [OutboundGroup] = []
    private var details: [String: OutboundGroup] = [:]
    private var detailTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var detailEpoch: UInt64 = 0
    private var visible = false
    private var connected = false
    private var lastDetailRequest = Date.distantPast

    override public init() {
        super.init()
        isLoading = true
    }

    public func connect() {
        visible = true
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
            previews = groups
            isLoading = false
            return
        }
        requestDetails()
        // Poll only while Groups is visible. The lean stream does not report
        // changes to unlisted members, so expanded groups need a bounded pull.
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                self?.requestDetails()
            }
        }
    }

    public func disconnect() {
        visible = false
        pollTask?.cancel()
        pollTask = nil
        invalidateDetails()
    }

    public func setConnected(_ value: Bool) {
        guard !Variant.screenshotMode else { return }
        connected = value
        if !value {
            previews = []
            invalidateDetails()
            isLoading = true
        } else {
            requestDetails(force: true)
        }
    }

    public func invalidateDetails() {
        detailEpoch &+= 1
        detailTask?.cancel()
        detailTask = nil
        details.removeAll()
        lastDetailRequest = .distantPast
        pendingSelections.removeAll()
        pendingExpands.removeAll()
        publishGroups()
    }

    private func publishGroups() {
        let next = previews.map { GroupDetailSnapshot.merge(preview: $0, detail: details[$0.tag]) }
        if next != groups { groups = next }
    }

    private func requestDetails(force: Bool = false) {
        guard visible, connected, !Variant.screenshotMode, detailTask == nil else { return }
        guard force || Date().timeIntervalSince(lastDetailRequest) >= 4 else { return }
        // Pull every truncated group (also the parents used to classify
        // provider pairs) and any expanded URLTest with detailed statistics.
        let tags = previews.filter {
            !GroupDetailSnapshot.isComplete($0) || ($0.isExpand && $0.type == "urltest")
        }.map(\.tag)
        guard !tags.isEmpty else { return }
        lastDetailRequest = Date()
        let epoch = detailEpoch
        detailTask = Task { [weak self] in
            let snapshots = await Self.fetchDetails(tags)
            guard let self, !Task.isCancelled, self.visible, self.detailEpoch == epoch else { return }
            self.detailTask = nil
            for snapshot in snapshots where self.previews.contains(where: { $0.tag == snapshot.tag }) {
                guard GroupDetailSnapshot.isComplete(snapshot) else { continue }
                self.details[snapshot.tag] = snapshot
            }
            self.publishGroups()
        }
    }

    private nonisolated static func fetchDetails(_ tags: [String]) async -> [OutboundGroup] {
        let task = Task.detached(priority: .userInitiated) {
            guard let client = try? CommandTarget.standaloneClient() else { return [OutboundGroup]() }
            return tags.compactMap { tag -> OutboundGroup? in
                guard !Task.isCancelled else { return nil }
                do {
                    let group: LibboxOutboundGroup? = try client.getGroup(tag)
                    return group.map { OutboundGroup($0) }
                } catch {
                    // Keep a previously verified full snapshot on transient errors.
                    return nil
                }
            }
        }
        return await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
    }

    public func setGroups(_ newGroups: [OutboundGroup]?) {
        guard !Variant.screenshotMode else { return }
        guard var newGroups else {
            previews = []
            invalidateDetails()
            isLoading = true
            return
        }
        for index in newGroups.indices {
            let tag = newGroups[index].tag
            if let pendingSelected = pendingSelections[tag] {
                if newGroups[index].selected == pendingSelected {
                    pendingSelections.removeValue(forKey: tag)
                } else {
                    newGroups[index].selected = pendingSelected
                }
            }
            if let pendingExpand = pendingExpands[tag] {
                if newGroups[index].isExpand == pendingExpand {
                    pendingExpands.removeValue(forKey: tag)
                } else {
                    newGroups[index].isExpand = pendingExpand
                }
            }
        }
        previews = newGroups
        let present = Set(newGroups.map(\.tag))
        details = details.filter { present.contains($0.key) }
        publishGroups()
        isLoading = false
        requestDetails()
    }

    public func selectOutbound(groupTag: String, outboundTag: String) {
        if let index = previews.firstIndex(where: { $0.tag == groupTag }) {
            previews[index].selected = outboundTag
            publishGroups()
        }
        pendingSelections[groupTag] = outboundTag

        Task {
            await doSelectOutbound(groupTag: groupTag, outboundTag: outboundTag)
            requestDetails(force: true)
        }
    }

    private nonisolated func doSelectOutbound(groupTag: String, outboundTag: String) async {
        do {
            try await CommandTarget.standaloneClient().selectOutbound(groupTag, outboundTag: outboundTag)
        } catch {
            await MainActor.run {
                alert = AlertState(action: "select outbound", error: error)
            }
        }
    }

    public func toggleExpand(groupTag: String) {
        guard let index = previews.firstIndex(where: { $0.tag == groupTag }) else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            previews[index].isExpand.toggle()
            publishGroups()
        }
        let isExpand = previews[index].isExpand
        pendingExpands[groupTag] = isExpand
        Task {
            await setGroupExpand(tag: groupTag, isExpand: isExpand)
            requestDetails(force: true)
        }
        if isExpand { requestDetails(force: true) }
    }

    private nonisolated func setGroupExpand(tag: String, isExpand: Bool) async {
        do {
            try await CommandTarget.standaloneClient().setGroupExpand(tag, isExpand: isExpand)
        } catch {
            await MainActor.run {
                alert = AlertState(action: "update group expansion", error: error)
            }
        }
    }

    public func performGroupURLTest(_ groupTag: String) {
        testingGroups.insert(groupTag)
        Task {
            await doURLTest(tag: groupTag)
            testingGroups.remove(groupTag)
            requestDetails(force: true)
        }
    }

    public func performURLTest(_ tag: String) {
        Task {
            await doURLTest(tag: tag)
            requestDetails(force: true)
        }
    }

    private nonisolated func doURLTest(tag: String) async {
        do {
            try await CommandTarget.standaloneClient().urlTest(tag)
        } catch {
            await MainActor.run {
                alert = AlertState(action: "run URL test", error: error)
            }
        }
    }
}
