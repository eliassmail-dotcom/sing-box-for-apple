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

    func testCompactRouteProjectionSplitsOnlyPureRuleSet() throws {
        let rule: [String:Any] = ["rule_set":["telegram-domains","youtube-domains"],"action":"route","outbound":"proxy"]
        let original: [Any] = [["action":"sniff"],rule,["ip_is_private":true,"action":"route","outbound":"direct"]]
        let result=try LXStudioRouteProjection.retarget(original,index:1,ruleSet:"telegram-domains",target:"direct",available:["direct","proxy"],endpoints:[])
        let records=try XCTUnwrap(result as? [[String:Any]])
        XCTAssertEqual(records.count,4)
        XCTAssertEqual(records[1]["rule_set"] as? [String],["telegram-domains"])
        XCTAssertEqual(records[1]["outbound"] as? String,"direct")
        XCTAssertEqual(records[2]["rule_set"] as? [String],["youtube-domains"])
        XCTAssertEqual(records[2]["outbound"] as? String,"proxy")
        XCTAssertThrowsError(try LXStudioRouteProjection.retarget(original,index:0,ruleSet:nil,target:"direct",available:["direct"],endpoints:[]))
        XCTAssertThrowsError(try LXStudioRouteProjection.retarget(original,index:2,ruleSet:nil,target:"proxy",available:["proxy"],endpoints:[]))
    }
    func testIndependentRuleChangeRebasesAndAmbiguityConflicts() throws {
        let old: [[String:Any]] = [["rule_set":["apple-domains"],"action":"route","outbound":"direct"],["rule_set":["youtube-domains"],"action":"route","outbound":"proxy"]]
        var desired=old
        desired[0]["outbound"]="proxy"
        let base=try LXEffectiveGraph.encode(["route":["rules":old]])
        let target=try LXEffectiveGraph.encode(["route":["rules":desired]])
        let edits=try LXEffectiveGraph.edits(from:base,to:target)
        var refreshed=old; refreshed[1]["outbound"]="direct"
        let result=try LXEffectiveGraph.apply(LXEffectiveGraph.encode(["route":["rules":refreshed]]),edits:edits)
        refreshed[0]["outbound"]="proxy"
        try equivalent(result,LXEffectiveGraph.encode(["route":["rules":refreshed]]))
        let duplicate=try LXEffectiveGraph.encode(["route":["rules":old+[old[0]]]])
        XCTAssertThrowsError(try LXEffectiveGraph.apply(duplicate,edits:edits))
    }
    func testOrdinaryRulesAfterSystemBoundaryAndLogicalCRUD() throws {
        let system:[[String:Any]] = [["action":"sniff"],["action":"hijack-dns"],["clash_mode":"Global","action":"route","outbound":"proxy"],["ip_is_private":true,"action":"route","outbound":"direct"]]
        let user:[String:Any] = ["type":"logical","mode":"and","rules":[["domain_suffix":["example.org"]],["port":[443],"invert":true]],"action":"route","outbound":"proxy"]
        let normal:[String:Any] = ["domain":["example.net"],"action":"reject"]
        let all:[Any]=system+[user,normal]
        XCTAssertEqual(LXStudioRouteProjection.systemBoundary(all),3)
        XCTAssertTrue(LXStudioRouteProjection.isProtected(all,index:3,endpoints:[]))
        XCTAssertFalse(LXStudioRouteProjection.isProtected(all,index:4,endpoints:[]))
        XCTAssertFalse(LXStudioRouteProjection.isProtected(all,index:5,endpoints:[]))
        try LXStudioRouteProjection.validateOrdinaryRule(user,available:["proxy"],endpoints:[])
        try LXStudioRouteProjection.validateOrdinaryRule(normal,available:["proxy"],endpoints:[])
        XCTAssertThrowsError(try LXStudioRouteProjection.validateOrdinaryRule(["action":"route","outbound":"proxy"],available:["proxy"],endpoints:[]))
        XCTAssertThrowsError(try LXStudioRouteProjection.move(all,index:4,direction:-1,endpoints:[]))
        let moved=try LXStudioRouteProjection.move(all,index:4,direction:1,endpoints:[])
        XCTAssertEqual(try LXEffectiveGraph.encode(moved),try LXEffectiveGraph.encode(system+[normal,user]))
    }
    func testRuleInsertDeleteRebaseAgainstUnrelatedSourceChanges() throws {
        let a:[String:Any]=["rule_set":["apple-domains"],"action":"route","outbound":"direct"]
        let b:[String:Any]=["rule_set":["youtube-domains"],"action":"route","outbound":"proxy"]
        let c:[String:Any]=["rule_set":["ru-domains"],"action":"route","outbound":"direct"]
        let user:[String:Any]=["domain":["user.example.org"],"action":"reject"]
        let fresh:[String:Any]=["domain":["fresh.example.org"],"action":"route","outbound":"direct"]
        func json(_ rules:[[String:Any]]) throws -> String {try LXEffectiveGraph.encode(["route":["rules":rules]])}
        let original=try json([a,b,c])
        let inserted=try LXEffectiveGraph.edits(from:original,to:json([a,user,b,c]))
        let removed=try LXEffectiveGraph.edits(from:original,to:json([a,c]))
        try equivalent(LXEffectiveGraph.apply(json([a,b,c,fresh]),edits:inserted),json([a,user,b,c,fresh]))
        try equivalent(LXEffectiveGraph.apply(json([fresh,a,b,c]),edits:removed),json([fresh,a,c]))
        XCTAssertThrowsError(try LXEffectiveGraph.apply(json([a,fresh,b,c]),edits:inserted))
        XCTAssertThrowsError(try LXEffectiveGraph.apply(json([a,b,c,b]),edits:removed))
    }
    func testExactDNSCascadePriorityAndExternalDependencyProtection() throws {
        let scope:[String:Any]=["rule_set":["apple-domains"]]
        let a:[String:Any]=scope.merging(["action":"evaluate","server":"A","tag":"dns-eval-apple","timeout":"3s"]){_,n in n}
        let ok:[String:Any]=scope.merging(["action":"respond","match_response":"dns-eval-apple","response_rcode":"NOERROR"]){_,n in n}
        let nx:[String:Any]=scope.merging(["action":"respond","match_response":"dns-eval-apple","response_rcode":"NXDOMAIN"]){_,n in n}
        let final:[String:Any]=scope.merging(["action":"route","server":"B","timeout":"3s"]){_,n in n}
        let rules:[Any]=[a,ok,nx,final]
        XCTAssertEqual(LXStudioDNSProjection.cascades(rules).first?.servers,["A","B"])
        XCTAssertEqual(LXStudioDNSProjection.linked(scope.merging(["action":"route","outbound":"direct"]){_,n in n},rules:rules).count,1)
        let result=try LXStudioDNSProjection.replace(rules,id:"dns-eval-apple",servers:["B","A","C"],timeout:"2s",available:["A","B","C"])
        XCTAssertEqual(result.count,7)
        XCTAssertEqual(LXStudioDNSProjection.cascades(result).first?.servers,["B","A","C"])
        XCTAssertEqual(LXStudioDNSProjection.cascades(result).first?.timeout,"2s")
        var taggedFinal=final;taggedFinal["tag"]="preserve-me"
        XCTAssertTrue(LXStudioDNSProjection.cascades([a,ok,nx,taggedFinal]).isEmpty)
        let foreign:[Any]=rules+[["action":"respond","match_response":"dns-eval-apple"]]
        XCTAssertThrowsError(try LXStudioDNSProjection.replace(foreign,id:"dns-eval-apple",servers:["A","C"],timeout:"3s",available:["A","B","C"]))
    }
}
#endif
