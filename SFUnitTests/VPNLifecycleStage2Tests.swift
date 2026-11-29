import Darwin
import Foundation
import Network
import NetworkExtension
import XCTest
@testable import Library

final class VPNLifecycleStage2Tests: XCTestCase {
    @MainActor
    func testUnregisteredIntentWaitsForExactConnectionWithoutDashboard() async throws {
        let target = NSObject()
        let other = NSObject()
        var status = NEVPNStatus.connected
        var stops = 0
        try await VPNStopObservation.wait(object: target, status: { status }, request: {
            stops += 1
            status = .disconnecting
            NotificationCenter.default.post(name: .NEVPNStatusDidChange, object: other)
            Task { @MainActor in
                status = .disconnected
                NotificationCenter.default.post(name: .NEVPNStatusDidChange, object: target)
            }
        })
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(status, .disconnected)
        try await VPNStopObservation.wait(object: target, status: { status }, request: { XCTFail("duplicate stop") })
    }

    @MainActor
    func testAlreadyDisconnectingDoesNotIssueOrClaimAnotherStop() async {
        do {
            try await VPNStopObservation.wait(object: NSObject(), status: { .disconnecting },
                                              request: { XCTFail("duplicate stop") }, timeoutNanoseconds: 0)
            XCTFail("A pending stop cannot report success")
        } catch { XCTAssertEqual((error as NSError).domain, "ExtensionProfile.Stop") }
    }

    func testDiagnosticSingleAttemptSuppressesRecovery() {
        let error = NSError(domain: "ExtensionProfile.Start", code: 5)
        XCTAssertTrue(VPNRecoveryDecision.allows(error, issued: true, status: .disconnected))
        XCTAssertFalse(VPNRecoveryDecision.allows(error, issued: true, status: .disconnected, diagnosticSingleAttempt: true))
        let stale = NSError(domain: NEVPNErrorDomain, code: NEVPNError.configurationStale.rawValue,
                            userInfo: ["VPNStartStage": "startVPNTunnel"])
        XCTAssertFalse(VPNRecoveryDecision.allows(stale, issued: false, status: .disconnected, diagnosticSingleAttempt: true))
    }

    func testFieldFailureCanRecoverOnlyOwnedDisconnectedAttempt() {
        let field = NSError(domain: "ExtensionProfile.Start", code: 5)
        XCTAssertTrue(VPNRecoveryDecision.allows(field, issued: true, status: .disconnected))
        for status in [NEVPNStatus.invalid, .connecting, .connected, .reasserting, .disconnecting] {
            XCTAssertFalse(VPNRecoveryDecision.allows(field, issued: true, status: status))
        }
        XCTAssertFalse(VPNRecoveryDecision.allows(field, issued: false, status: .disconnected))
        XCTAssertFalse(VPNRecoveryDecision.allows(NSError(domain: "ExtensionProfile.Preferences", code: 1), issued: false, status: .disconnected))
        let stale = NSError(domain: NEVPNErrorDomain, code: NEVPNError.configurationStale.rawValue,
                            userInfo: ["VPNStartStage": "startVPNTunnel"])
        XCTAssertTrue(VPNRecoveryDecision.allows(stale, issued: false, status: .disconnected))
    }

    func testReloadAcknowledgesOnlyThisAppliedRequest() throws {
        let id = UUID()
        let options = ["configContent": "fixture" as NSString]
        let data = try VPNReloadIPC.request(options, id: id, expectedRevision: "abc")
        let request = try PropertyListDecoder().decode(VPNReloadIPC.Request.self, from: data)
        XCTAssertEqual(request.id, id)
        XCTAssertEqual(request.expectedRevision, "abc")
        XCTAssertEqual(try ExtensionStartOptions.decode(request.payload)["configContent"] as? String, "fixture")
        XCTAssertNil(try ExtensionStartOptions.decode(data)["configContent"])
        func reply(_ id: UUID, _ error: String? = nil) throws -> Data { try JSONEncoder().encode(VPNReloadIPC.Reply(id: id, error: error)) }
        for data in [nil, Data(), Data([1]), try reply(UUID()), try reply(id, "apply failed")] as [Data?] {
            XCTAssertThrowsError(try VPNReloadIPC.verify(data, id: id))
        }
        XCTAssertNoThrow(try VPNReloadIPC.verify(reply(id), id: id))
    }

    func testProviderRoutesReceiptAndExplicitlyRejectsReloadAfterStop() async throws {
        // NEProvider cannot be instantiated from the host's XCTest process.
        // Use exactly the production callback adapter and protocol router.
        let id = UUID()
        let message = Data((VPNStartReceipt.prefix + id.uuidString).utf8)
        let receiptReturned = expectation(description: "receipt callback")
        receiptReturned.assertForOverFulfill = true
        VPNProviderMessageRouter.respond(to: message, completion: { receipt in
            defer { receiptReturned.fulfill() }
            do {
                let result = try VPNStartReceipt.decodeReply(receipt)
                XCTAssertNil(result.attempt)
                XCTAssertEqual(result.group, "fixture")
            } catch { XCTFail("Invalid receipt: \(error)") }
        }, handler: { bytes in
            await VPNProviderMessageRouter.handle(bytes, readReceipt: { actualID in
                XCTAssertEqual(actualID, id)
                return VPNStartReceipt(operation: nil, attempt: nil, group: "fixture", stages: [])
            }, changeNode: {
                XCTFail("Receipt must not change node")
                throw CancellationError()
            }, apply: { _, _ in XCTFail("Receipt must not reload") })
        })
        await fulfillment(of: [receiptReturned], timeout: 10)

        let data = try VPNReloadIPC.request(["configContent": "{}" as NSString], id: id)
        let reloadReturned = expectation(description: "versioned reload rejection callback")
        reloadReturned.assertForOverFulfill = true
        VPNProviderMessageRouter.respond(to: data, completion: { answer in
            defer { reloadReturned.fulfill() }
            guard let answer else { return XCTFail("Provider lost versioned reply") }
            do {
                let rejected = try JSONDecoder().decode(VPNReloadIPC.Reply.self, from: answer)
                XCTAssertEqual(rejected.id, id)
                XCTAssertEqual(rejected.error, "VPN service is stopped")
            } catch { XCTFail("Invalid reload reply: \(error)") }
        }, handler: { bytes in
            await VPNProviderMessageRouter.handle(bytes, readReceipt: { _ in
                XCTFail("Reload must not be decoded as receipt")
                return VPNStartReceipt(operation: nil, attempt: nil, group: "", stages: [])
            }, changeNode: {
                XCTFail("Reload must not change node")
                throw CancellationError()
            }, apply: { options, request in
                XCTAssertEqual(options["configContent"] as? String, "{}")
                XCTAssertEqual(request?.id, id)
                throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: "VPN service is stopped"])
            })
        })
        await fulfillment(of: [reloadReturned], timeout: 10)
    }

    func testProviderMessageRouterDoesNotReloadForWidgetControl() async throws {
        let data = Data("{\"lxControl\":\"changeNode\",\"version\":1}".utf8)
        let reply = await VPNProviderMessageRouter.handle(data, readReceipt: { _ in
            XCTFail("Unexpected receipt")
            return VPNStartReceipt(operation: nil, attempt: nil, group: "", stages: [])
        }, changeNode: {
            (previousNode: "old", selectedNode: "new")
        }, apply: { _, _ in XCTFail("Widget control must not reload VPN") })
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(reply)) as? [String: Any])
        XCTAssertEqual(object["ok"] as? Bool, true)
        XCTAssertEqual(object["selectedNode"] as? String, "new")
    }

    #if os(iOS)
    func testSharedReloadConsumesExactRequestOnceAndReturnsApplyResult() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let data = try VPNReloadIPC.request(["configContent": "{}" as NSString], id: id, expectedRevision: "abc")
        try VPNSharedReload.stage(data, id: id, in: dir)
        XCTAssertThrowsError(try VPNSharedReload.stage(data, id: id, in: dir))
        var applied = 0
        XCTAssertTrue(try VPNSharedReload.consume(in: dir) { options, request in
            applied += 1
            XCTAssertEqual(request.id, id)
            XCTAssertEqual(request.expectedRevision, "abc")
            XCTAssertEqual(options["configContent"] as? String, "{}")
        })
        XCTAssertFalse(try VPNSharedReload.consume(in: dir) { _, _ in XCTFail("duplicate apply") })
        XCTAssertEqual(applied, 1)
        XCTAssertNoThrow(try VPNReloadIPC.verify(VPNSharedReload.finish(id: id, in: dir), id: id))
        XCTAssertNil(try VPNSharedReload.finish(id: id, in: dir))
    }

    func testSharedReloadFailureExpiryAndCancellationNeverClaimSuccess() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date()
        for mode in 0..<3 {
            let id = UUID()
            let data = try VPNReloadIPC.request(["configContent": "{}" as NSString], id: id, expectedRevision: "abc")
            try VPNSharedReload.stage(data, id: id, in: dir, now: now)
            if mode == 0 {
                XCTAssertTrue(try VPNSharedReload.consume(in: dir, now: now) { _, _ in throw CancellationError() })
                XCTAssertThrowsError(try VPNReloadIPC.verify(VPNSharedReload.finish(id: id, in: dir), id: id))
            } else if mode == 1 {
                XCTAssertTrue(try VPNSharedReload.consume(in: dir, now: now.addingTimeInterval(31)) { _, _ in XCTFail("expired apply") })
                XCTAssertThrowsError(try VPNReloadIPC.verify(VPNSharedReload.finish(id: id, in: dir), id: id))
            } else {
                XCTAssertNil(try VPNSharedReload.finish(id: id, in: dir))
                XCTAssertFalse(try VPNSharedReload.consume(in: dir) { _, _ in XCTFail("cancelled apply") })
            }
        }
    }
    #endif

    func testConcurrentServiceMutationsCompleteInWholeTransactions() async throws {
        let queue = VPNServiceQueue()
        var sequence: [Int] = []
        try await withThrowingTaskGroup(of: Void.self) { group in
            for value in 0..<16 {
                group.addTask { try await queue.perform { sequence.append(value); sequence.append(value) } }
            }
            try await group.waitForAll()
        }
        XCTAssertEqual(Set(sequence), Set(0..<16))
        XCTAssertEqual(sequence.count, 32)
        for offset in stride(from: 0, to: sequence.count, by: 2) { XCTAssertEqual(sequence[offset], sequence[offset + 1]) }
    }

    func testStopBeforeFirstPathWakesWaiterAndNewSessionOwnsItsMonitor() async throws {
        let owner = VPNPathMonitorOwner()
        var cancels = 0
        let first = VPNPathRegistration { cancels += 1 }
        XCTAssertTrue(owner.install(first, monitor: NWPathMonitor()))
        let waiter = Task.detached { try first.waitForFirstUpdate() }
        owner.closeMonitor(stoppingSession: true)
        do { try await waiter.value; XCTFail("cancelled monitor reported ready") } catch is CancellationError { }
        first.cancel()
        XCTAssertEqual(cancels, 1)
        XCTAssertFalse(owner.install(VPNPathRegistration {}, monitor: NWPathMonitor()))
        owner.beginSession()
        let next = VPNPathRegistration {}
        XCTAssertTrue(owner.install(next, monitor: NWPathMonitor()))
        next.delivered()
        try next.waitForFirstUpdate()
        owner.closeMonitor()
        XCTAssertNil(owner.currentMonitor)
    }

    func testClosedTUNDescriptorCannotBeHandedToLibbox() throws {
        let fd = open("/dev/null", O_RDONLY)
        XCTAssertGreaterThanOrEqual(fd, 0)
        XCTAssertTrue(TUNSettingsReuseState.isOpen(fd))
        XCTAssertEqual(close(fd), 0)
        XCTAssertFalse(TUNSettingsReuseState.isOpen(fd))
        XCTAssertFalse(TUNSettingsReuseState.isOpen(-1))
    }

    func testActivationFingerprintJoinsHostAndNestedProviderAcrossOneInstallation() {
        let host = URL(fileURLWithPath: "/install-A/YC.app")
        let provider = host.appendingPathComponent("PlugIns/Tunnel.appex")
        XCTAssertEqual(VPNActivationTrace.imageToken(host), VPNActivationTrace.imageToken(provider))
        XCTAssertNotEqual(VPNActivationTrace.imageToken(host), VPNActivationTrace.imageToken(URL(fileURLWithPath: "/install-B/YC.app")))
    }
}
