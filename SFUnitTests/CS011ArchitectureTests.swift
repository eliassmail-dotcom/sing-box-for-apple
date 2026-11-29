#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import Libbox
import XCTest
@testable import ApplicationLibrary

@MainActor
final class CS011ArchitectureTests: XCTestCase {
    private let raw = """
    [
      {"type":"vless","tag":"🇨🇭 Швейцария","server":"ch.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"ch.example.net"}},
      {"type":"vless","tag":"🇨🇭 Швейцария","server":"ch.example.net","server_port":8443,"uuid":"11111111-1111-4111-8111-111111111111","transport":{"type":"xhttp","path":"/test","mode":"auto"},"tls":{"enabled":true,"server_name":"ch.example.net"}},
      {"type":"vless","tag":"🇦🇹 Австрия белый","server":"at.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"at.example.net"}},
      {"type":"vless","tag":"🇷🇺 Россия","server":"ru.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"ru.example.net"}},
      {"type":"vless","tag":"🇩🇪 Германия","server":"de.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"de.example.net"}}
    ]
    """
    private let env = ["GEMINI_NODES":"Швейцария|Австрия","WHITELIST_NODE_NAME_PARTS":"белый","RUSSIA_CHAIN_NODE_NAME_PARTS":"Россия","EXCLUDED_NODE_NAME_PARTS":"Россия"]
    private let query = ["white":"false","no_xhttp":"true"]

    func testSeparatedStatesAndExplicitInspection() async throws {
        let engine = LocalGeneratorEngine()
        let preview = try await engine.execute(variables: env, subscription: raw, query: query, preview: true)
        let rows = try XCTUnwrap(preview.catalog)
        XCTAssertEqual(rows.count, 5)
        XCTAssertTrue(rows.allSatisfy { $0.included == nil && $0.effectiveJSON == nil })
        for host in ["at.example.net","ru.example.net"] {
            let row = try XCTUnwrap(rows.first { $0.server == host })
            XCTAssertTrue(row.allowed)
            XCTAssertFalse(row.eligible)
        }
        let xhttp = try XCTUnwrap(rows.first { $0.transport == "xhttp" })
        XCTAssertTrue(xhttp.allowed); XCTAssertFalse(xhttp.eligible)
        let baseline = try await engine.execute(variables: env, subscription: raw, query: query)
        let policy = CS01Policy(criteria: ["label:TLS":[CS01Rule(field:"security",match:"exact",value:"tls")]], filters: [CS01Rule(field:"port",action:"include",match:"range",value:"1-65535")])
        let filtered = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        XCTAssertEqual(baseline.json, filtered.json)
        let actual = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy, inspect: true)
        XCTAssertNil(actual.generationError)
        XCTAssertEqual(actual.catalog?.first { $0.id == xhttp.id }?.included, false)
        XCTAssertEqual(actual.catalog?.first { $0.server == "de.example.net" }?.included, true)
        XCTAssertTrue(try XCTUnwrap(actual.catalog?.first { $0.server == "de.example.net" }?.labels).contains("TLS"))
        var error: NSError?
        LibboxCheckConfig(try XCTUnwrap(filtered.json), &error)
        XCTAssertNil(error)
    }

    func testSourceUUIDMigrationAndPastedIsolation() async throws {
        let engine = LocalGeneratorEngine()
        let legacyURL = "https://example.invalid/" + UUID().uuidString
        let old = try CS01Store.legacySourceKey(url: legacyURL, pasted: "", variables: env)
        let id = UUID()
        let otherID = UUID()
        let preview = try await engine.execute(variables: env, subscription: raw, query: query, preview: true)
        let rows = try XCTUnwrap(preview.catalog)
        var prior = CS01Store()
        let t0 = Date(timeIntervalSince1970: 100)
        _ = prior.reconcile(rows, at: t0)
        let first = rows[0]
        prior.setManual(CS01Override(enabled:false,gemini:true), for: first)
        _ = prior.reconcile(Array(rows.dropFirst()), at: t0.addingTimeInterval(10))
        try prior.save(old)
        defer {
            for key in [old,id.uuidString,otherID.uuidString] {
                if let url = try? LocalGeneratorEngine.privateStorageURL("cs01-\(key).json") { try? FileManager.default.removeItem(at:url) }
                if let url = try? LocalGeneratorEngine.privateStorageURL("snapshot-\(key).json") { try? FileManager.default.removeItem(at:url) }
            }
        }
        try CS01Store.migrate(sourceID: id, url: legacyURL, pasted:"", variables:env)
        let migrated = try CS01Store.load(id.uuidString)
        XCTAssertEqual(migrated.records, prior.records)
        XCTAssertEqual(migrated.records.first { $0.sourceKey == first.id }?.firstSeenAt,t0)
        var settings = CS01Settings()
        settings.sourceID = id
        settings.subscriptionURL = legacyURL
        settings.variables = env
        let cache1 = try LocalGeneratorEngine.cacheKey(legacyURL, variables: settings.variables)
        settings.variables["SUBSCRIPTION_HAPP_USER_AGENT"] = "different"
        let cache2 = try LocalGeneratorEngine.cacheKey(legacyURL, variables: settings.variables)
        XCTAssertNotEqual(cache1,cache2)
        XCTAssertEqual(settings.sourceID,id)
        XCTAssertEqual(try CS01Store.load(settings.sourceID.uuidString).records, prior.records)
        settings.pastedSubscription = raw
        settings.newSource()
        XCTAssertNotEqual(settings.sourceID,id)
        XCTAssertTrue(settings.otherSources.contains { $0.id == id && $0.pasted == raw })
        XCTAssertFalse(CS01Store.exists(otherID.uuidString))
        let accepted = try await engine.loadPasted(raw, sourceID: otherID, variables: env, query: query, refresh: true)
        let failed = try await engine.loadPasted("not a subscription", sourceID: otherID, variables: env, query: query, refresh: true)
        XCTAssertTrue(failed.stale)
        XCTAssertEqual(failed.sourceBody,accepted.sourceBody)
        XCTAssertEqual(failed.savedAt,accepted.savedAt)
    }

    func testGraphEvidenceMatchesOnlyIdenticalInputs() async throws {
        let engine = LocalGeneratorEngine()
        let id = UUID()
        defer {
            if let path = try? LocalGeneratorEngine.privateStorageURL("graph-\(id.uuidString).json") { try? FileManager.default.removeItem(at:path) }
        }
        let policy = CS01Policy()
        let result = try await engine.execute(variables:env,subscription:raw,query:query,policy:policy)
        let graph = try XCTUnwrap(result.catalog)
        let json = try XCTUnwrap(result.json)
        let valid = try await LocalGeneratorEngine.validateGraph(json,query:query)
        XCTAssertEqual(valid,true)
        let signature = try CS01GraphEvidence.signature(raw:raw,env:env,query:query,policy:policy)
        try CS01GraphEvidence(signature:signature,generatedAt:Date(),coreValidated:valid,rows:graph).save(sourceID:id)
        let evidence = try XCTUnwrap(CS01GraphEvidence.load(sourceID:id,signature:signature))
        XCTAssertEqual(evidence.rows,graph)
        XCTAssertTrue(evidence.rows.contains { $0.included == true })
        let changed = try CS01GraphEvidence.signature(raw:raw,env:env,query:["white":"true"],policy:policy)
        XCTAssertNil(CS01GraphEvidence.load(sourceID:id,signature:changed))
        XCTAssertFalse(try String(contentsOf:LocalGeneratorEngine.privateStorageURL("graph-\(id.uuidString).json"),encoding:.utf8).contains("11111111-1111-4111-8111-111111111111"))
    }

    func testRemoveSubscriptionPreservesOtherSourcesAndSharedCache() throws {
        var settings = CS01Settings()
        let first = settings.sourceID
        let second = UUID()
        let third = UUID()
        let url = "https://example.invalid/" + UUID().uuidString
        settings.subscriptionURL = url
        settings.variables["SUBSCRIPTION_HAPP_USER_AGENT"] = "Fixture"
        let fetch = settings.active.fetch
        settings.otherSources = [
            .init(id: second,url:url,pasted:"",fetch:fetch),
            .init(id: third,url:"https://example.invalid/other",pasted:"",fetch:[:])
        ]
        let cache = try LocalGeneratorEngine.cacheKey(url,variables:fetch)
        let files = try [first,second,third].flatMap { id in
            try ["cs01-","snapshot-","graph-"].map { try LocalGeneratorEngine.privateStorageURL($0 + id.uuidString + ".json") }
        }
        let shared = try LocalGeneratorEngine.privateStorageURL("source-\(cache).json")
        defer { for file in files + [shared] { try? FileManager.default.removeItem(at:file) } }
        for file in files + [shared] { try Data("fixture".utf8).write(to:file) }
        let originalQuery = settings.query
        let removed = try XCTUnwrap(settings.removeSource(first))
        XCTAssertEqual(settings.sourceID,second)
        XCTAssertEqual(settings.active.fetch,fetch)
        XCTAssertEqual(settings.otherSources.map(\.id),[third])
        XCTAssertEqual(settings.query,originalQuery)
        try settings.purgeRemovedSource(removed)
        XCTAssertTrue(files.prefix(3).allSatisfy { !FileManager.default.fileExists(atPath:$0.path) })
        XCTAssertTrue(files.dropFirst(3).allSatisfy { FileManager.default.fileExists(atPath:$0.path) })
        XCTAssertTrue(FileManager.default.fileExists(atPath:shared.path))
        let inactive = try XCTUnwrap(settings.removeSource(third))
        try settings.purgeRemovedSource(inactive)
        XCTAssertEqual(settings.sourceID,second)
        XCTAssertTrue(settings.otherSources.isEmpty)
        XCTAssertNil(settings.removeSource(first))
        XCTAssertTrue(files.suffix(3).allSatisfy { !FileManager.default.fileExists(atPath:$0.path) })
        let last = try XCTUnwrap(settings.removeSource(second))
        try settings.purgeRemovedSource(last)
        XCTAssertNotEqual(settings.sourceID,second)
        XCTAssertTrue(settings.subscriptionURL.isEmpty)
        XCTAssertTrue((settings.pastedSubscription ?? "").isEmpty)
        XCTAssertTrue(settings.active.fetch.isEmpty)
        XCTAssertEqual(settings.query,originalQuery)
        XCTAssertFalse(FileManager.default.fileExists(atPath:shared.path))
        XCTAssertTrue(files.allSatisfy { !FileManager.default.fileExists(atPath:$0.path) })
    }

    func testInheritedGeminiNameCriteria() async throws {
        XCTAssertEqual(CS01Settings.geminiNameParts(nil),"Gemini")
        XCTAssertEqual(CS01Settings.geminiNameParts("1|#2|30a|Gemini"),"Gemini")
        XCTAssertEqual(CS01Settings.geminiNameParts("1|Switzerland|Austria"),"Switzerland|Austria")
        XCTAssertEqual(CS01Store.defaults("gemini",variables:["GEMINI_NODES":"1|2|Gemini"]).map(\.value),["Gemini"])
        let leaf = ["type":"vless","tag":"Austria (Gemini)","server":"one.example.net","uuid":"11111111-1111-4111-8111-111111111111"] as [String:Any]
        var a = leaf; a["server_port"] = 443
        var b = a; b["tag"] = "White 30a"; b["server"] = "two.example.net"
        let payload = String(decoding:try JSONSerialization.data(withJSONObject:[a,b]),as:UTF8.self)
        let result = try await LocalGeneratorEngine().execute(variables:["GEMINI_NODES":CS01Settings.geminiNameParts("Gemini|30a")],subscription:payload,query:[:],preview:true)
        XCTAssertEqual(result.catalog?.filter(\.gemini).map(\.userFacingName),["Austria (Gemini)"])
    }

    func testEditableDefaultExclusions() async throws {
        let rules = CS01Store.defaults("exclude", variables: ["EXCLUDED_NODE_NAME_PARTS":"Россия"])
        XCTAssertEqual(Set(rules.map(\.value)), Set(["Россия","выбор","авто выбор","автовыбор","осталось","список","списки"]))
        XCTAssertEqual(rules.first { $0.value == "список" }?.exclusionScope, "nonWhite")
        var legacy = CS01Store()
        legacy.exclusionRulesVersion = nil
        legacy.criteria["exclude"] = [CS01Rule(value:"old-custom")]
        legacy.migrateExclusionRules()
        XCTAssertEqual(legacy.criteria["exclude"]?.count,7)
        legacy.criteria["exclude"] = []
        legacy.migrateExclusionRules()
        XCTAssertEqual(legacy.criteria["exclude"]?.count,0)
        let engine = LocalGeneratorEngine()
        let payload = """
        [{"type":"vless","tag":"Ordinary","server":"base.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111"},{"type":"vless","tag":"Авто выбор","server":"choice.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111"}]
        """
        let before = try await engine.execute(variables:env,subscription:payload,query:["white":"true"],preview:true)
        let after = try await engine.execute(variables:env,subscription:payload,query:["white":"true"],policy:CS01Policy(criteria:["exclude":[]]),preview:true)
        XCTAssertEqual(before.catalog?.first { $0.server == "choice.example.net" }?.allowed,false)
        XCTAssertEqual(after.catalog?.first { $0.server == "choice.example.net" }?.allowed,true)
        XCTAssertEqual(after.catalog?.first { $0.server == "choice.example.net" }?.exclusionMatched,false)
    }

    func testTechnicalProfileProjection() async throws {
        let leaf: [String: Any] = ["tag":"proxy","protocol":"vless","settings":["vnext":[["address":"one.example.net","port":443,"users":[["id":"11111111-1111-4111-8111-111111111111","encryption":"none"]]]]],"streamSettings":["network":"tcp","security":"tls","tlsSettings":["serverName":"one.example.net"]]]
        var copy = leaf; copy["tag"] = "free"
        let technical: [String: Any] = ["remarks":"Белые списки ниже","outbounds":[copy],"routing":["balancers":[["tag":"pool","selector":["free"],"strategy":["type":"roundRobin"]]]]]
        let ordinary: [String: Any] = ["remarks":"Обычный узел","outbounds":[leaf]]
        let payload = String(decoding:try JSONSerialization.data(withJSONObject:[ordinary,technical]),as:UTF8.self)
        let sourceID = UUID()
        defer {
            for prefix in ["cs01-","snapshot-","graph-"] {
                if let url = try? LocalGeneratorEngine.privateStorageURL(prefix + sourceID.uuidString + ".json") { try? FileManager.default.removeItem(at:url) }
            }
        }
        let session = CS01Session()
        await session.load(sourceID:sourceID,url:"",pasted:payload,variables:env,query:["white":"true"],refresh:true)
        XCTAssertTrue(session.ready)
        XCTAssertEqual(session.rows.count,2)
        XCTAssertEqual(session.uniqueRows.count,1)
        XCTAssertEqual(session.technicalProfiles.count,1)
        XCTAssertEqual(session.technicalProfiles.first?.kind,"separator")
        XCTAssertEqual(session.technicalProfiles.first?.memberIDs.count,1)
        XCTAssertEqual(session.uniqueRows.first?.profileTechnical,false)
        XCTAssertEqual(session.uniqueCount(where: { $0.isBase }),1)
        XCTAssertTrue(session.rows.filter { $0.profileTechnical == true }.allSatisfy { !$0.isBase })
        XCTAssertEqual(session.uniqueRows.first?.userFacingName,"Обычный узел")
        var policy = session.store
        if let row = session.uniqueRows.first {
            policy.setManual(CS01Override(enabled:false),for:row)
            let applied = await session.apply(policy)
            XCTAssertTrue(applied)
            XCTAssertEqual(session.uniqueCount(where: { $0.isBase }),0)
        }
        #if DEBUG
        try await capture("CS011-06-technical", CS01CatalogView(session:session,initialFilter:"technical",onChange:{}))
        #endif
    }

    #if DEBUG
    func testCaptureNativeStudioScreens() async throws {
        var settings = CS01Settings()
        settings.pastedSubscription = raw
        settings.variables = env
        settings.query = query
        let session = CS01Session()
        defer {
            for prefix in ["cs01-","snapshot-"] {
                if let url = try? LocalGeneratorEngine.privateStorageURL(prefix + settings.sourceID.uuidString + ".json") { try? FileManager.default.removeItem(at:url) }
            }
        }
        await session.load(sourceID:settings.sourceID,url:"",pasted:raw,variables:env,query:query,refresh:true)
        XCTAssertTrue(session.ready)
        var policy = session.store
        if let de = session.rows.first(where: { $0.server == "de.example.net" }) {
            policy.setManual(CS01Override(enabled:false),for:de)
        }
        policy.criteria["label:TLS"] = [CS01Rule(field:"security",match:"exact",value:"tls")]
        let applied = await session.apply(policy)
        XCTAssertTrue(applied)
        let row = try XCTUnwrap(session.rows.first)
        try await capture("CS011-01-workspace", CS01WorkspaceView(fixtureSettings:settings, fixtureSession:session))
        try await capture("CS011-02-catalog", CS01CatalogView(session:session,onChange:{}))
        try await capture("CS011-03-node", CS01NodeView(session:session,rowID:row.id,onChange:{}))
        try await capture("CS011-04-classification", CS01ClassificationView(session:session,variables:env,onChange:{}))
        try await capture("CS011-05-filters", CS01RulesView(session:session,category:nil,variables:env,onChange:{}))
    }

    private func capture<V: View>(_ name: String, _ view: V) async throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene:$0) } ?? UIWindow(frame:CGRect(x:0,y:0,width:390,height:844))
        let previous = scene?.windows.first(where: { $0.isKeyWindow })
        let controller = UIHostingController(rootView:NavigationView { view }.navigationViewStyle(.stack).preferredColorScheme(.light))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true; previous?.makeKeyAndVisible() }
        try await Task.sleep(nanoseconds:700_000_000)
        controller.view.layoutIfNeeded()
        let bounds = window.bounds
        XCTAssertGreaterThan(bounds.width, 0)
        let renderer = UIGraphicsImageRenderer(bounds:bounds)
        let shot = renderer.image { ctx in
            if !window.drawHierarchy(in:bounds,afterScreenUpdates:true) { window.layer.render(in:ctx.cgContext) }
        }
        let attachment = XCTAttachment(image:shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #endif
}
#endif
