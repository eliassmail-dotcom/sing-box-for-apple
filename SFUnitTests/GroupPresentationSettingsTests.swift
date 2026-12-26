import Foundation
import XCTest
@testable import Library

final class GroupPresentationSettingsTests: XCTestCase {
    func testDefaultsShowAllInSourceOrder() {
        let settings = GroupPresentationSettings()
        XCTAssertEqual(settings.visibleTags(available: ["Стратегия", "Пул A", "Gemini+"]), ["Стратегия", "Пул A", "Gemini+"])
    }

    func testCustomOrderAndHiddenItemsDoNotChangeAvailableList() {
        var settings = GroupPresentationSettings()
        settings.setOrder(["Gemini+", "Стратегия", "Пул A"])
        settings.setVisible(false, for: "Стратегия")
        let original = ["Стратегия", "Пул A", "Gemini+", "Пул B"]
        XCTAssertEqual(settings.visibleTags(available: original), ["Gemini+", "Пул A", "Пул B"])
        XCTAssertEqual(original, ["Стратегия", "Пул A", "Gemini+", "Пул B"])
        settings.setVisible(true, for: "Стратегия")
        XCTAssertEqual(settings.visibleTags(available: original), ["Gemini+", "Стратегия", "Пул A", "Пул B"])
    }

    func testNewGroupsAppendAndRemovedTagsAreNotShown() {
        var settings = GroupPresentationSettings()
        settings.setOrder(["Пул B", "Пул A"])
        settings.setVisible(false, for: "Пул B")
        XCTAssertEqual(settings.visibleTags(available: ["Пул A", "Пул C"]), ["Пул A", "Пул C"])
        XCTAssertEqual(settings.visibleTags(available: ["Пул A", "Пул B", "Пул C"]), ["Пул A", "Пул C"])
    }

    func testStoreIsProfileScopedAndSurvivesEncoding() throws {
        var first = GroupPresentationSettings()
        first.setOrder(["Gemini+", "Пул A"])
        first.setVisible(false, for: "Пул A")
        var store = GroupPresentationStore()
        store.profiles["1"] = first
        let reloaded = try GroupPresentationStore.decode(store.encode())
        XCTAssertEqual(reloaded.profiles["1"]?.visibleTags(available: ["Пул A", "Gemini+"]), ["Gemini+"])
        XCTAssertEqual(reloaded.profiles["2"]?.hidden, nil)
        XCTAssertEqual(try GroupPresentationStore.decode(""), GroupPresentationStore())
    }

    func testProviderPairsAppearAsNodesNotGroups() {
        let now = Date()
        func item(_ tag: String, _ type: String, _ delay: UInt16 = 0) -> OutboundGroupItem {
            OutboundGroupItem(tag: tag, type: type, urlTestTime: now, urlTestDelay: delay)
        }
        func group(_ tag: String, _ type: String, _ selected: String, _ items: [OutboundGroupItem]) -> OutboundGroup {
            OutboundGroup(tag: tag, type: type, selected: selected, selectable: type == "selector", isExpand: true, items: items)
        }
        let logical = item("Country", "urltest")
        let pair = group("Country", "urltest", "Country #2", [item("Country #1", "vless", 90), item("Country #2", "vless", 40)])
        let unrelated = group("Other", "urltest", "Other #1", [item("Other #1", "vless"), item("Other #2", "vless")])
        let groups = [
            group("Стратегия", "selector", "Country", [item("Авто · Базовая", "urltest"), logical]),
            group("Авто · Базовая", "urltest", "Country", [logical]),
            pair, unrelated,
        ]
        XCTAssertEqual(GroupPresentationSettings.providerPairTags(in: groups), ["Country"])
        let shown = GroupPresentationSettings().displayedGroups(groups)
        XCTAssertEqual(shown.map(\.tag), ["Стратегия", "Авто · Базовая", "Other"])
        XCTAssertEqual(shown[0].selected, "Country")
        XCTAssertEqual(shown[0].items.last?.tag, "Country")
        XCTAssertEqual(shown[0].items.last?.type, "vless")
        XCTAssertEqual(shown[0].items.last?.urlTestDelay, 40)
        XCTAssertEqual(groups[0].items.last?.type, "urltest")
        XCTAssertEqual(groups[2].items.count, 2)
    }

    func testProviderPairsOfflineAndRussiaChain() {
        let json = """
        {"outbounds":[
          {"tag":"Ru 🔗 Авто","type":"urltest","outbounds":["Ru 🔗 Country"]},
          {"tag":"Ru 🔗 Ручной","type":"selector","outbounds":["Ru 🔗 Country"]},
          {"tag":"Ru 🔗 Country","type":"urltest","mode":"failover","outbounds":["Ru 🔗 Country #1","Ru 🔗 Country #2"]},
          {"tag":"Ru 🔗 Country #1","type":"vless"},
          {"tag":"Ru 🔗 Country #2","type":"vless"},
          {"tag":"Other","type":"urltest","outbounds":["Other #1","Other #2"]},
          {"tag":"Other #1","type":"vless"},
          {"tag":"Other #2","type":"vless"}
        ]}
        """
        XCTAssertEqual(GroupPresentationSettings.tagsFromConfig(json), ["Ru 🔗 Авто", "Ru 🔗 Ручной", "Other"])
    }

    func testInternalChainHopsAreNotDisplayed() {
        let now = Date()
        let leaf = OutboundGroupItem(tag: "node", type: "vless", urlTestTime: now, urlTestDelay: 40)
        let hop = OutboundGroupItem(tag: "chain#0", type: "chain-hop", urlTestTime: now, urlTestDelay: 0)
        let userChain = OutboundGroupItem(tag: "chain", type: "chain", urlTestTime: now, urlTestDelay: 50)
        let strategy = OutboundGroup(tag: "Стратегия", type: "selector", selected: "chain", selectable: true, isExpand: true, items: [leaf, hop, userChain])
        let internalHop = OutboundGroup(tag: "chain#0", type: "chain-hop", selected: "node", selectable: false, isExpand: true, items: [leaf])
        let shown = GroupPresentationSettings().displayedGroups([strategy, internalHop])
        XCTAssertEqual(shown.map(\.tag), ["Стратегия"])
        XCTAssertEqual(shown[0].items.map(\.tag), ["node", "chain"])
        XCTAssertEqual(strategy.items.map(\.tag), ["node", "chain#0", "chain"])
    }

    func testOfflineGroupsReadFromConfig() {
        let json = """
        {"outbounds":[
          {"tag":"Стратегия","type":"selector","outbounds":[]},
          {"tag":"Пул A","type":"urltest","outbounds":[]},
          {"tag":"узел","type":"vless"},
          {"tag":"Стратегия","type":"selector","outbounds":[]}
        ]}
        """
        XCTAssertEqual(GroupPresentationSettings.tagsFromConfig(json), ["Стратегия", "Пул A"])
        XCTAssertTrue(GroupPresentationSettings.tagsFromConfig("invalid").isEmpty)
    }

    private func detailedGroup(_ count: Int = 40, tag: String = "Стратегия") -> OutboundGroup {
        let items = (0..<count).map {
            OutboundGroupItem(tag: "node-\($0)", type: "vless", urlTestTime: Date(timeIntervalSince1970: 1), urlTestDelay: UInt16($0+1))
        }
        var group = OutboundGroup(tag: tag, type: "selector", selected: "node-0", selectable: true, isExpand: true, items: items)
        group.itemsTotal = Int32(count)
        return group
    }

    func testLX60FullDetailPreservesTailAndLiveSelection() {
        let detail = detailedGroup()
        var preview = detail
        preview.items = Array(detail.items.prefix(10))
        preview.selected = "node-39"
        preview.items[0] = OutboundGroupItem(tag: "node-0", type: "vless", urlTestTime: Date(timeIntervalSince1970: 2), urlTestDelay: 123)
        XCTAssertFalse(GroupDetailSnapshot.isComplete(preview))
        let merged = GroupDetailSnapshot.merge(preview: preview, detail: detail)
        XCTAssertTrue(GroupDetailSnapshot.isComplete(merged))
        XCTAssertEqual(merged.items.count, 40)
        XCTAssertEqual(merged.items.filter { $0.tag.contains("node-39") }.map(\.tag), ["node-39"])
        XCTAssertEqual(merged.selected, "node-39")
        XCTAssertEqual(merged.items[0].urlTestDelay, 123)
        // A later lean update must not shrink the visible list or undo collapse.
        preview.isExpand = false
        let collapsed = GroupDetailSnapshot.merge(preview: preview, detail: merged)
        XCTAssertFalse(collapsed.isExpand)
        XCTAssertEqual(collapsed.items.count, 40)
    }

    func testLX60RejectsStaleOrIncompleteDetail() {
        let detail = detailedGroup()
        var preview = detail
        preview.items = Array(detail.items.prefix(10))
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: preview, detail: nil), preview)
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: preview, detail: preview), preview)
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: preview, detail: detailedGroup(39)), preview)
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: preview, detail: detailedGroup(40, tag: "Other")), preview)
        preview.items[9] = OutboundGroupItem(tag: "new-node", type: "vless", urlTestTime: .now, urlTestDelay: 0)
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: preview, detail: detail), preview)
    }

    func testLX60CompletePreviewRemainsCompatibleWithOlderCore() {
        let group = detailedGroup(5)
        var legacy = group
        legacy.itemsTotal = nil
        XCTAssertTrue(GroupDetailSnapshot.isComplete(legacy))
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: legacy, detail: nil), legacy)
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: legacy, detail: detailedGroup(40)), legacy)
        XCTAssertEqual(GroupDetailSnapshot.merge(preview: group, detail: group).items, group.items)
    }

    func testLX60ProjectionRecognizesLogicalNodesBeyondPreview() {
        let now = Date()
        let logical = OutboundGroupItem(tag: "Country", type: "urltest", urlTestTime: now, urlTestDelay: 0)
        var strategy = detailedGroup(40)
        strategy.items[39] = logical
        var base = detailedGroup(37, tag: "Авто · Базовая")
        base.items[36] = logical
        let pair = OutboundGroup(tag: "Country", type: "urltest", selected: "Country #2", selectable: false, isExpand: false, items: [
            OutboundGroupItem(tag: "Country #1", type: "vless", urlTestTime: now, urlTestDelay: 80),
            OutboundGroupItem(tag: "Country #2", type: "vless", urlTestTime: now, urlTestDelay: 40)
        ])
        var leanStrategy = strategy
        leanStrategy.items = Array(strategy.items.prefix(10))
        var leanBase = base
        leanBase.items = Array(base.items.prefix(10))
        let complete = [
            GroupDetailSnapshot.merge(preview: leanStrategy, detail: strategy),
            GroupDetailSnapshot.merge(preview: leanBase, detail: base),
            pair
        ]
        let projected = GroupPresentationSettings().displayedGroups(complete)
        XCTAssertEqual(projected.map(\.tag), ["Стратегия", "Авто · Базовая"])
        XCTAssertEqual(projected[0].items.count, 40)
        XCTAssertEqual(projected[1].items.count, 37)
        XCTAssertEqual(projected[0].items.last?.type, "vless")
        XCTAssertEqual(projected[0].items.last?.urlTestDelay, 40)
    }


    func testB124StalePullCannotReplaceNewerStreamOrSession() {
        var epoch = GroupReadEpoch()
        let first = epoch.advance()
        let second = epoch.advance()
        XCTAssertFalse(epoch.accepts(first))
        XCTAssertTrue(epoch.accepts(second))
        epoch.advance() // push
        XCTAssertFalse(epoch.accepts(second))
        let foreground = epoch.advance()
        epoch.advance() // disconnect
        XCTAssertFalse(epoch.accepts(foreground))
    }

    func testB124ClearedHistoryIsNeverRevivedByAnOlderPreview() {
        var full = detailedGroup(40)
        var preview = full
        preview.items = Array(preview.items.prefix(10))
        full.items[0] = OutboundGroupItem(tag: full.items[0].tag, type: "vless",
                                         urlTestTime: Date(timeIntervalSince1970: 0), urlTestDelay: 0)
        XCTAssertFalse(GroupDetailSnapshot.merge(preview: preview, detail: full).items[0].hasURLTestResult)
        full.itemsTotal = 39
        XCTAssertFalse(GroupDetailSnapshot.isComplete(full))
    }
}
