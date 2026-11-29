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
        let provider = ExtensionProvider()
        let id = UUID()
        let message = Data((VPNStartReceipt.prefix + id.uuidString).utf8)
        let base: NETunnelProvider = provider
        let receiptReturned = expectation(description: "NetworkExtension receipt callback")
        receiptReturned.assertForOverFulfill = true
        base.handleAppMessage(message) { receipt in
            defer { receiptReturned.fulfill() }
            do { XCTAssertNil(try VPNStartReceipt.decodeReply(receipt).attempt) }
            catch { XCTFail("Invalid receipt: \(error)") }
        }
        await fulfillment(of: [receiptReturned], timeout: 10)
        let data = try VPNReloadIPC.request(["configContent": "{}" as NSString], id: id)
        let reloadReturned = expectation(description: "NetworkExtension reload callback")
        reloadReturned.assertForOverFulfill = true
        base.handleAppMessage(data) { answer in
            defer { reloadReturned.fulfill() }
            guard let answer else { return XCTFail("Provider lost versioned reply") }
            do {
                let rejected = try JSONDecoder().decode(VPNReloadIPC.Reply.self, from: answer)
                XCTAssertEqual(rejected.id, id)
                XCTAssertNotNil(rejected.error)
            } catch { XCTFail("Invalid reload reply: \(error)") }
        }
        await fulfillment(of: [reloadReturned], timeout: 10)
    }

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
