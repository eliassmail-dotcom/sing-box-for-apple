#if os(iOS)
import Foundation
import Libbox
import XCTest
@testable import ApplicationLibrary

@MainActor
final class CS01CatalogTests: XCTestCase {
    private let source = """
    [
      {"type":"vless","tag":"Gemini Base","server":"base.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"base.example.net"}},
      {"type":"vless","tag":"Gemini Other","server":"other.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"other.example.net"}},
      {"type":"vless","tag":"White","server":"white.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"white.example.net"}},
      {"type":"vless","tag":"Россия One","server":"ru.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"ru.example.net"}},
      {"type":"vless","tag":"Россия Two","server":"ru2.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111","tls":{"enabled":true,"server_name":"ru2.example.net"}}
    ]
    """
    private let env = ["GEMINI_NODES": "Gemini", "WHITELIST_NODE_NAME_PARTS": "White", "EXCLUDED_NODE_NAME_PARTS": "Россия", "RUSSIA_CHAIN_NODE_NAME_PARTS": "Россия"]
    private let query = ["gmode": "true", "ruchain": "true", "corp": "true", "corp_demo": "true"]

    func testSharedPreviewAndGeneratedGraph() async throws {
        let engine = LocalGeneratorEngine()
        let result = try await engine.execute(variables: env, subscription: source, query: query, preview: true)
        let rows = try XCTUnwrap(result.catalog)
        XCTAssertEqual(rows.count, 5)
        let row = try XCTUnwrap(rows.first { $0.server == "base.example.net" })
        let ru = try XCTUnwrap(rows.first { $0.server == "ru.example.net" })
        let white = try XCTUnwrap(rows.first { $0.server == "white.example.net" })
        var policy = CS01Policy()
        policy.overrides[row.id] = CS01Override(enabled: false)
        policy.overrides[ru.id] = CS01Override(enabled: false)
        policy.overrides[white.id] = CS01Override(white: false, gemini: true)
        let filtered = try await engine.execute(variables: env, subscription: source, query: query, policy: policy, preview: true)
        XCTAssertFalse(try XCTUnwrap(filtered.catalog?.first { $0.id == row.id }).available)
        let generated = try await engine.execute(variables: env, subscription: source, query: query, policy: policy)
        let json = try XCTUnwrap(generated.json)
        XCTAssertFalse(json.contains("base.example.net"))
        XCTAssertFalse(json.contains("ru.example.net"))
        XCTAssertTrue(json.contains("white.example.net"))
        var error: NSError?
        LibboxCheckConfig(json, &error)
        XCTAssertNil(error)
    }

    func testB101AuditPreservesArchivedIdentityWithoutRawSecrets() throws {
        let sourceID = UUID()
        let logical = UUID()
        let connection = UUID()
        let now = Date(timeIntervalSince1970: 1234)
        var record = CS01Record(logicalID: logical, sourceKey: "vless://test-secret", fingerprint: "technical-id",
            providerIdentity: "provider-token", name: "secret-remark", firstSeenAt: now, lastSeenAt: now,
            missingSince: now, lastSnapshot: nil)
        record.connectionID = connection
        record.manual.labels = ["secret-label"]
        var store = CS01Store()
        store.records = [record]
        store.connections = [CS01Connection(id: connection, fingerprint: "technical-id", logicalID: logical,
            canonicalName: "secret-remark", firstSeenAt: now, lastSeenAt: now)]
        let object = store.auditObject(sourceID: sourceID)
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let content = String(decoding: data, as: UTF8.self)
        for secret in ["test-secret", "provider-token", "secret-remark", "secret-label", "technical-id"] {
            XCTAssertFalse(content.contains(secret))
        }
        XCTAssertTrue(content.contains(record.id.uuidString))
        XCTAssertTrue(content.contains(connection.uuidString))
        XCTAssertTrue(content.contains(logical.uuidString))
        XCTAssertEqual(object["archivedCount"] as? Int, 1)
        let records = try XCTUnwrap(object["records"] as? [[String: Any]])
        let connections = try XCTUnwrap(object["connections"] as? [[String: Any]])
        XCTAssertEqual(records.first?["fingerprint"] as? String, connections.first?["fingerprint"] as? String)
        let zip = try CS01Store.auditZIP(data)
        XCTAssertEqual(Array(zip.prefix(4)), [0x50, 0x4b, 0x03, 0x04])
        XCTAssertEqual(Array(zip.suffix(22).prefix(4)), [0x50, 0x4b, 0x05, 0x06])
        XCTAssertNotNil(zip.range(of: data))
    }

    func testB103ArchiveCompactsDocumentsButRetainsIdentityAndPolicy() async throws {
        let engine = LocalGeneratorEngine()
        let result = try await engine.execute(variables:env,subscription:source,query:query,preview:true,captureDocuments:true)
        let rows = try XCTUnwrap(result.catalog)
        var store = CS01Store()
        let t0 = Date(timeIntervalSince1970:100), t1 = Date(timeIntervalSince1970:200)
        _ = store.reconcile(rows,documents:result.privateDocuments,at:t0)
        let row = rows[0], active = rows[1]
        let original = try XCTUnwrap(store.record(row))
        store.setManual(.init(enabled:false),for:row)
        store.setConnectionManual(.init(gemini:true),for:row)
        let connection = try XCTUnwrap(store.connection(row))
        _ = store.reconcile(Array(rows.dropFirst()),at:t1)
        XCTAssertTrue(store.compactArchivedDetails(at:t1,maxDetailBytes:0))
        let archived = try XCTUnwrap(store.records.first { $0.id == original.id })
        XCTAssertNotNil(archived.archivedDetailsCompactedAt)
        XCTAssertEqual(archived.lastSnapshot?.occurrenceMatch,original.lastSnapshot?.occurrenceMatch)
        XCTAssertEqual(archived.lastSnapshot?.sourceJSON,"")
        XCTAssertEqual(archived.manual.enabled,false)
        XCTAssertFalse(try XCTUnwrap(store.record(active)?.lastSnapshot?.sourceJSON).isEmpty)
        let restored = try JSONDecoder().decode(CS01Store.self,from:JSONEncoder().encode(store))
        store = restored
        _ = store.reconcile(rows,documents:result.privateDocuments,at:t1.addingTimeInterval(100_000))
        XCTAssertEqual(store.record(row)?.id,original.id)
        XCTAssertEqual(store.record(row)?.firstSeenAt,t0)
        XCTAssertEqual(store.connection(row)?.id,connection.id)
        XCTAssertEqual(store.connection(row)?.manual.gemini,true)
        XCTAssertNil(store.noveltyLabel(row,variant:false,occurrence:false,at:t1.addingTimeInterval(100_000)))
        XCTAssertNil(store.record(row)?.archivedDetailsCompactedAt)
        XCTAssertFalse(try XCTUnwrap(store.record(row)?.lastSnapshot?.sourceJSON).isEmpty)
    }

    func testB103ArchiveLoadPreservesDocumentsUntilExplicitRetention() async throws {
        let engine = LocalGeneratorEngine()
        let result = try await engine.execute(variables:env,subscription:source,query:query,preview:true,captureDocuments:true)
        let rows = try XCTUnwrap(result.catalog)
        var store = CS01Store()
        let old = Date(timeIntervalSince1970:100)
        _ = store.reconcile(rows,documents:result.privateDocuments,at:old)
        let row = rows[0]
        store.setManual(.init(enabled:false),for:row)
        let original = try XCTUnwrap(store.record(row))
        _ = store.reconcile(Array(rows.dropFirst()),at:old.addingTimeInterval(10))
        let key = UUID().uuidString
        let url = try LocalGeneratorEngine.privateStorageURL("cs01-\(key).json")
        defer { try? FileManager.default.removeItem(at:url) }
        try store.save(key)
        let before = try Data(contentsOf:url)
        var restored = try CS01Store.load(key)
        XCTAssertEqual(restored.records,store.records)
        XCTAssertEqual(try Data(contentsOf:url),before)
        XCTAssertTrue(restored.compactArchivedDetails(at:Date()))
        let archived = try XCTUnwrap(restored.records.first { $0.id == original.id })
        XCTAssertNotNil(archived.archivedDetailsCompactedAt)
        XCTAssertEqual(archived.manual.enabled,false)
        XCTAssertEqual(archived.firstSeenAt,old)
        try restored.save(key)
        XCTAssertEqual(try CS01Store.load(key).records,restored.records)
    }

    func testB103NoveltyUsesLogicalAndConnectionAgeNotOccurrenceAge() async throws {
        let engine = LocalGeneratorEngine()
        let result = try await engine.execute(variables:env,subscription:source,query:query,preview:true)
        let rows = try XCTUnwrap(result.catalog)
        var store = CS01Store()
        let old = Date(timeIntervalSince1970:100), now = old.addingTimeInterval(100_000)
        _ = store.reconcile(rows,at:old)
        let row = rows[0]
        let index = try XCTUnwrap(store.records.firstIndex { $0.sourceKey == row.id })
        store.records[index].firstSeenAt = now
        XCTAssertNil(store.noveltyLabel(row,variant:false,occurrence:false,at:now))
        XCTAssertEqual(store.noveltyLabel(row,variant:false,occurrence:true,at:now),"Новое вхождение")
        XCTAssertNil(store.noveltyLabel(row,variant:false,occurrence:true,at:now.addingTimeInterval(-1)))
        XCTAssertEqual(store.noveltyLabel(row,variant:false,occurrence:false,at:old),"Новый узел")
    }

    func testIdentityArchiveAndPersistence() async throws {
        let engine = LocalGeneratorEngine()
        let first = try await engine.execute(variables: env, subscription: source, query: query, preview: true)
        let rows = try XCTUnwrap(first.catalog)
        var store = CS01Store()
        let t0 = Date(timeIntervalSince1970: 100)
        let t1 = Date(timeIntervalSince1970: 200)
        let t2 = Date(timeIntervalSince1970: 300)
        XCTAssertEqual(store.reconcile(rows, at: t0).added, 5)
        let row = rows[0]
        let stable = try XCTUnwrap(store.record(row)?.id)
        store.setManual(CS01Override(enabled: false, gemini: true), for: row)
        XCTAssertEqual(store.reconcile(Array(rows.dropFirst()), at: t1).missing, 1)
        XCTAssertEqual(store.records.first { $0.id == stable }?.missingSince, t1)
        let renewed = try await engine.execute(variables: env, subscription: source.replacingOccurrences(of: "Gemini Base", with: "Renamed"), query: query, preview: true)
        let renewedRows = try XCTUnwrap(renewed.catalog)
        XCTAssertEqual(store.reconcile(renewedRows, at: t2).returned, 1)
        let renamed = try XCTUnwrap(renewedRows.first { $0.server == row.server })
        let record = try XCTUnwrap(store.record(renamed))
        XCTAssertEqual(record.id, stable)
        XCTAssertEqual(record.firstSeenAt, t0)
        XCTAssertEqual(record.lastReappearedAt, t2)
        XCTAssertEqual(record.manual.enabled, false)
        let roundtrip = try JSONDecoder().decode(CS01Store.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(roundtrip.record(renamed)?.manual.gemini, true)
        XCTAssertEqual(roundtrip.policy.overrides[renamed.id]?.enabled, false)
        XCTAssertEqual(roundtrip.policySignature, store.policySignature)
    }

    func testLogicalPolicyAppliesToNewVariantsAndProviderIdentityTracksChanges() async throws {
        let engine = LocalGeneratorEngine()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(source.utf8)) as? [[String: Any]])
        var nodes = object
        nodes[0]["provider_id"] = "fixture-provider-1"
        let raw = String(decoding: try JSONSerialization.data(withJSONObject: nodes), as: UTF8.self)
        let before = try await engine.execute(variables: env, subscription: raw, query: query, preview: true)
        let rows = try XCTUnwrap(before.catalog)
        let first = try XCTUnwrap(rows.first { $0.server == "base.example.net" })
        var store = CS01Store()
        let date = Date(timeIntervalSince1970: 100)
        _ = store.reconcile(rows, at: date)
        let record = try XCTUnwrap(store.record(first))
        store.setGroupManual(CS01Override(enabled: false), for: record.logicalID)
        var variant = nodes[0]
        variant.removeValue(forKey: "provider_id")
        variant["server_port"] = 8443
        nodes.append(variant)
        nodes[0]["server_port"] = 444
        let changed = String(decoding: try JSONSerialization.data(withJSONObject: nodes), as: UTF8.self)
        let after = try await engine.execute(variables: env, subscription: changed, query: query, preview: true)
        let updated = try XCTUnwrap(after.catalog)
        let later = Date(timeIntervalSince1970: 200)
        let diff = store.reconcile(updated, at: later)
        XCTAssertEqual(diff.changed, 1)
        XCTAssertEqual(diff.added, 1)
        let main = try XCTUnwrap(updated.first { $0.port == 444 })
        let new = try XCTUnwrap(updated.first { $0.port == 8443 })
        XCTAssertEqual(store.record(main)?.id, record.id)
        XCTAssertEqual(store.record(main)?.lastModifiedAt, later)
        XCTAssertEqual(store.record(main)?.logicalID, store.record(new)?.logicalID)
        XCTAssertEqual(store.policy.overrides[new.id]?.enabled, false)
        let generated = try await engine.execute(variables: env, subscription: changed, query: query, policy: store.policy)
        XCTAssertFalse(try XCTUnwrap(generated.json).contains("base.example.net"))
    }

    func testInvalidPolicyDoesNotProduceJSON() async throws {
        let engine = LocalGeneratorEngine()
        var policy = CS01Policy()
        policy.filters = [CS01Rule(field: "name", action: "exclude", match: "regex", value: "[")]
        do {
            _ = try await engine.execute(variables: env, subscription: source, query: query, policy: policy, preview: true)
            XCTFail("Invalid regex accepted")
        } catch let failure as LocalGeneratorEngine.GeneratorError {
            if case .generation(let code) = failure { XCTAssertEqual(code, "CS01_INVALID_REGEX") }
            else { XCTFail("Unexpected error: \(failure)") }
        }
        do {
            _ = try await engine.execute(variables: env, subscription: source, query: query, policy: policy)
            XCTFail("Invalid regex generated a profile")
        } catch let failure as LocalGeneratorEngine.GeneratorError {
            if case .generation(let code) = failure { XCTAssertEqual(code, "CS01_INVALID_REGEX") }
            else { XCTFail("Unexpected error: \(failure)") }
        }
        let baseline = try await engine.execute(variables: env, subscription: source, query: query)
        XCTAssertTrue(baseline.ok)
    }
}
#endif
