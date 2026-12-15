#if os(iOS)
import Foundation
import XCTest
import SwiftUI
import UIKit
@testable import ApplicationLibrary

final class ConfigStudioTests: XCTestCase {
    private let fixture = """
    {
      "outbounds": [
        {"type":"vless","tag":"узел","uuid":"sensitive-uuid","server":"example.invalid"},
        {"type":"selector","tag":"Стратегия","outbounds":["узел"]},
        {"type":"chain","tag":"Gemini Chain","outbounds":["Стратегия","узел"]}
      ],
      "endpoints": [{"type":"openconnect","tag":"corporate-vpn","password":"sensitive-password"}],
      "route": {
        "final":"Стратегия",
        "rules":[{"domain_suffix":["example.org"],"action":"route","outbound":"Стратегия"}],
        "rule_set":[{"type":"remote","tag":"whitelist","url":"https://example.invalid/rule.srs?key=secretvalue"}]
      },
      "dns": {
        "servers":[{"type":"https","tag":"dns","server":"1.1.1.1"}],
        "rules":[{"action":"evaluate","server":"dns"}]
      },
      "http_clients":[{"tag":"rules-direct","detour":"direct"}],
      "future_lx_field":{"custom":true}
    }
    """

    func testReadOnlyModelPreservesEveryRootSection() throws {
        let document = try StudioDocument(content: fixture)
        XCTAssertEqual(document.array("outbounds").count, 3)
        XCTAssertEqual(document.array("endpoints").count, 1)
        let paths = Set(document.categories.map(\.path))
        XCTAssertTrue(paths.contains("groups"))
        XCTAssertTrue(paths.contains("chains"))
        XCTAssertTrue(paths.contains("nodes"))
        XCTAssertTrue(paths.contains("route.rules"))
        XCTAssertTrue(paths.contains("route.rule_set"))
        XCTAssertTrue(paths.contains("dns.servers"))
        XCTAssertTrue(paths.contains("dns.rules"))
        XCTAssertTrue(paths.contains("http_clients"))
        XCTAssertTrue(paths.contains("future_lx_field"))
        XCTAssertEqual(document.root.keys.count, 6)
        XCTAssertEqual(document.raw, fixture)
    }

    func testSanitizedJSONNeverRevealsSecretFieldsOrURLKeys() throws {
        let document = try StudioDocument(content: fixture)
        let preview = StudioDocumentFormatter.pretty(document.root)
        XCTAssertFalse(preview.contains("sensitive-uuid"))
        XCTAssertFalse(preview.contains("sensitive-password"))
        XCTAssertFalse(preview.contains("secretvalue"))
        XCTAssertFalse(StudioDocumentFormatter.pretty("password-secret", key: "password").contains("password-secret"))
        XCTAssertTrue(preview.contains("corporate-vpn"))
        XCTAssertTrue(preview.contains("Стратегия"))
        XCTAssertTrue(preview.contains("future_lx_field"))
        XCTAssertTrue(document.raw.contains("sensitive-uuid")) // read-only source intact
    }

    func testLocalVariablesRejectSecretsAndBadValues() throws {
        let existing = StudioGeneratorVariables.load()
        defer { try? StudioGeneratorVariables.save(existing) }
        XCTAssertThrowsError(try StudioGeneratorVariables.save(["CORPORATE_TOKEN": "super-secret"]))
        XCTAssertThrowsError(try StudioGeneratorVariables.save(["SUB_URL": "https://example.invalid/?key=secret"]))
        XCTAssertThrowsError(try StudioGeneratorVariables.save(["DNS_CAPACITY": "1"]))
        XCTAssertThrowsError(try StudioGeneratorVariables.save(["TEST_URL": "https://x.invalid/?token=secret"]))
        try StudioGeneratorVariables.save([
            "GEMINI_NODES": "Gemini",
            "TEST_MODE": "failover",
            "DNS_RACE": "true",
        ])
        XCTAssertEqual(StudioGeneratorVariables.load()["GEMINI_NODES"], "Gemini")
        XCTAssertTrue(StudioGeneratorVariables.lines().contains("TEST_MODE=failover"))
    }
    func testNativeFieldLabelsAndSelectorsAreHumanReadable() {
        XCTAssertEqual(StudioHumanFields.label("domain_suffix"), "Домены и поддомены")
        XCTAssertEqual(StudioHumanFields.label("ip_cidr"), "IP-адреса и подсети")
        XCTAssertEqual(StudioHumanFields.label("outbounds"), "Участники")
        XCTAssertEqual(StudioHumanFields.kind("openconnect"), "Корпоративный OpenConnect")
        XCTAssertEqual(StudioHumanFields.mode("round_robin"), "Чередование узлов")
        XCTAssertEqual(StudioHumanFields.mode("and"), "Все условия (И)")
        XCTAssertEqual(StudioHumanFields.action("hijack-dns"), "Перехватить DNS")
        XCTAssertEqual(StudioHumanFields.display("least_test", key: "mode"), "Самый быстрый доступный")
    }

    func testNativeScalarDisplayRedactsSecretsAndSeparatesBooleanFromNumeric() {
        XCTAssertEqual(StudioHumanFields.display("abcdefgh", key: "password"), "••••••")
        XCTAssertEqual(StudioHumanFields.display("client-uuid", key: "uuid"), "••••••")
        XCTAssertTrue(StudioDocumentFormatter.isSensitiveKey("private_key"))
        XCTAssertTrue(StudioDocumentFormatter.isSensitiveKey("subscription_token"))
        XCTAssertFalse(StudioDocumentFormatter.isSensitiveKey("domain_suffix"))
        XCTAssertEqual(StudioHumanFields.display(NSNumber(value: 175), key: "tolerance"), "175 мс")
        XCTAssertTrue(StudioHumanFields.isBoolean(NSNumber(value: true)))
        XCTAssertFalse(StudioHumanFields.isBoolean(NSNumber(value: 1)))
        XCTAssertEqual(StudioHumanFields.display(NSNumber(value: true), key: "enabled"), "Включено")
    }

    func testNestedObjectsRetainFieldsWithoutUserFacingJSONFallback() throws {
        let document = try StudioDocument(content: fixture)
        let dns = try XCTUnwrap(document.categories.first(where: { $0.path == "dns.rules" }))
        let rule = try XCTUnwrap(dns.items.first)
        let options = try XCTUnwrap(rule.raw as? [String: Any])
        XCTAssertEqual(options["action"] as? String, "evaluate")
        XCTAssertEqual(options["server"] as? String, "dns")
        XCTAssertEqual(dns.items.count, 1)
        let nested = StudioDocumentFormatter.sanitized(document.root)
        XCTAssertNotNil(nested as? [String: Any])
    }

    func testDestinationProjectionPreservesRuleOrderAndNestedReferences() throws {
        let rules: [[String: Any]] = [
            ["action": "sniff"],
            ["rule_set": "Apple", "outbound": "VPN"],
            ["type": "logical", "mode": "and", "rules": [["rule_set": ["Gemini", "Google"]], ["rule_set": "Gemini"]], "outbound": "Gemini Chain"],
            ["rule_set": ["Apple"], "outbound": "VPN"],
            ["rule_set": "Telegram", "outbound": "VPN"],
            ["rule_set": "Apple", "outbound": "direct"]
        ]
        let groups = StudioDestinationProjection.groups(rules)
        XCTAssertEqual(groups.map(\.indices), [[0], [1, 3], [2], [4], [5]])
        XCTAssertEqual(groups[2].ruleSets, ["Gemini", "Google"])
        XCTAssertEqual(groups[2].target, "Gemini Chain")
        XCTAssertEqual(groups.flatMap(\.indices).sorted(), Array(rules.indices))
        XCTAssertEqual(groups[1].title, "Apple")
        XCTAssertNotEqual(groups[1].id, groups[4].id)
    }

    func testGraphSchemaOffersTypedConditionsAndUnassignedTemplates() throws {
        let fields = Dictionary(uniqueKeysWithValues: StudioGraphSchema.fields(scope: "route.rules").map { ($0.key, $0.kind) })
        XCTAssertEqual(fields["domain"], "array")
        XCTAssertEqual(fields["ip_cidr"], "array")
        XCTAssertEqual(fields["port"], "array")
        XCTAssertEqual(StudioGraphSchema.elementKind(scope: "route.rules.port"), "number")
        XCTAssertEqual(fields["invert"], "boolean")
        XCTAssertEqual(StudioGraphSchema.templates(scope: "route.rules")[0].1["outbound"] as? String, "")
        XCTAssertEqual(StudioGraphSchema.templates(scope: "dns.rules")[0].1["server"] as? String, "")
        XCTAssertEqual(StudioGraphSchema.templates(scope: "route.rule_set")[0].1["format"] as? String, "binary")
        XCTAssertTrue(StudioGraphSchema.choices(field: "action", scope: "route.rules").contains("hijack-dns"))
        XCTAssertFalse(StudioGraphSchema.choices(field: "action", scope: "dns.rules").contains("hijack-dns"))
    }

    func testDestinationServiceProjectionIncludesLiteralAndSRSRulesAndLinkedDNS() throws {
        let route: [[String: Any]] = [
            ["domain_suffix": ["apple.com"], "outbound": "VPN"],
            ["rule_set": ["apple-domains"], "outbound": "VPN"],
            ["domain": ["gemini.google.com"], "outbound": "VPN"],
            ["domain": ["not-apple.com"], "outbound": "VPN"]
        ]
        let groups = StudioDestinationProjection.groups(route)
        XCTAssertEqual(groups.map(\.indices), [[0, 1], [2], [3]])
        XCTAssertEqual(groups.map(\.title), ["Apple", "Gemini", "VPN"])
        XCTAssertEqual(groups[0].ruleSets, ["apple-domains"])
        let dns: [[String: Any]] = [
            ["rule_set": "apple-domains", "server": "dns-1"],
            ["domain_suffix": ["telegram.org"], "server": "dns-2"],
            ["domain": ["icloud.com"], "server": "dns-3"]
        ]
        XCTAssertEqual(StudioDestinationProjection.linkedDNSIndices(groups[0], rules: dns), [0, 2])
        XCTAssertNil(StudioDestinationProjection.serviceTitle(["domain": ["not-apple.com"]]))
        XCTAssertTrue(StudioGraphSchema.fields(scope: "outbounds").contains { $0.key == "jitter_weight" && $0.kind == "number" })
    }
    func testB113RuleSetTypeMenuAndVariantSwitch() throws {
        XCTAssertEqual(StudioGraphSchema.choices(field:"type",scope:"route.rule_set"),["inline","local","remote"])
        let old: [String:Any] = ["tag":"Apple","type":"local","path":"/tmp/apple.srs","format":"binary","future_option":true]
        let next = StudioGraphSchema.ruleSetChangingType(old,to:"remote")
        XCTAssertEqual(next["tag"] as? String,"Apple")
        XCTAssertEqual(next["url"] as? String,"")
        XCTAssertEqual(next["format"] as? String,"binary")
        XCTAssertNil(next["path"])
        XCTAssertEqual(next["future_option"] as? Bool,true)
        XCTAssertEqual(Array(StudioGraphSchema.orderedKeys(next).prefix(3)),["tag","type","format"])
    }
    @MainActor
    func testB113NativeFormVisualEvidence() async throws {
        let root = try StudioGraphValue(json:fixture)
        let srs = try StudioGraphValue(["tag":"Apple","type":"remote","format":"binary","url":"https://example.invalid/apple.srs","update_interval":"24h"])
        let hijack = try StudioGraphValue(["action":"hijack-dns","type":"logical","mode":"or","rules":[["protocol":"dns"],["port":53]]])
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let prior = scene?.windows.first(where: { $0.isKeyWindow })
        let window = scene.map { UIWindow(windowScene:$0) } ?? UIWindow(frame:CGRect(x:0,y:0,width:393,height:852))
        window.frame = CGRect(x:0,y:0,width:393,height:852)
        defer { window.isHidden=true; prior?.makeKey() }
        let screens: [(String,AnyView)] = [
            ("B113-root",AnyView(StudioEffectiveGraphEditor(title:"Настройки · xv.",value:root) { _ in })),
            ("B113-SRS-inline",AnyView(StudioGraphValueEditor(title:"Apple",field:"rule_set",scope:"route.rule_set",value:srs))),
            ("B113-DNS-hijack-inline",AnyView(StudioGraphValueEditor(title:"Перехват DNS",field:"rules",scope:"route.rules",value:hijack)))
        ]
        for (name,view) in screens {
            let host = UIHostingController(rootView:NavigationView { view }.navigationViewStyle(.stack))
            window.rootViewController=host
            window.makeKeyAndVisible()
            host.view.setNeedsLayout(); host.view.layoutIfNeeded()
            try await Task.sleep(nanoseconds:200_000_000)
            let bounds = host.view.bounds
            XCTAssertGreaterThan(bounds.width,0)
            XCTAssertGreaterThan(bounds.height,0)
            let rendered = UIGraphicsImageRenderer(bounds:bounds).image { context in
                host.view.layer.render(in:context.cgContext)
            }
            let attachment = XCTAttachment(image:rendered)
            attachment.name=name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
#endif
