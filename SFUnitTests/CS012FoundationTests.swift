#if os(iOS)
import Foundation
import SwiftUI
import UIKit
import Libbox
import XCTest
@testable import ApplicationLibrary

@MainActor
final class CS012FoundationTests: XCTestCase {
    private let env = ["GEMINI_NODES":"Gemini","WHITELIST_NODE_NAME_PARTS":"белый","RUSSIA_CHAIN_NODE_NAME_PARTS":"Россия","EXCLUDED_NODE_NAME_PARTS":"Россия"]
    private let query = ["white":"true","ruchain":"true","gmode":"true","fallback":"true","dedup":"false","no_xhttp":"false"]

    private func fixture() throws -> String {
        let bundle = Bundle(for:Self.self)
        let url = try XCTUnwrap(bundle.url(forResource:"happ-executable.anonymized",withExtension:"json",subdirectory:"Fixtures")
            ?? bundle.url(forResource:"happ-executable.anonymized",withExtension:"json"))
        return try String(contentsOf:url,encoding:.utf8)
    }
    private func reconcile(_ result:LocalGeneratorEngine.Result,raw:String,store:inout CS01Store,date:Date) throws -> CS01ChangeSummary {
        store.reconcile(try XCTUnwrap(result.catalog),profiles:try XCTUnwrap(result.profiles),snapshotDigest:CS01Store.snapshotDigest(raw),documents:result.privateDocuments,at:date)
    }
    private func six(_ rows:[CS01Row]) throws -> [CS01Row] {
        let canonical = try XCTUnwrap(rows.first { $0.profileTechnical != true && ($0.connectionName ?? "").contains("Белый список 6b") })
        return rows.filter { $0.fingerprint == canonical.fingerprint }
    }
    private func encode(_ object:Any) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self)
    }

    // The headless WKWebView belongs to the isolated graph-test host, not
    // the async stack frame. iOS 27 may throw a UIKit gesture teardown
    // exception if ARC destroys it while an unrelated Libbox check is awaiting.
    // The host exits after this test; all graph and policy assertions remain.
    private static let graphEngine = LocalGeneratorEngine()

    func testHappUUIDsConnectionPolicyAndCoreGraph() async throws {
        let raw = try fixture(), engine = Self.graphEngine
        print("CS012_GRAPH_STAGE preview")
        let snapshot = try await engine.execute(variables:env,subscription:raw,query:query,preview:true,captureDocuments:true)
        print("CS012_GRAPH_STAGE reconcile")
        let rows = try XCTUnwrap(snapshot.catalog)
        var store = CS01Store()
        _ = try reconcile(snapshot,raw:raw,store:&store,date:Date(timeIntervalSince1970:100))
        XCTAssertEqual(store.records.count,102)
        XCTAssertEqual(store.connections?.count,66)
        XCTAssertEqual(store.providerProfiles?.count,61)
        XCTAssertEqual(Set(store.records.compactMap(\.providerProfileID)).count,61)
        XCTAssertEqual(Set(store.records.compactMap(\.connectionID)).count,66)
        XCTAssertEqual(Set(store.records.map(\.id)).count,102)
        XCTAssertTrue(store.records.allSatisfy{$0.connectionID != nil && $0.providerProfileID != nil})
        XCTAssertEqual(store.connections?.filter{$0.document != nil}.count,66)
        XCTAssertEqual(store.providerProfiles?.filter{$0.sourceJSON != nil}.count,61)
        // B87: reproduce a compound fallback alias and a persisted split.
        // Existing connection/occurrence UUIDs survive the presentation fix.
        let documents = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String:Any]])
        var uk = try XCTUnwrap(documents.first { ($0["remarks"] as? String ?? "").contains("Великобритания") &&
            ($0["routing"] as? [String:Any])?["balancers"] != nil &&
            ($0["outbounds"] as? [[String:Any]])?.contains(where: { $0["tag"] as? String == "fb_" }) == true })
        var ukOutbounds = try XCTUnwrap(uk["outbounds"] as? [[String:Any]])
        let backupIndex = try XCTUnwrap(ukOutbounds.firstIndex { $0["tag"] as? String == "fb_" })
        ukOutbounds[backupIndex]["tag"] = "fb_-2"
        uk["outbounds"] = ukOutbounds
        var routing = try XCTUnwrap(uk["routing"] as? [String:Any])
        var balancers = try XCTUnwrap(routing["balancers"] as? [[String:Any]])
        let balancerIndex = try XCTUnwrap(balancers.firstIndex { $0["fallbackTag"] as? String == "fb_" })
        balancers[balancerIndex]["fallbackTag"] = "fb_-2"
        routing["balancers"] = balancers; uk["routing"] = routing
        let aliasRaw = try encode([uk])
        let aliasResult = try await engine.execute(variables:env,subscription:aliasRaw,query:query,preview:true)
        let aliasRows = try XCTUnwrap(aliasResult.catalog)
        let parent = try XCTUnwrap(aliasRows.first { $0.visibleFallbackRole == "primary" })
        let spare = try XCTUnwrap(aliasRows.first { $0.sourceIdentifier == "fb_-2" })
        XCTAssertEqual(spare.visibleFallbackRole,"backup")
        XCTAssertEqual(parent.logicalName,spare.logicalName)
        XCTAssertEqual(spare.connectionName,parent.logicalName)
        XCTAssertEqual(parent.logicalIdentity,spare.logicalIdentity)
        var split = CS01Store()
        _ = try reconcile(aliasResult,raw:aliasRaw,store:&split,date:Date(timeIntervalSince1970:100))
        let parentConnection = try XCTUnwrap(split.connection(parent))
        let spareConnection = try XCTUnwrap(split.connection(spare))
        XCTAssertEqual(parentConnection.logicalID,spareConnection.logicalID)
        let otherGroup = UUID()
        let ci = try XCTUnwrap(split.connections?.firstIndex { $0.id == spareConnection.id })
        split.connections?[ci].logicalID = otherGroup
        for ri in split.records.indices where split.records[ri].connectionID == spareConnection.id {
            split.records[ri].logicalID = otherGroup
        }
        split.setManual(.init(gemini:true),for:spare)
        let occurrenceID = try XCTUnwrap(split.record(spare)?.id)
        var conflict = split
        conflict.setGroupManual(.init(enabled:false),for:otherGroup)
        _ = try reconcile(aliasResult,raw:aliasRaw,store:&split,date:Date(timeIntervalSince1970:200))
        XCTAssertEqual(split.connection(parent)?.logicalID,parentConnection.logicalID)
        XCTAssertEqual(split.connection(spare)?.logicalID,parentConnection.logicalID)
        XCTAssertEqual(split.connection(spare)?.id,spareConnection.id)
        XCTAssertEqual(split.record(spare)?.id,occurrenceID)
        XCTAssertEqual(split.record(spare)?.manual.gemini,true)
        _ = try reconcile(aliasResult,raw:aliasRaw,store:&conflict,date:Date(timeIntervalSince1970:200))
        XCTAssertEqual(conflict.connection(spare)?.logicalID,otherGroup)
        XCTAssertEqual(conflict.record(spare).flatMap { conflict.effectiveManual($0).enabled },false)

        let four = try six(rows)
        XCTAssertEqual(four.count,4)
        XCTAssertEqual(Set(four.compactMap{store.connection($0)?.id}).count,1)
        let node = try XCTUnwrap(four.first{$0.profileTechnical != true})
        let point = try XCTUnwrap(four.first{$0.profileTechnical == true})
        let connection = try XCTUnwrap(store.connection(node))
        XCTAssertTrue(connection.document?.canonicalJSON.contains("finalmask") == true)
        XCTAssertEqual(CS01Store.snapshotDigest(try XCTUnwrap(connection.document?.canonicalJSON)),connection.fingerprint)
        store.setManual(.init(enabled:false),for:point)
        print("CS012_GRAPH_STAGE partial")
        let partial = try await engine.execute(variables:env,subscription:raw,query:query,policy:store.policy,preview:true)
        let partialRows = try six(try XCTUnwrap(partial.catalog))
        XCTAssertEqual(CS01ConnectionAvailability(partialRows).title,"Частично (3/4)")
        XCTAssertEqual(CS01CatalogSummary(rows:partialRows).partial,1)

        // Explicit permission on a child never overrides a Connection veto.
        store.setManual(.init(enabled:true,gemini:true),for:node)
        store.setConnectionManual(.init(enabled:false),for:node)
        XCTAssertTrue(four.allSatisfy{store.policy.overrides[$0.id]?.enabled == false})
        print("CS012_GRAPH_STAGE inspect")
        let graph = try await engine.execute(variables:env,subscription:raw,query:query,policy:store.policy,inspect:true)
        XCTAssertNil(graph.generationError)
        let graphRows = try six(try XCTUnwrap(graph.catalog))
        XCTAssertTrue(graphRows.allSatisfy{!$0.allowed && $0.included == false})
        let json = try XCTUnwrap(graph.json)
        print("CS012_GRAPH_STAGE libbox")
        let valid: Bool?
        do {
            valid = try await LocalGeneratorEngine.validateGraph(json,query:query)
        } catch {
            // Only this fully synthetic fixture may expose the core diagnostic.
            // Production errors remain redacted; no validation is bypassed.
            var detail: NSError?
            LibboxCheckConfig(json, &detail)
            if let detail { print("CS012_FIXTURE_CORE_ERROR: \(detail.localizedDescription)") }
            throw error
        }
        print("CS012_GRAPH_STAGE libbox-returned")
        XCTAssertEqual(valid,true)
        let graphObject = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(json.utf8)) as? [String:Any])
        let outbounds = try XCTUnwrap(graphObject["outbounds"] as? [[String:Any]])
        XCTAssertFalse(outbounds.contains { item in
            item["server"] as? String == node.server && item["server_port"] as? Int == node.port &&
                (item["tls"] as? [String:Any])?["server_name"] as? String == node.sni
        })
        store.setConnectionManual(.init(enabled:true),for:node)
        store.setGroupManual(.init(enabled:false),for:connection.logicalID)
        XCTAssertTrue(four.allSatisfy{store.policy.overrides[$0.id]?.enabled == false})
        store.setGroupManual(.init(),for:connection.logicalID)
        store.setConnectionManual(.init(),for:node)
        XCTAssertEqual(store.policy.overrides[point.id]?.enabled,false)
        XCTAssertEqual(store.policy.overrides[node.id]?.enabled,true)
        XCTAssertEqual(store.record(node)?.manual.gemini,true)

        // Separate label inheritance: closest explicit label decision wins.
        store.setGroupManual(.init(labels:["fixture"]),for:connection.logicalID)
        store.setConnectionManual(.init(excludedLabels:["fixture"]),for:node)
        store.setManual(.init(labels:["fixture"]),for:node)
        XCTAssertEqual(store.policy.overrides[node.id]?.labels,["fixture"])
        XCTAssertFalse(store.policy.overrides[node.id]?.excludedLabels?.contains("fixture") ?? false)
        XCTAssertTrue(store.policy.overrides[point.id]?.excludedLabels?.contains("fixture") == true)
        print("CS012_GRAPH_STAGE assertions-complete")
    }

    func testHappQuotaRenameRoutingReorderAndInsertionPreserveUUIDs() async throws {
        let raw = try fixture(), engine = LocalGeneratorEngine()
        let initial = try await engine.execute(variables:env,subscription:raw,query:query,preview:true,captureDocuments:true)
        var store = CS01Store()
        let t0 = Date(timeIntervalSince1970:100), t1 = Date(timeIntervalSince1970:200)
        _ = try reconcile(initial,raw:raw,store:&store,date:t0)
        let four = try six(try XCTUnwrap(initial.catalog))
        let info = try XCTUnwrap(four.first{($0.providerProfileName ?? "").contains("Осталось трафика")})
        let ordinary = try XCTUnwrap(four.first{$0.profileTechnical != true})
        store.setManual(.init(enabled:false),for:info)
        store.setConnectionManual(.init(gemini:true),for:ordinary)
        let oldOccurrence = try XCTUnwrap(store.record(info))
        let oldConnection = try XCTUnwrap(store.connection(ordinary))
        let oldProfile = try XCTUnwrap(store.record(ordinary)?.providerProfileID)
        let oldIDs = Set(store.records.map(\.id))
        let oldProfiles = Set((store.providerProfiles ?? []).map(\.id))
        var docs = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [[String:Any]])
        let i = try XCTUnwrap(docs.firstIndex{($0["remarks"] as? String ?? "").contains("Осталось трафика")})
        let j = try XCTUnwrap(docs.firstIndex{($0["remarks"] as? String ?? "").contains("Белый список 6b")})
        docs[i]["remarks"] = (docs[i]["remarks"] as? String ?? "").replacingOccurrences(of:"100 GiB",with:"17 GiB")
        docs[j]["remarks"] = "Белый список 6b переименован"
        var routing = try XCTUnwrap(docs[i]["routing"] as? [String:Any])
        var rules = routing["rules"] as? [[String:Any]] ?? []
        rules.append(["type":"field","domain":["fixture.invalid"],"outboundTag":"direct"])
        routing["rules"] = rules
        docs[i]["routing"] = routing
        var leaves = try XCTUnwrap(docs[i]["outbounds"] as? [[String:Any]])
        var inserted = try XCTUnwrap(leaves.first{$0["protocol"] as? String == "vless"})
        inserted["tag"] = "free-999"
        var settings = try XCTUnwrap(inserted["settings"] as? [String:Any])
        var endpoints = try XCTUnwrap(settings["vnext"] as? [[String:Any]])
        endpoints[0]["address"] = "inserted-fixture.example.net"
        endpoints[0]["port"] = 4443
        settings["vnext"] = endpoints
        inserted["settings"] = settings
        leaves.reverse()
        leaves.insert(inserted,at:0)
        docs[i]["outbounds"] = leaves
        docs.reverse()
        let updatedRaw = try encode(docs)
        let updated = try await engine.execute(variables:env,subscription:updatedRaw,query:query,preview:true,captureDocuments:true)
        let diff = try reconcile(updated,raw:updatedRaw,store:&store,date:t1)
        XCTAssertEqual(diff.added,1)
        XCTAssertEqual(diff.missing,0)
        XCTAssertEqual(store.records.filter{$0.missingSince == nil}.count,103)
        XCTAssertTrue(oldIDs.isSubset(of:Set(store.records.filter{$0.missingSince == nil}.map(\.id))))
        XCTAssertEqual(Set((store.providerProfiles ?? []).filter{$0.missingSince == nil}.map(\.id)),oldProfiles)
        let newInfo = try XCTUnwrap(store.records.first{$0.id == oldOccurrence.id})
        XCTAssertEqual(newInfo.providerProfileID,oldOccurrence.providerProfileID)
        XCTAssertEqual(newInfo.manual.enabled,false)
        XCTAssertEqual(newInfo.firstSeenAt,t0)
        XCTAssertEqual(newInfo.connectionID,oldConnection.id)
        XCTAssertEqual(store.connections?.first{$0.id == oldConnection.id}?.manual.gemini,true)
        XCTAssertTrue(store.records.contains{$0.providerProfileID == oldProfile && $0.fingerprint == oldConnection.fingerprint && $0.missingSince == nil})
        XCTAssertEqual(store.connections?.filter{$0.missingSince == nil}.count,67)
    }

    func testMigrationAndDisappearanceReturnRetainAssignments() async throws {
        let raw = try fixture(), engine = LocalGeneratorEngine()
        let before = try await engine.execute(variables:env,subscription:raw,query:query,preview:true,captureDocuments:true)
        let rows = try XCTUnwrap(before.catalog)
        let target = try XCTUnwrap(try six(rows).first{$0.profileTechnical != true})
        var old = CS01Store()
        let date = Date(timeIntervalSince1970:100)
        _ = old.reconcile(rows,at:date)
        old.setManual(.init(enabled:false,gemini:true),for:target)
        let oldRecord = try XCTUnwrap(old.record(target))
        // Encode the actual legacy disk shape, with no new registry keys.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(old)) as? [String:Any])
        for key in ["connections","providerProfiles","logicalNodes","lastSnapshotDigest","identityDiagnostics"] { legacy.removeValue(forKey:key) }
        var archived = try XCTUnwrap(legacy["records"] as? [[String:Any]])
        for i in archived.indices {
            for key in ["connectionID","providerProfileID","legacyInherited","legacyLogicalID"] { archived[i].removeValue(forKey:key) }
        }
        legacy["records"] = archived
        var migrated = try JSONDecoder().decode(CS01Store.self,from:JSONSerialization.data(withJSONObject:legacy))
        _ = try reconcile(before,raw:raw,store:&migrated,date:date)
        XCTAssertEqual(migrated.record(target)?.id,oldRecord.id)
        XCTAssertEqual(migrated.record(target)?.firstSeenAt,date)
        XCTAssertEqual(migrated.record(target)?.manual,oldRecord.manual)
        let connection = try XCTUnwrap(migrated.connection(target))
        migrated.setConnectionManual(.init(enabled:false),for:target)

        let docs = try XCTUnwrap(JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [[String:Any]])
        let remaining = try encode(docs.filter{!($0["remarks"] as? String ?? "").contains("Белый список 6b")})
        let removed = try await engine.execute(variables:env,subscription:remaining,query:query,preview:true)
        let t1 = Date(timeIntervalSince1970:200)
        _ = try reconcile(removed,raw:remaining,store:&migrated,date:t1)
        XCTAssertEqual(migrated.records.first{$0.id==oldRecord.id}?.missingSince,t1)
        XCTAssertEqual(migrated.connections?.first{$0.id==connection.id}?.missingSince,nil)
        let t2 = Date(timeIntervalSince1970:300)
        _ = try reconcile(before,raw:raw,store:&migrated,date:t2)
        XCTAssertEqual(migrated.record(target)?.id,oldRecord.id)
        XCTAssertEqual(migrated.record(target)?.lastReappearedAt,t2)
        XCTAssertEqual(migrated.record(target)?.manual,oldRecord.manual)
        XCTAssertEqual(migrated.connection(target)?.id,connection.id)
        XCTAssertEqual(migrated.connection(target)?.manual.enabled,false)
        XCTAssertTrue(try six(rows).allSatisfy{migrated.policy.overrides[$0.id]?.enabled==false})
    }

    func testB103ProviderProfileDriftDoesNotCreateAnotherOccurrence() async throws {
        let raw = try fixture(), engine = LocalGeneratorEngine()
        let initial = try await engine.execute(variables:env,subscription:raw,query:query,preview:true,captureDocuments:true)
        var store = CS01Store()
        let t0 = Date(timeIntervalSince1970:100), t1 = Date(timeIntervalSince1970:200)
        _ = try reconcile(initial,raw:raw,store:&store,date:t0)
        let rows = try XCTUnwrap(initial.catalog)
        let row = try XCTUnwrap(rows.first { candidate in
            candidate.profileID != nil && !(candidate.occurrenceMatch ?? "").isEmpty &&
                rows.filter { $0.fingerprint == candidate.fingerprint && $0.occurrenceMatch == candidate.occurrenceMatch &&
                    $0.fallbackRole == candidate.fallbackRole && $0.aggregateSourceID == candidate.aggregateSourceID }.count == 1
        })
        let original = try XCTUnwrap(store.record(row))
        let index = try XCTUnwrap(store.records.firstIndex { $0.id == original.id })
        store.records[index].providerProfileID = UUID()
        store.records[index].manual = .init(enabled:false)
        var archived = store.records[index]
        archived.id = UUID()
        archived.providerProfileID = UUID()
        archived.missingSince = t0
        archived.manual = .init(gemini:true)
        store.records.append(archived)
        let total = store.records.count
        _ = try reconcile(initial,raw:raw+"\n",store:&store,date:t1)
        XCTAssertEqual(store.records.count,total)
        XCTAssertEqual(store.record(row)?.id,original.id)
        XCTAssertEqual(store.record(row)?.firstSeenAt,t0)
        XCTAssertEqual(store.record(row)?.manual.enabled,false)
        XCTAssertEqual(store.records.first { $0.id == archived.id }?.manual.gemini,true)
        XCTAssertNotNil(store.records.first { $0.id == archived.id }?.missingSince)
        XCTAssertEqual(store.connection(row)?.id,original.connectionID)
    }

    func testB103ParallelAggregateKeepsOrderAndRejectsFailedMember() async throws {
        let ids = [UUID(),UUID(),UUID(),UUID()]
        let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element,$0.offset) })
        let bodies = try await LocalGeneratorEngine.orderedAggregateBodies(ids) { id in
            let index = order[id]!
            try await Task.sleep(nanoseconds: UInt64(4-index) * 5_000_000)
            return String(index)
        }
        XCTAssertEqual(bodies,["0","1","2","3"])
        do {
            _ = try await LocalGeneratorEngine.orderedAggregateBodies(ids) { id in
                if id == ids[1] { throw LocalGeneratorEngine.GeneratorError.httpUnavailable }
                return id.uuidString
            }
            XCTFail("Partial aggregate accepted")
        } catch { }
    }

    func testAmbiguousRepeatedOccurrencesDoNotTransferChildPolicy() async throws {
        let engine = Self.graphEngine
        let leaf:[String:Any] = ["tag":"same","protocol":"vless","settings":["vnext":[["address":"duplicate.example.net","port":443,"users":[["id":"11111111-1111-4111-8111-111111111111"]]]]]]
        let original = try encode([["remarks":"Repeated profile","outbounds":[leaf,leaf]]])
        let first = try await engine.execute(variables:env,subscription:original,query:[:],preview:true)
        let rows = try XCTUnwrap(first.catalog)
        var store = CS01Store()
        _ = try reconcile(first,raw:original,store:&store,date:Date(timeIntervalSince1970:100))
        let id = try XCTUnwrap(store.record(rows[0])?.id)
        let connection = try XCTUnwrap(store.connection(rows[0])?.id)
        store.setManual(.init(enabled:false),for:rows[0])
        let updated = try encode([["remarks":"Repeated profile","outbounds":[leaf,leaf,leaf]]])
        let next = try await engine.execute(variables:env,subscription:updated,query:[:],preview:true)
        _ = try reconcile(next,raw:updated,store:&store,date:Date(timeIntervalSince1970:200))
        XCTAssertTrue(store.records.filter{$0.missingSince==nil}.allSatisfy{$0.manual.enabled==nil && $0.connectionID==connection})
        XCTAssertEqual(store.records.first{$0.id==id}?.manual.enabled,false)
        XCTAssertNotNil(store.records.first{$0.id==id}?.missingSince)
        XCTAssertTrue(store.identityDiagnostics?.contains{$0.contains("Неоднозначное вхождение")}==true)
    }

    func testGraphProofChangesWithSourcePolicyOptionsCompilerAndInvalidPolicy() async throws {
        let raw = """
        [{"type":"vless","tag":"Ordinary","server":"fixture.example.net","server_port":443,"uuid":"11111111-1111-4111-8111-111111111111"}]
        """
        let source = UUID()
        defer {
            for prefix in ["cs01-","snapshot-","graph-"] {
                if let file = try? LocalGeneratorEngine.privateStorageURL(prefix+source.uuidString+".json") { try? FileManager.default.removeItem(at:file) }
            }
        }
        let session = CS01Session()
        await session.load(sourceID:source,url:"",pasted:raw,variables:env,query:[:],refresh:true)
        XCTAssertTrue(session.ready)
        await session.inspect()
        XCTAssertEqual(session.coreValidated,true)
        let policy = session.store.policy
        let signature = try CS01GraphEvidence.signature(raw:raw,env:env,query:[:],policy:policy)
        XCTAssertNotNil(CS01GraphEvidence.load(sourceID:source,signature:signature))
        let before = session.store.policySignature
        var invalid = session.store
        invalid.filters = [.init(field:"connectionName",match:"regex",value:"[")]
        let applied = await session.apply(invalid)
        XCTAssertFalse(applied)
        XCTAssertEqual(session.store.policySignature,before)
        XCTAssertEqual(try CS01Store.load(source.uuidString).policySignature,before)
        XCTAssertNotNil(CS01GraphEvidence.load(sourceID:source,signature:signature))
        let changedPolicy = CS01Policy(filters:[.init(field:"connectionName",value:"other")])
        for other in [
            try CS01GraphEvidence.signature(raw:raw+" ",env:env,query:[:],policy:policy),
            try CS01GraphEvidence.signature(raw:raw,env:env,query:["white":"false"],policy:policy),
            try CS01GraphEvidence.signature(raw:raw,env:env,query:[:],policy:changedPolicy),
            try CS01GraphEvidence.signature(raw:raw,env:env,query:[:],policy:policy,compilerDigest:"different-compiler")
        ] { XCTAssertNil(CS01GraphEvidence.load(sourceID:source,signature:other)) }
    }

    func testCS2ServicePolicyPersistenceAndGraph() async throws {
        let raw = try fixture()
        let engine = Self.graphEngine
        let base = try await engine.execute(variables: env, subscription: raw, query: query)
        let baseJSON = try XCTUnwrap(base.json)
        var store = CS01Store()
        let legacy = try JSONEncoder().encode(store)
        XCTAssertNil(try JSONDecoder().decode(CS01Store.self, from: legacy).services)
        let service = CS2ServicePolicy(title: "Test", values: ["example.test"], outbound: "direct")
        store.services = [service]
        let restored = try JSONDecoder().decode(CS01Store.self, from: JSONEncoder().encode(store))
        XCTAssertEqual(restored.services, [service])
        XCTAssertEqual(restored.policy.services, [service])
        XCTAssertNotEqual(restored.policySignature, CS01Store().policySignature)
        let generated = try await engine.execute(variables: env, subscription: raw, query: query, policy: restored.policy)
        let json = try XCTUnwrap(generated.json)
        XCTAssertNotEqual(json, baseJSON)
        XCTAssertTrue(json.contains("example.test"))
        let validated = try await LocalGeneratorEngine.validateGraph(json, query: query)
        XCTAssertEqual(validated, true)
    }

    func testCS2LogicalAddressGroupAndCascadeCoreValidation() async throws {
        let raw = try fixture()
        let engine = Self.graphEngine
        let base = try await engine.execute(variables: env, subscription: raw, query: query)
        let baseJSON = try XCTUnwrap(base.json)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(baseJSON.utf8)) as? [String: Any])
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        let servers = try XCTUnwrap(dns["servers"] as? [[String: Any]])
        let tags = servers.compactMap { $0["tag"] as? String }
        XCTAssertGreaterThan(tags.count, 1)
        let group = CS2AddressGroup(title: "Example", logic: "and", conditions: [
            CS2AddressCondition(kind: "domain_suffix", values: ["example.test"]),
            CS2AddressCondition(kind: "domain", values: ["login.example.test"], negated: true),
        ])
        var policy = CS01Policy()
        policy.addressGroups = [group]
        policy.services = [CS2ServicePolicy(title: "Example", addressGroupId: group.id, outbound: "direct", dnsServers: Array(tags.prefix(2)))]
        let generated = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        let json = try XCTUnwrap(generated.json)
        let validated = try await LocalGeneratorEngine.validateGraph(json, query: query)
        XCTAssertEqual(validated, true)
    }

    func testCS2CustomResourcesAndDefaultCoreValidation() async throws {
        let raw = try fixture()
        let engine = Self.graphEngine
        let base = try await engine.execute(variables: env, subscription: raw, query: query)
        let baseJSON = try XCTUnwrap(base.json)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(baseJSON.utf8)) as? [String: Any])
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        let final = try XCTUnwrap(dns["final"] as? String)
        let server = CS2DNSServer(title: "Custom DoH", server: "1.1.1.1", serverName: "cloudflare-dns.com")
        let scheme = CS2DNSScheme(title: "Custom", servers: [server.tag, final])
        var policy = CS01Policy()
        policy.resources = CS2Resources(dnsServers: [server], dnsSchemes: [scheme], defaultDnsSchemeId: scheme.id)
        policy.services = [CS2ServicePolicy(title: "Example", values: ["example.test"], outbound: "direct", dnsSchemeId: scheme.id)]
        let generated = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        let json = try XCTUnwrap(generated.json)
        let validated = try await LocalGeneratorEngine.validateGraph(json, query: query)
        XCTAssertEqual(validated, true)
    }

    func testCS2HappRoutingImportPreservesOrderAndReportsUnsupportedFields() throws {
        let json = """
        {"Name":"Routing","GlobalProxy":"false","RouteOrder":"block-direct-proxy","DirectSites":["domain:example.org","geosite:ru"],"ProxySites":["full:example.net"],"BlockSites":["keyword:ads"],"BlockIp":["192.0.2.0/24"],"RemoteDNSType":"DoH"}
        """
        let imported = try CS2RoutingImport.decode(Data(json.utf8))
        XCTAssertEqual(imported.template.resources.defaultRoute, "direct")
        XCTAssertEqual(imported.template.services.map(\.conditionKind), ["domain_keyword","domain_suffix","domain","ip_cidr"])
        XCTAssertTrue(imported.template.services[0].reject)
        XCTAssertTrue(imported.warnings.contains(where: { $0.contains("remotednstype") }))
        XCTAssertTrue(imported.warnings.contains(where: { $0.contains("directsites") }))
        XCTAssertThrowsError(try CS2RoutingImport.decode(Data("{}".utf8)))
    }

    func testCS2TemplateMergePreservesLocalEditsAndSourceClassification() throws {
        var original = CS01Store()
        let local = CS2ServicePolicy(title: "Local", values: ["local.test"], outbound: "direct")
        original.services = [local]
        original.criteria = ["white": [CS01Rule(value: "local-rule")]]
        var template = CS2Template(title: "Template", store: original)
        template.services[0].title = "Changed"
        template.services.append(CS2ServicePolicy(title: "Added", values: ["added.test"], outbound: "direct"))
        let merged = try template.merged(into: original, replace: false)
        XCTAssertEqual(merged.services?.map(\.title), ["Local", "Added"])
        XCTAssertEqual(merged.criteria, original.criteria)
        let replaced = try template.merged(into: original, replace: true)
        XCTAssertEqual(replaced.services?.map(\.title), ["Changed", "Added"])
        XCTAssertEqual(replaced.criteria, original.criteria)
        let decoded = try JSONDecoder().decode(CS2Template.self, from: JSONEncoder().encode(template))
        XCTAssertEqual(decoded, template)
        var library = CS2TemplateLibrary()
        try library.upsert(template)
        XCTAssertThrowsError(try library.upsert(template))
        template.revision += 1
        try library.upsert(template)
        XCTAssertEqual(library.templates.count, 1)
    }


    func testCS2TemplateRevisionRebaseKeepsLocalChangesAndDeletions() throws {
        let a = CS2ServicePolicy(title: "A", values: ["a.test"], outbound: "direct")
        let b = CS2ServicePolicy(title: "B", values: ["b.test"], outbound: "direct")
        let c = CS2ServicePolicy(title: "C", values: ["c.test"], outbound: "direct")
        var original = CS01Store()
        original.services = [a, b, c]
        let first = CS2Template(title: "Source", store: original)
        var local = try first.merged(into: CS01Store(), replace: true)
        local.services?[0].title = "Local A"
        local.services?.remove(at: 1)
        var next = first
        next.revision = 2
        next.services[0].title = "Remote A"
        next.services[1].title = "Remote B"
        next.services[2].title = "Remote C"
        next.services.append(CS2ServicePolicy(title: "D", values: ["d.test"], outbound: "direct"))
        let result = try next.merged(into: local, replace: false)
        XCTAssertEqual(result.services?.map(\.title), ["Local A", "Remote C", "D"])
        XCTAssertEqual(result.templateBinding, next)
        XCTAssertEqual(result.templateConflicts?.count, 2)
        XCTAssertThrowsError(try first.merged(into: result, replace: false))
        XCTAssertEqual(try next.merged(into: result, replace: false).services, result.services)
    }

    func testCS2TemplateExportRejectsCredentialURLs() throws {
        var store = CS01Store()
        store.resources = CS2Resources(ruleSets: [CS2RuleSet(title: "Private", url: "https://example.org/list?token=secret")])
        let template = CS2Template(title: "Export", store: store)
        XCTAssertThrowsError(try template.exportData())
        store.resources?.ruleSets[0].url = "https://example.org/list"
        let safe = CS2Template(title: "Export", store: store)
        XCTAssertEqual(try JSONDecoder().decode(CS2Template.self, from: safe.exportData()), safe)
    }

    func testCS2TopologyRealCoreValidation() async throws {
        let raw = try fixture()
        let engine = Self.graphEngine
        let group = CS2Group(title: "Base", includeAll: true)
        let strategy = CS2Strategy(title: "Fast", groupId: group.id, mode: "fastest")
        let chain = CS2Chain(title: "Chain", hops: [CS2Hop(groupId: group.id), CS2Hop(groupId: group.id)])
        var policy = CS01Policy()
        policy.topology = CS2Topology(groups: [group], strategies: [strategy], chains: [chain])
        policy.services = [CS2ServicePolicy(title: "Use chain", values: ["example.test"], outbound: "cs2-chain-" + chain.id.uuidString)]
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        let json = try XCTUnwrap(result.json)
        XCTAssertTrue(json.contains("cs2-strategy-" + strategy.id.uuidString))
        XCTAssertTrue(json.contains("cs2-chain-" + chain.id.uuidString))
        let validated = try await LocalGeneratorEngine.validateGraph(json, query: query)
        XCTAssertEqual(validated, true)
    }


    func testCS2AggregateSourcesPreserveRegistryAndProvenance() async throws {
        let first = CS01SourceDescriptor(id: UUID(), url: "", pasted: try fixture(), fetch: [:])
        let second = CS01SourceDescriptor(id: UUID(), url: "", pasted: try fixture(), fetch: [:])
        var settings = CS01Settings()
        settings.select(first)
        settings.otherSources = [second]
        let members = [first.id, second.id]
        let raw = try await Self.graphEngine.aggregateInput(members, settings: settings, variables: env, query: query, fresh: false)
        let result = try await Self.graphEngine.execute(variables: env, subscription: raw, query: query, preview: true)
        let rows = try XCTUnwrap(result.catalog)
        XCTAssertEqual(Set(rows.compactMap(\.aggregateSourceID)), Set(members.map(\.uuidString)))
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        let combined = CS01SourceDescriptor(id: UUID(), url: "", pasted: raw, fetch: [:], aggregateSources: members)
        settings.select(combined)
        XCTAssertEqual(settings.active.aggregateSources, members)
        XCTAssertNil(settings.removeSource(first.id))
        XCTAssertEqual(try JSONDecoder().decode(CS01Settings.self, from: JSONEncoder().encode(settings)).active.aggregateSources, members)
        XCTAssertNotNil(settings.removeSource(combined.id))
        XCTAssertNotNil(settings.removeSource(first.id))
    }

    #if DEBUG
    func testCS012WorkspaceOccurrencePolicy() async throws {
        let raw = try fixture()
        var settings = CS01Settings()
        settings.pastedSubscription = raw
        settings.variables = env
        settings.query = query
        let session = CS01Session()
        defer {
            for prefix in ["cs01-","snapshot-","graph-"] {
                if let file = try? LocalGeneratorEngine.privateStorageURL(prefix+settings.sourceID.uuidString+".json") { try? FileManager.default.removeItem(at:file) }
            }
        }
        await session.load(sourceID:settings.sourceID,url:"",pasted:raw,variables:env,query:query,refresh:true)
        XCTAssertTrue(session.ready)
        var recipe = LocalGeneratorView.RefreshRecipe(sourceID:settings.sourceID,query:query,variables:env)
        let before = try session.applicationSignature(for: recipe)
        recipe.appliedSignature = before
        XCTAssertFalse(recipe.needsApply(before))
        let unrelated = LocalGeneratorView.RefreshRecipe(sourceID:UUID(),query:query,variables:env)
        XCTAssertThrowsError(try session.applicationSignature(for: unrelated))
        let four = try six(session.rows)
        _ = try XCTUnwrap(four.first{$0.profileTechnical != true})
        let occurrence = try XCTUnwrap(four.first{$0.profileTechnical == true})
        var store = session.store
        store.setManual(.init(enabled:false),for:occurrence)
        let ok = await session.apply(store)
        XCTAssertTrue(ok)
        let after = try session.applicationSignature(for: recipe)
        XCTAssertNotEqual(before, after)
        XCTAssertTrue(recipe.needsApply(after))
    }
    #endif
}
#endif
