#if os(iOS)
import Foundation
import Libbox
import Library
import XCTest
@testable import ApplicationLibrary

@MainActor
final class LocalGeneratorEngineTests: XCTestCase {
    private let offlineNodes = """
    [
      {"type":"vless","tag":"Gemini Base","server":"base.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"base.example.net"}},
      {"type":"vless","tag":"Gemini Second","server":"second.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"second.example.net"}},
      {"type":"vless","tag":"Белый список exit","server":"white.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"white.example.net"}},
      {"type":"vless","tag":"Россия transport","server":"ru.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"ru.example.net"}},
      {"type":"vless","tag":"Россия transport 2","server":"ru2.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"ru2.example.net"}}
    ]
    """
    private let env = [
        "EXCLUDED_NODE_NAME_PARTS": "Россия",
        "WHITELIST_NODE_NAME_PARTS": "белый",
        "RUSSIA_CHAIN_NODE_NAME_PARTS": "Россия",
        "GEMINI_NODES": "Gemini",
        "CORP_DNS_DYNAMIC": "true",
    ]

    func testGeneratedProfileOwnershipProtectsOtherProfiles() {
        let path = "configs/config_local_12345678-1234-1234-1234-123456789ABC.json"
        XCTAssertTrue(LocalGeneratorView.isGeneratorOwnedProfile(Profile(id: 42, name: "VPN", type: .local, path: path)))
        XCTAssertFalse(LocalGeneratorView.isGeneratorOwnedProfile(Profile(id: 42, name: "VPN", type: .remote, path: path)))
        XCTAssertFalse(LocalGeneratorView.isGeneratorOwnedProfile(Profile(id: 42, name: "VPN", type: .icloud, path: path)))
        XCTAssertFalse(LocalGeneratorView.isGeneratorOwnedProfile(Profile(id: 42, name: "VPN", type: .local, path: "configs/import.json")))
        XCTAssertFalse(LocalGeneratorView.isGeneratorOwnedProfile(Profile(id: 42, name: "VPN", type: .local, path: "configs/config_local_../unsafe.json")))
        XCTAssertFalse(LocalGeneratorView.isGeneratorOwnedProfile(Profile(name: "VPN", type: .local, path: path)))
    }

    func testDashboardRefreshOnlyRecognisesRemoteAndGeneratorOwnedProfiles() {
        let path = "configs/config_local_12345678-1234-1234-1234-123456789ABC.json"
        XCTAssertTrue(ProfileCard.canRefresh(Profile(id: 42, name: "VPN", type: .local, path: path)))
        XCTAssertTrue(ProfileCard.canRefresh(Profile(id: 42, name: "VPN", type: .remote, path: "configs/remote.json")))
        XCTAssertFalse(ProfileCard.canRefresh(Profile(id: 42, name: "VPN", type: .local, path: "configs/import.json")))
        XCTAssertFalse(ProfileCard.canRefresh(Profile(id: 42, name: "VPN", type: .icloud, path: path)))
    }

    func testRefreshRecipeUsesPinnedSourceAndGenerationParameters() throws {
        var settings = CS01Settings()
        settings.subscriptionURL = "https://active.example.invalid"
        let other = CS01SourceDescriptor(id: UUID(), url: "https://bound.example.invalid", pasted: "", fetch: ["SUBSCRIPTION_CLIENT":"legacy"])
        settings.otherSources = [other]
        let recipe = LocalGeneratorView.RefreshRecipe(sourceID: other.id, query: ["white":"false"], variables: ["SUBSCRIPTION_CLIENT":"happ", "GEMINI_NODES":"Gemini"])
        XCTAssertEqual(try recipe.source(in: settings), other)
        XCTAssertEqual(recipe.environment(for: other), ["SUBSCRIPTION_CLIENT":"legacy","GEMINI_NODES":"Gemini"])
        XCTAssertEqual(recipe.query["white"], "false")
        // B83 recipes without the optional stamp decode losslessly; never
        // claim their profile is current until an actual application succeeds.
        let legacy = try JSONSerialization.data(withJSONObject: [
            "sourceID":other.id.uuidString, "query":["white":"false"],
            "variables":["GEMINI_NODES":"Gemini"]
        ])
        var decoded = try JSONDecoder().decode(LocalGeneratorView.RefreshRecipe.self, from: legacy)
        XCTAssertNil(decoded.appliedSignature)
        let emptyPolicy = CS01Policy()
        let raw = "accepted snapshot"
        let effective = decoded.environment(for: other)
        let signature = try CS01GraphEvidence.applicationSignature(raw: raw, env: effective, query: decoded.query, policy: emptyPolicy, compilerDigest: "test")
        XCTAssertTrue(decoded.needsApply(signature))
        decoded.appliedSignature = signature
        let restored = try JSONDecoder().decode(LocalGeneratorView.RefreshRecipe.self, from: JSONEncoder().encode(decoded))
        XCTAssertFalse(restored.needsApply(signature))
        var changed = emptyPolicy
        changed.criteria["gemini"] = [CS01Rule(value:"manual Gemini")]
        XCTAssertTrue(restored.needsApply(try CS01GraphEvidence.applicationSignature(raw: raw, env: effective, query: restored.query, policy: changed, compilerDigest: "test")))
        XCTAssertTrue(restored.needsApply(try CS01GraphEvidence.applicationSignature(raw: "new snapshot", env: effective, query: restored.query, policy: emptyPolicy, compilerDigest: "test")))
        XCTAssertTrue(restored.needsApply(try CS01GraphEvidence.applicationSignature(raw: raw, env: effective, query: ["white":"true"], policy: emptyPolicy, compilerDigest: "test")))
        XCTAssertTrue(restored.needsApply(try CS01GraphEvidence.applicationSignature(raw: raw, env: effective, query: restored.query, policy: emptyPolicy, compilerDigest: "test-new")))
        settings.otherSources = []
        XCTAssertThrowsError(try recipe.source(in: settings))
        XCTAssertEqual(try LocalGeneratorView.RefreshRecipe.canonicalJSON("{\"b\":2,\"a\":1}"), try LocalGeneratorView.RefreshRecipe.canonicalJSON("{\"a\":1,\"b\":2}"))
    }

    func testEnvironmentParserStillAcceptsEqualsInTokens() throws {
        let values = try LocalGeneratorEngine.parseVariables(
            "SUB_URL=https://example.invalid/sub?key=abcdef==\n# comment\nGEMINI_NODES=Gemini"
        )
        XCTAssertEqual(values["SUB_URL"], "https://example.invalid/sub?key=abcdef==")
        XCTAssertEqual(values["GEMINI_NODES"], "Gemini")
        XCTAssertThrowsError(try LocalGeneratorEngine.parseVariables("BAD KEY=value"))
        XCTAssertThrowsError(try LocalGeneratorEngine.parseVariables("TEST=1\nTEST=2"))
    }

    func testStreamingLimit() throws {
        var data = Data()
        for byte in [UInt8(1), 2, 3] {
            try LocalGeneratorEngine.appendLimitedSubscriptionByte(byte, to: &data, limit: 3)
        }
        XCTAssertThrowsError(try LocalGeneratorEngine.appendLimitedSubscriptionByte(4, to: &data, limit: 3))
        XCTAssertEqual(data, Data([1, 2, 3]))
    }

    func testCurrentBundledCompiler() throws {
        let script = try LocalGeneratorBundle.javascript()
        XCTAssertTrue(script.contains("2.0.0-alpha.65"))
        XCTAssertTrue(script.contains("__localYcGenerator"))
        XCTAssertFalse(script.contains("storage.yandexcloud.net"))
        XCTAssertFalse(script.contains("process.env.PERSONAL_TOKEN"))
        XCTAssertFalse(script.contains("async function getProfile"))
        XCTAssertEqual(script, try LocalGeneratorBundle.javascript())
    }

    func testSourceHeaderParityAndNoInventedHWID() {
        let defaults = LocalGeneratorEngine.sourceHeaders("happ", variables: [:])
        XCTAssertEqual(defaults["User-Agent"], "Happ/6.4.0")
        XCTAssertEqual(defaults["X-Device-Os"], "iOS")
        XCTAssertEqual(defaults["X-Device-Locale"], "ru")
        XCTAssertNil(defaults["X-Hwid"])
        let supplied = LocalGeneratorEngine.sourceHeaders("happ", variables: [
            "SUBSCRIPTION_HAPP_HWID": "synthetic-id",
            "SUBSCRIPTION_HAPP_USER_AGENT": "Custom/1",
            "SUBSCRIPTION_HAPP_DEVICE_MODEL": "bad\nheader",
        ])
        XCTAssertEqual(supplied["X-Hwid"], "synthetic-id")
        XCTAssertEqual(supplied["User-Agent"], "Custom/1")
        XCTAssertNil(supplied["X-Device-Model"])
        let legacy = LocalGeneratorEngine.sourceHeaders("legacy", variables: ["SUBSCRIPTION_HAPP_HWID": "synthetic-id"])
        XCTAssertEqual(legacy["User-Agent"], "sing-box-LX")
        XCTAssertNil(legacy["X-Hwid"])
    }

    func testOfflineDefaultAndCombinedIOSProfile() async throws {
        let engine = LocalGeneratorEngine()
        let plain = try await engine.generate(variables: env, subscription: offlineNodes, query: [:])
        let json = try XCTUnwrap(plain.json)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let route = try XCTUnwrap(root["route"] as? [String: Any])
        XCTAssertEqual(route["final"] as? String, "Стратегия")
        XCTAssertNil(root["endpoints"])
        let direct = try await engine.generate(variables: env, subscription: offlineNodes, query: ["tail":"true"])
        let directRoot = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(direct.json).utf8)) as? [String: Any])
        let directEndpoints = try XCTUnwrap(directRoot["endpoints"] as? [[String: Any]])
        XCTAssertNil(directEndpoints.first?["detour"])
        let combined = try await engine.generate(variables: env, subscription: offlineNodes, query: [
            "white":"false", "gmode":"true", "gemini_dns":"true", "ruchain":"true",
            "corp":"true", "corp_demo":"true", "tail":"true", "tail_vpn":"true", "localdev":"true",
            "ip_race":"true", "sniff_guard":"true", "int":"true", "tol":"300",
        ])
        let combinedJSON = try XCTUnwrap(combined.json)
        let full = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(combinedJSON.utf8)) as? [String: Any])
        let endpoints = try XCTUnwrap(full["endpoints"] as? [[String: Any]])
        XCTAssertEqual(endpoints.compactMap { $0["tag"] as? String }, ["corporate-vpn", "cd-vpn", "tailscale"])
        XCTAssertEqual(endpoints.last?["detour"] as? String, "Стратегия")
        let outbounds = try XCTUnwrap(full["outbounds"] as? [[String: Any]])
        XCTAssertTrue(outbounds.contains { ($0["tag"] as? String) == "Gemini" })
        XCTAssertTrue(outbounds.contains { ($0["tag"] as? String) == "Ru 🔗 Авто" })
        let inbounds = try XCTUnwrap(full["inbounds"] as? [[String: Any]])
        XCTAssertEqual(inbounds.first?["loopback_address"] as? [String], ["10.7.0.1"])
        XCTAssertEqual(combined.sourceNodeCount, 5)
        var error: NSError?
        LibboxCheckConfig(combinedJSON, &error)
        XCTAssertNil(error, "The current bundled Libbox must accept the local output")
    }

    func testBase64URIAndValidation() async throws {
        let links = [
            "vless://11111111-1111-4111-8111-111111111111@base.example.net:443?security=tls&sni=base.example.net#Base",
            "vless://11111111-1111-4111-8111-111111111111@white.example.net:443?security=tls&sni=white.example.net#White",
        ].joined(separator: "\n")
        let engine = LocalGeneratorEngine()
        let plain = try await engine.generate(variables: [:], subscription: links, query: [:])
        let base64 = try await engine.generate(variables: [:], subscription: Data(links.utf8).base64EncodedString(), query: [:])
        XCTAssertEqual(plain.json, base64.json)
        for query in [
            ["localdev":"true","platform":"windows"], ["gemini_dns":"true"],
            ["tol":"0"], ["white":"yes"], ["core":"upstream"], ["unknown":"true"],
            ["tail_vpn":"true"], ["tail":"true","tail_vpn":"yes"], ["lx40":"yes"], ["lx40":"true"], ["lx40":"false"],
        ] {
            do {
                _ = try await engine.generate(variables: env, subscription: offlineNodes, query: query)
                XCTFail("Invalid query was accepted")
            } catch let error as LocalGeneratorEngine.GeneratorError {
                if case .generation = error {} else { XCTFail("Unexpected error: \(error)") }
            }
        }
    }
}
#endif
