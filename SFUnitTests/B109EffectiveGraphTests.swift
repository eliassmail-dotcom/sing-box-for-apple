#if os(iOS)
import Foundation
import Library
import XCTest
@testable import ApplicationLibrary

final class B109EffectiveGraphTests: XCTestCase {
    private let baseline = """
    {"route":{"rule_set":[{"tag":"apple-domains","type":"remote","format":"binary","url":"https://example.org/apple.srs","future":{"flag":true}},{"tag":"telegram-ip","type":"remote","url":"https://example.org/telegram.srs"}],"rules":[{"rule_set":["apple-domains"],"action":"route","outbound":"direct"},{"ip_cidr":["10.0.0.0/8"],"port":[443],"action":"route","outbound":"vpn"}],"final":"vpn"},"dns":{"servers":[{"tag":"proxy","type":"https","server":"1.1.1.1"}]},"outbounds":[{"tag":"vpn","type":"selector","outbounds":["A","B"]},{"tag":"A","type":"vless","server":"a.example"},{"tag":"B","type":"vless","server":"b.example"}],"future":{"integer":17,"enabled":false}}
    """
    private func equivalent(_ a:String,_ b:String) throws { XCTAssertTrue(try LXEffectiveGraph.edits(from:a,to:b).isEmpty) }

    func testB110RuleCardShowsConditionsAndMasksSecrets() throws {
        let rule: [String:Any] = ["action":"route","outbound":"direct","domain":["example.org","example.net"],"ip_cidr":["192.0.2.0/24"],"port":[443,8443]]
        let detail = StudioGraphValue.detail(rule)
        for expected in ["example.org","example.net","192.0.2.0/24","443","8443","direct"] {
            XCTAssertTrue(detail.contains(expected),expected)
        }
        XCTAssertEqual(StudioGraphValue.conditionPreview(["sensitive"],key:"token"),"••••••")
        XCTAssertFalse(StudioGraphValue.inlineStringField("private_key"))
        XCTAssertTrue(StudioGraphValue.inlineStringField("domain"))
    }

    func testOpeningAndSavingDoesNotChangeBytes() throws {
        let value=try StudioGraphValue(json:baseline)
        let edits=try LXEffectiveGraph.edits(from:baseline,to:value.json)
        XCTAssertTrue(edits.isEmpty)
        XCTAssertEqual(try LXEffectiveGraph.apply(baseline,edits:edits),baseline)
    }

    func testExistingRuleSetURLIsReplacedWithoutDuplicateOrLoss() throws {
        let draft=baseline.replacingOccurrences(of:"apple.srs",with:"apple-new.srs")
        let edits=try LXEffectiveGraph.edits(from:baseline,to:draft)
        XCTAssertEqual(edits.count,1)
        XCTAssertEqual(edits.first?.path.last?.key,"url")
        try equivalent(LXEffectiveGraph.apply(baseline,edits:edits),draft)
        let refreshed=baseline.replacingOccurrences(of:"a.example",with:"fresh.example")
        let merged=try LXEffectiveGraph.apply(refreshed,edits:edits)
        XCTAssertTrue(merged.contains("fresh.example"))
        XCTAssertTrue(merged.contains("apple-new.srs"))
        XCTAssertTrue(merged.contains("future"))
    }

    func testRuleOrderAndConditionsPreserved() throws {
        let draft=baseline.replacingOccurrences(of:"10.0.0.0/8",with:"192.168.0.0/16").replacingOccurrences(of:"[443]",with:"[443,8443]")
        try equivalent(LXEffectiveGraph.apply(baseline,edits:LXEffectiveGraph.edits(from:baseline,to:draft)),draft)
    }

    func testConcurrentRuleSetEditFailsClosed() throws {
        let draft=baseline.replacingOccurrences(of:"apple.srs",with:"apple-new.srs")
        let changed=baseline.replacingOccurrences(of:"apple.srs",with:"apple-upstream.srs")
        XCTAssertThrowsError(try LXEffectiveGraph.apply(changed,edits:LXEffectiveGraph.edits(from:baseline,to:draft)))
    }

    func testMembershipEditsRebaseOverSubscriptionRefresh() throws {
        let draft=baseline.replacingOccurrences(of:"[\"A\",\"B\"]",with:"[\"B\"]")
        let refreshed=baseline.replacingOccurrences(of:"[\"A\",\"B\"]",with:"[\"A\",\"B\",\"C\"]")
        let merged=try LXEffectiveGraph.apply(refreshed,edits:LXEffectiveGraph.edits(from:baseline,to:draft))
        let root=try XCTUnwrap(try LXEffectiveGraph.decode(merged) as? [String:Any])
        let outputs=try XCTUnwrap(root["outbounds"] as? [[String:Any]])
        XCTAssertEqual(outputs.first?["outbounds"] as? [String],["B","C"])
    }

    func testLeafIdentityChangeConflictsAndNewFieldsPreserved() throws {
        let draft=baseline.replacingOccurrences(of:"a.example",with:"custom.example")
        let fresh=baseline.replacingOccurrences(of:"a.example",with:"other.example")
        XCTAssertThrowsError(try LXEffectiveGraph.apply(fresh,edits:LXEffectiveGraph.edits(from:baseline,to:draft)))
        let source="{\"route\":{\"rule_set\":[]},\"future\":null}"
        let changed="{\"route\":{\"rule_set\":[{\"tag\":\"new\",\"type\":\"inline\",\"rules\":[{\"domain\":[\"example.org\"]}]}]},\"future\":null}"
        try equivalent(LXEffectiveGraph.apply(source,edits:LXEffectiveGraph.edits(from:source,to:changed)),changed)
    }
}
#endif
