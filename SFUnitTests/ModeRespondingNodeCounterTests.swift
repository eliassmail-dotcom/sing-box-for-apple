import XCTest
import Library
@testable import ApplicationLibrary

final class ModeRespondingNodeCounterTests: XCTestCase {
    func testCountsOnlyRespondingNodesAndNotGroups() {
        let groups = [
            ModeLatencyGroup(tag: "Авто · Базовая", members: [
                ModeLatencyItem(tag: "Пул A", delayMs: 147),
                ModeLatencyItem(tag: "живой", delayMs: 65),
                ModeLatencyItem(tag: "без ответа", delayMs: 0),
            ]),
            ModeLatencyGroup(tag: "Пул A", members: [
                ModeLatencyItem(tag: "другой", delayMs: 223),
                ModeLatencyItem(tag: "без ответа", delayMs: 0),
            ]),
        ]
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: "Авто · Базовая", groups: groups), 2)
    }

    func testUniqueNodesAcrossNestedGroupsAndCycles() {
        let groups = [
            ModeLatencyGroup(tag: "Ручной выбор", members: [
                ModeLatencyItem(tag: "Пул A", delayMs: 0),
                ModeLatencyItem(tag: "Пул B", delayMs: 0),
            ]),
            ModeLatencyGroup(tag: "Пул A", members: [
                ModeLatencyItem(tag: "узел 1", delayMs: 108),
                ModeLatencyItem(tag: "Пул B", delayMs: 0),
            ]),
            ModeLatencyGroup(tag: "Пул B", members: [
                ModeLatencyItem(tag: "узел 1", delayMs: 154),
                ModeLatencyItem(tag: "узел 2", delayMs: 300),
                ModeLatencyItem(tag: "Ручной выбор", delayMs: 0),
            ]),
        ]
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: "Ручной выбор", groups: groups), 2)
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: "неизвестно", groups: groups), 0)
    }

    func testZeroWhenNoSuccessfulTests() {
        let groups = [ModeLatencyGroup(tag: "Gemini", members: [
            ModeLatencyItem(tag: "vless 1", delayMs: 0),
            ModeLatencyItem(tag: "vless 2", delayMs: 0),
        ])]
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: "Gemini", groups: groups), 0)
    }

    private func live(_ tag: String, _ size: Int, missing: Set<Int> = [2,3,4,5,6]) -> OutboundGroup {
        let members = (0..<size).map { i in
            OutboundGroupItem(tag: "p\(i)", type: "vless",
                              urlTestTime: Date(timeIntervalSince1970: missing.contains(i) ? 0 : 20),
                              urlTestDelay: missing.contains(i) ? 0 : UInt16(i + 1))
        }
        var group = OutboundGroup(tag: tag, type: "urltest", selected: "p1",
                                  selectable: false, isExpand: true, items: members)
        group.itemsTotal = Int32(size)
        return group
    }

    func testB124DashboardUsesRealHistoryBeyondTen() {
        for size in [40, 160] {
            let full = live("Авто · Базовая", size)
            var lean = full
            lean.items = Array(full.items.prefix(10))
            XCTAssertEqual(lean.items.filter(\.hasURLTestResult).count, 5)
            XCTAssertNil(ModeRespondingNodeCounter.count(rootTag: lean.tag, liveGroups: [lean]))
            XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: full.tag, liveGroups: [full]), size - 5)
            let changed = live(full.tag, size, missing: [2,3,4,5,6,size-1])
            XCTAssertEqual(changed.items.prefix(10), full.items.prefix(10))
            XCTAssertNotEqual(changed, full)
            XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: full.tag, liveGroups: [changed]), size - 6)
            let visible = GroupPresentationSettings().displayedGroups([full])
            XCTAssertEqual(visible.first?.items.filter { $0.tag == "p\(size-1)" }.count, 1)
        }
    }

    func testB124ManualUsesTailAndZeroMillisecondEvidence() {
        var pool = live("Ручной выбор", 160, missing: Set(1..<159))
        pool.selected = "p0"
        pool.items[159] = OutboundGroupItem(tag: "p159", type: "vless",
                                          urlTestTime: Date(timeIntervalSince1970: 12), urlTestDelay: 0)
        let manual = OutboundGroup(tag: pool.tag, type: "selector", selected: "p0", selectable: true,
                                   isExpand: true, items: pool.items)
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: pool.tag, liveGroups: [manual]), 2)
        XCTAssertEqual(LXNextNodeSelection.nextHealthyTag(in: manual), "p159")
        pool.items = Array(pool.items.prefix(10))
        XCTAssertNil(LXNextNodeSelection.nextHealthyTag(in: pool))
        XCTAssertFalse(pool.items[1].hasURLTestResult)
    }

    func testB124DashboardCountsLogicalPairsOnceAndOmitsHiddenHops() {
        func item(_ tag: String, _ type: String) -> OutboundGroupItem {
            OutboundGroupItem(tag: tag, type: type, urlTestTime: Date(timeIntervalSince1970: 10), urlTestDelay: 9)
        }
        let pair = OutboundGroup(tag: "country", type: "urltest", selected: "country #2", selectable: false,
                                 isExpand: true, items: [item("country #1","vless"), item("country #2","vless")])
        var base = live("Авто · Базовая", 40)
        base.items += [item("country","urltest"), item("hop","chain-hop")]
        base.itemsTotal = 42
        let root = OutboundGroup(tag: "Стратегия", type: "selector", selected: base.tag,
                                 selectable: true, isExpand: false, items: [item(base.tag,"urltest"), item(pair.tag,"urltest")])
        let graph = [root, base, pair]
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: root.tag, liveGroups: graph), 36)
        XCTAssertEqual(ModeRespondingNodeCounter.count(rootTag: base.tag, liveGroups: graph), 36)
    }
}
