import XCTest
import Library
@testable import ApplicationLibrary

// gru: unit tests for the mode ↔ selector-tag correspondence (Dashboard TZ
// 14.11.2026, stage 4). Fixtures mirror the actual v1.4.46 generator output
// per profile variant.

final class StrategyModeCatalogTests: XCTestCase {
    // Corporate / CD / Personal: production names (pre-rename).
    private let corporateStrategy = ["Пулы", "Авто · Базовая", "Авто · Полная", "Авто · Только белые", "Ручной выбор"]
    private let corporateGemini = ["Gemini • Авто", "Gemini • Выбор", "Gemini • Chain • A", "Gemini • Chain • M", "Gemini • Super • A"]

    // After the v1.4.46-lx rename deploys.
    private let renamedStrategy = ["Пулы", "Авто · Базовая", "Авто · Полная", "Авто · Белые", "Ручной выбор"]

    // Guest: single «Авто» (rename of the Базовая clone), no Super-A.
    private let guestStrategy = ["Пулы", "Авто", "Ручной выбор"]
    private let guestGemini = ["Gemini • Авто", "Gemini • Выбор", "Gemini • Chain • A", "Gemini • Chain • M"]

    // NB: whitelist group removed.
    private let nbStrategy = ["Пулы", "Авто · Базовая", "Авто · Полная", "Ручной выбор"]

    func testAllModesAvailableInCorporateProfile() {
        for mode in StrategyModeCatalog.modes where mode.title != "Авто • Умный" && mode.title != "Авто • 🔗 Цепочки" {
            XCTAssertTrue(StrategyModeCatalog.isAvailable(mode, strategyTags: corporateStrategy, geminiTags: corporateGemini), mode.title)
        }
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(StrategyModeCatalog.modes[0], strategyTags: corporateStrategy), "Авто · Базовая")
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(StrategyModeCatalog.modes[1], strategyTags: corporateStrategy), "Авто · Только белые")
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(StrategyModeCatalog.modes[2], strategyTags: corporateStrategy), "Авто · Полная")
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(StrategyModeCatalog.modes[3], strategyTags: corporateStrategy), "Ручной выбор")
        // User decision: auto modes prefer Super-A for Gemini.
        XCTAssertEqual(StrategyModeCatalog.geminiTarget(StrategyModeCatalog.modes[0], geminiTags: corporateGemini), "Gemini • Super • A")
        XCTAssertEqual(StrategyModeCatalog.geminiTarget(StrategyModeCatalog.modes[3], geminiTags: corporateGemini), "Gemini • Выбор")
    }

    func testOptionalChainStrategy() throws {
        let mode = try XCTUnwrap(StrategyModeCatalog.modes.first { $0.title == "Авто • 🔗 Цепочки" })
        XCTAssertFalse(StrategyModeCatalog.isAvailable(mode, strategyTags: corporateStrategy, geminiTags: nil))
        let withChains = corporateStrategy + ["Ru 🔗 Авто"]
        XCTAssertTrue(StrategyModeCatalog.isAvailable(mode, strategyTags: withChains, geminiTags: corporateGemini))
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(mode, strategyTags: withChains), "Ru 🔗 Авто")
        XCTAssertEqual(StrategyModeCatalog.activeMode(strategySelected: "Ru 🔗 Авто", geminiSelected: nil, strategyTags: withChains, geminiTags: nil)?.title, mode.title)
    }

    func testOptionalPriorityStrategy() {
        let mode = try! XCTUnwrap(StrategyModeCatalog.modes.first { $0.title == "Авто • Умный" })
        XCTAssertFalse(StrategyModeCatalog.isAvailable(mode, strategyTags: corporateStrategy, geminiTags: corporateGemini))
        let current = corporateStrategy + ["Авто · Умный"]
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(mode, strategyTags: current), "Авто · Умный")
        XCTAssertEqual(StrategyModeCatalog.activeMode(strategySelected: "Авто · Умный", geminiSelected: "Gemini • Super • A", strategyTags: current, geminiTags: corporateGemini)?.title, mode.title)
        let withPriority = corporateStrategy + ["Авто · База → Белые"]
        XCTAssertTrue(StrategyModeCatalog.isAvailable(mode, strategyTags: withPriority, geminiTags: corporateGemini))
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(mode, strategyTags: withPriority), "Авто · База → Белые")
        XCTAssertEqual(StrategyModeCatalog.activeMode(strategySelected: "Авто · База → Белые", geminiSelected: "Gemini • Super • A", strategyTags: withPriority, geminiTags: corporateGemini)?.title, "Авто • Умный")
    }

    func testSmartTierResolvesFlatLeafAndLegacyNestedSelection() {
        let tiers = ["base", "chains", "white"]
        let members = ["base": ["b", "nested"], "nested": ["b2", "base"],
                       "chains": ["c", "shared"], "white": ["w", "shared"]]
        XCTAssertEqual(StrategyModeCatalog.smartTier(selected: "b", tiers: tiers, members: members), "base")
        XCTAssertEqual(StrategyModeCatalog.smartTier(selected: "b2", tiers: tiers, members: members), "base")
        XCTAssertEqual(StrategyModeCatalog.smartTier(selected: "c", tiers: tiers, members: members), "chains")
        XCTAssertEqual(StrategyModeCatalog.smartTier(selected: "w", tiers: tiers, members: members), "white")
        XCTAssertEqual(StrategyModeCatalog.smartTier(selected: "shared", tiers: tiers, members: members), "chains")
        XCTAssertEqual(StrategyModeCatalog.smartTier(selected: "white", tiers: tiers, members: members), "white")
        XCTAssertNil(StrategyModeCatalog.smartTier(selected: "unknown", tiers: tiers, members: members))
        XCTAssertNil(StrategyModeCatalog.smartTier(selected: "", tiers: tiers, members: members))
    }

    func testRenamedWhiteGroupMatchesBothNames() {
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(StrategyModeCatalog.modes[1], strategyTags: renamedStrategy), "Авто · Белые")
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(StrategyModeCatalog.modes[1], strategyTags: corporateStrategy), "Авто · Только белые")
    }

    func testGuestMapsBasicToSingleAutoAndFallsBackGemini() {
        let basic = StrategyModeCatalog.modes[0]
        XCTAssertTrue(StrategyModeCatalog.isAvailable(basic, strategyTags: guestStrategy, geminiTags: guestGemini))
        XCTAssertEqual(StrategyModeCatalog.strategyTarget(basic, strategyTags: guestStrategy), "Авто")
        // Guest has no Super-A: auto modes fall back to Gemini • Авто.
        XCTAssertEqual(StrategyModeCatalog.geminiTarget(basic, geminiTags: guestGemini), "Gemini • Авто")
        for mode in [StrategyModeCatalog.modes[1], StrategyModeCatalog.modes[2]] {
            XCTAssertFalse(StrategyModeCatalog.isAvailable(mode, strategyTags: guestStrategy, geminiTags: guestGemini), mode.title)
        }
        XCTAssertTrue(StrategyModeCatalog.isAvailable(StrategyModeCatalog.modes[3], strategyTags: guestStrategy, geminiTags: guestGemini))
    }

    func testNBHasNoWhiteGroup() {
        XCTAssertFalse(StrategyModeCatalog.isAvailable(StrategyModeCatalog.modes[1], strategyTags: nbStrategy, geminiTags: corporateGemini))
        XCTAssertTrue(StrategyModeCatalog.isAvailable(StrategyModeCatalog.modes[0], strategyTags: nbStrategy, geminiTags: corporateGemini))
    }

    func testActiveModeDetection() {
        func active(_ strategy: String, _ gemini: String, strategyTags: [String] = corporateStrategy, geminiTags: [String] = corporateGemini) -> String? {
            StrategyModeCatalog.activeMode(strategySelected: strategy, geminiSelected: gemini, strategyTags: strategyTags, geminiTags: geminiTags)?.title
        }
        XCTAssertEqual(active("Авто · Базовая", "Gemini • Super • A"), "Авто • Базовая")
        XCTAssertEqual(active("Авто · Только белые", "Gemini • Super • A"), "Авто • Белые")
        XCTAssertEqual(active("Авто · Полная", "Gemini • Авто"), "Авто • Полная")
        XCTAssertEqual(active("Ручной выбор", "Gemini • Выбор"), "Ручной режим")
        // Manual Gemini selection does not change the main strategy.
        XCTAssertEqual(active("Авто · Базовая", "Gemini • Выбор"), "Авто • Базовая")
        XCTAssertNil(active("Пулы", "Gemini • Super • A"))
        // Guest: Базовая via «Авто» + Gemini fallback.
        XCTAssertEqual(active("Авто", "Gemini • Авто", strategyTags: guestStrategy, geminiTags: guestGemini), "Авто • Базовая")
        XCTAssertEqual(active("Авто", "Gemini • Chain • A", strategyTags: guestStrategy, geminiTags: guestGemini), "Авто • Базовая")
    }

    func testManualGeminiNeverClearsAnyMainMode() {
        let tags = renamedStrategy + ["Авто · Умный", "Ru 🔗 Авто"]
        for mode in StrategyModeCatalog.modes {
            guard let strategy = StrategyModeCatalog.strategyTarget(mode, strategyTags: tags) else {
                XCTFail("Missing strategy fixture: \(mode.title)")
                continue
            }
            for gemini in ["Gemini • Выбор", "Gemini • Chain • M", "Швейцария (Gemini)", "", "unknown"] {
                XCTAssertEqual(StrategyModeCatalog.activeMode(strategySelected: strategy,
                    geminiSelected: gemini, strategyTags: tags, geminiTags: corporateGemini), mode)
            }
            XCTAssertTrue(StrategyModeCatalog.isAvailable(mode, strategyTags: tags, geminiTags: ["custom Gemini"]))
            XCTAssertEqual(StrategyModeCatalog.activeMode(strategySelected: strategy,
                geminiSelected: nil, strategyTags: tags, geminiTags: nil), mode)
        }
    }

    func testNoGeminiGroupTolerated() {
        // A profile without the Gemini selector: modes resolve by Strategy alone.
        let basic = StrategyModeCatalog.modes[0]
        XCTAssertTrue(StrategyModeCatalog.isAvailable(basic, strategyTags: corporateStrategy, geminiTags: nil))
        XCTAssertNil(StrategyModeCatalog.geminiTarget(basic, geminiTags: nil))
        XCTAssertEqual(
            StrategyModeCatalog.activeMode(strategySelected: "Ручной выбор", geminiSelected: nil, strategyTags: corporateStrategy, geminiTags: nil)?.title,
            "Ручной режим"
        )
    }
    func testActiveModeManualNextNodeCyclesAmongHealthyCandidates() {
        let candidates: [(tag: String, delayMs: UInt16)] = [
            ("a", 120), ("dead", 0), ("b", 70), ("c", 85)
        ]
        XCTAssertEqual(
            StrategyNodeChange.nextHealthyManualTag(current: "a", candidates: candidates),
            "b"
        )
        XCTAssertEqual(
            StrategyNodeChange.nextHealthyManualTag(current: "b", candidates: candidates),
            "c"
        )
        XCTAssertEqual(
            StrategyNodeChange.nextHealthyManualTag(current: "c", candidates: candidates),
            "a"
        )
        XCTAssertEqual(
            StrategyNodeChange.nextHealthyManualTag(current: "dead", candidates: candidates),
            "a"
        )
    }

    func testActiveModeNoHealthyAlternativeDoesNotSelectSameNode() {
        XCTAssertNil(StrategyNodeChange.nextHealthyManualTag(
            current: "a", candidates: [("a", 100)]
        ))
        XCTAssertNil(StrategyNodeChange.nextHealthyManualTag(
            current: "a", candidates: [("a", 100), ("b", 0)]
        ))
        XCTAssertEqual(StrategyNodeChange.nextHealthyManualTag(
            current: "dead", candidates: [("a", 100), ("dead", 0)]
        ), "a")
        XCTAssertNil(StrategyNodeChange.nextHealthyManualTag(
            current: "dead", candidates: [("a", 0), ("dead", 0)]
        ))
    }

    func testControlCenterUsesSameHealthyManualCycleAsDashboard() {
        let candidates: [(tag: String, delayMs: UInt16)] = [
            ("a", 90), ("dead", 0), ("a", 90), ("b", 110), ("c", 150)
        ]
        // Duplicate leaf tags must never count as two different nodes.
        XCTAssertEqual(
            LXNextNodeSelection.nextHealthyTag(current: "a", candidates: candidates),
            "b"
        )
        XCTAssertEqual(
            LXNextNodeSelection.nextHealthyTag(current: "b", candidates: candidates),
            "c"
        )
        XCTAssertEqual(
            LXNextNodeSelection.nextHealthyTag(current: "c", candidates: candidates),
            "a"
        )
        XCTAssertNil(
            LXNextNodeSelection.nextHealthyTag(
                current: "only", candidates: [("only", 40), ("down", 0)]
            )
        )
        XCTAssertEqual(
            LXNextNodeSelection.commandTag, StrategyNodeChange.nextNodeCommand
        )
        XCTAssertEqual(LXNextNodeSelection.strategyGroupTag, "Стратегия")
    }


    func testControlCenterVerifiesActiveLeafInNestedSmartMode() {
        func makeGroup(_ tag: String, _ type: String, _ selected: String) -> OutboundGroup {
            OutboundGroup(tag: tag, type: type, selected: selected,
                          selectable: type == "selector", isExpand: false, items: [])
        }
        let base: [OutboundGroup] = [
            makeGroup("Стратегия", "selector", "Авто · База → Белые"),
            makeGroup("Авто · База → Белые", "urltest", "Авто · Базовая"),
            makeGroup("Авто · Базовая", "urltest", "server-a"),
            makeGroup("Авто · Белые", "urltest", "white-a"),
        ]
        XCTAssertEqual(LXNextNodeSelection.activeLeafTag(in: base), "server-a")
        var changed = base
        changed[2] = makeGroup("Авто · Базовая", "urltest", "server-b")
        XCTAssertEqual(LXNextNodeSelection.activeLeafTag(in: changed), "server-b")
        changed[1] = makeGroup("Авто · База → Белые", "urltest", "Авто · Белые")
        XCTAssertEqual(LXNextNodeSelection.activeLeafTag(in: changed), "white-a")
        changed[0] = makeGroup("Стратегия", "selector", "Ручной выбор")
        changed.append(makeGroup("Ручной выбор", "selector", "manual-a"))
        XCTAssertEqual(LXNextNodeSelection.activeLeafTag(in: changed), "manual-a")
    }

    func testControlCenterRejectsMissingOrCyclicStrategyGraph() {
        func group(_ tag: String, _ type: String, _ selected: String) -> OutboundGroup {
            OutboundGroup(tag: tag, type: type, selected: selected,
                          selectable: type == "selector", isExpand: false, items: [])
        }
        XCTAssertNil(LXNextNodeSelection.activeLeafTag(in: []))
        XCTAssertNil(LXNextNodeSelection.activeLeafTag(in: [
            group("Стратегия", "selector", "loop"),
            group("loop", "selector", "Стратегия"),
        ]))
        XCTAssertNil(LXNextNodeSelection.activeLeafTag(in: [
            group("Стратегия", "selector", "Авто"),
            group("Авто", "urltest", ""),
        ]))
    }


    func testB124GeneratedSmartAtPosition59AndAbsentMode() throws {
        let base = "Авто · Базовая", white = "Авто · Белые", chain = "Ru 🔗 Авто"
        let tags = (0..<55).map { "n\($0)" }
        var outbounds: [[String: Any]] = [
            ["type":"selector", "tag":"Стратегия", "outbounds":[base,white,chain] + tags],
            ["type":"urltest", "tag":base, "outbounds":Array(tags.prefix(40))],
            ["type":"urltest", "tag":white, "outbounds":Array(tags.suffix(15))],
            ["type":"urltest", "tag":chain, "outbounds":["exit"]],
            ["type":"vless", "tag":"exit", "detour":"ru"],
            ["type":"vless", "tag":"ru"]
        ]
        for tag in tags { outbounds.append(["type":"vless", "tag":tag]) }
        let source = String(decoding: try JSONSerialization.data(withJSONObject: ["outbounds":outbounds]), as: UTF8.self)
        let generated = try LXProfileOverrides.apply(source, profileID: 42, storedJSON: "")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(generated.utf8)) as? [String: Any])
        let all = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let strategy = try XCTUnwrap(all.first { ($0["tag"] as? String) == "Стратегия" })
        let members = try XCTUnwrap(strategy["outbounds"] as? [String])
        let smart = try XCTUnwrap(StrategyModeCatalog.modes.first { $0.strategyCandidates.contains("Авто · Умный") })
        XCTAssertEqual(members.count, 59)
        XCTAssertEqual(members.last, "Авто · Умный")
        XCTAssertFalse(StrategyModeCatalog.isAvailable(smart, strategyTags: Array(members.prefix(10)), geminiTags: nil))
        XCTAssertTrue(StrategyModeCatalog.isAvailable(smart, strategyTags: members, geminiTags: nil))
        XCTAssertFalse(StrategyModeCatalog.isAvailable(smart, strategyTags: Array(members.dropLast()), geminiTags: nil))
        let graph = [base: Array(tags.prefix(40)), chain: ["exit"], white: Array(tags.suffix(15))]
        for (leaf, tier) in [("n39",base), ("exit",chain), ("n54",white)] {
            XCTAssertEqual(StrategyModeCatalog.smartTier(selected: leaf, tiers: [base,chain,white], members: graph), tier)
        }
    }
}
