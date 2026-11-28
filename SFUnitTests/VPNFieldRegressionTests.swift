import Foundation
import NetworkExtension
import XCTest
@testable import Library

final class VPNFieldRegressionTests: XCTestCase {
    func testTwentyOneMillisecondConnectingBetweenPolls() {
        var state = VPNStartupWaitPolicy(startedAt: 10)
        XCTAssertFalse(state.shouldFail(status: .disconnected, now: 10))
        state.observe(.connecting, at: 10.002)
        state.observe(.disconnected, at: 10.023)
        XCTAssertFalse(state.shouldFail(status: .disconnected, now: 10.25))
        XCTAssertFalse(state.shouldFail(status: .disconnected, now: 10.75))
        XCTAssertTrue(state.shouldFail(status: .disconnected, now: 11))
    }

    func testEarlierAttemptProgressCannotShortenFreshStart() {
        var state = VPNStartupWaitPolicy(startedAt: 20)
        state.observe(.connecting, at: 19)
        state.observe(.disconnected, at: 19.02)
        XCTAssertFalse(state.shouldFail(status: .disconnected, now: 20))
        XCTAssertFalse(state.shouldFail(status: .disconnected, now: 21))
        XCTAssertTrue(state.shouldFail(status: .disconnected, now: 26))
    }

    func testPassiveAlertOnlyForSameUnmanagedStart() {
        var alert = VPNDisconnectAlertObservation()
        XCTAssertNil(alert.update(.connecting, unmanagedGeneration: nil))
        XCTAssertNil(alert.update(.disconnected, unmanagedGeneration: 1))
        XCTAssertNil(alert.update(.connecting, unmanagedGeneration: 1))
        XCTAssertNil(alert.update(.disconnected, unmanagedGeneration: 2))
        XCTAssertNil(alert.update(.connecting, unmanagedGeneration: 2))
        XCTAssertEqual(alert.update(.disconnected, unmanagedGeneration: 2), 2)
        XCTAssertNil(alert.update(.disconnected, unmanagedGeneration: 2))
        XCTAssertNil(alert.update(.connecting, unmanagedGeneration: 2))
        XCTAssertNil(alert.update(.connected, unmanagedGeneration: 2))
        XCTAssertNil(alert.update(.disconnected, unmanagedGeneration: 2))
    }

    private func request(_ config: String, revision: String) -> [String: NSObject] {
        ["configContent": config as NSString,
         "diagnosticOperationID": UUID().uuidString as NSString, "diagnosticAttemptID": UUID().uuidString as NSString,
         "diagnosticSessionID": UUID().uuidString as NSString, ExtensionStartOptions.expectedRevisionKey: revision as NSString]
    }

    func testSuccessfulProviderCommitsWithoutHostReplyAndProtectsNewerEdits() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent(ExtensionStartOptions.snapshotFileName)
        let first = request("first", revision: try ExtensionStartOptions.revision(at: url))
        XCTAssertFalse(try ExtensionStartOptions.commitSuccessfulStart(["configContent": "external" as NSString], to: url))
        XCTAssertTrue(try ExtensionStartOptions.commitSuccessfulStart(first, to: url))
        XCTAssertTrue(try ExtensionStartOptions.commitSuccessfulStart(first, to: url))
        let saved = try XCTUnwrap(ExtensionStartOptions.readSnapshot(from: url))
        XCTAssertEqual(Set(saved.keys), ["configContent"])
        XCTAssertEqual(saved["configContent"] as? String, "first")
        let second = request("second", revision: try ExtensionStartOptions.revision(at: url))
        try ExtensionStartOptions.writeSnapshot(["configContent": "new edit" as NSString], to: url, expectedCurrent: saved)
        XCTAssertThrowsError(try ExtensionStartOptions.commitSuccessfulStart(second, to: url))
        XCTAssertEqual(try ExtensionStartOptions.readSnapshot(from: url)?["configContent"] as? String, "new edit")
    }

    func testOnlyOneOfTwoDifferentCandidatesCanUseTheSameRevision() async throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: parent) }
        let url = parent.appendingPathComponent(ExtensionStartOptions.snapshotFileName)
        let revision = try ExtensionStartOptions.revision(at: url)
        let winners = await withTaskGroup(of: Bool.self) { group in
            for config in ["one", "two"] {
                group.addTask {
                    let options: [String: NSObject] = [
                        "configContent": config as NSString, ExtensionStartOptions.expectedRevisionKey: revision as NSString,
                        "diagnosticOperationID": UUID().uuidString as NSString, "diagnosticAttemptID": UUID().uuidString as NSString
                    ]
                    return (try? ExtensionStartOptions.commitSuccessfulStart(options, to: url)) == true
                }
            }
            var count = 0
            for await success in group where success { count += 1 }
            return count
        }
        XCTAssertEqual(winners, 1)
    }

    func testReceiptDistinguishesNoDataFromMalformedAndValidReply() throws {
        let cases: [(Data?, VPNStartReceipt.ReplyError)] = [
            (nil, .noData), (Data(), .empty), (Data([1]), .invalidReceipt), (Data(repeating: 0, count: 16385), .tooLarge)
        ]
        for (data, expected) in cases {
            XCTAssertThrowsError(try VPNStartReceipt.decodeReply(data)) { XCTAssertEqual($0 as? VPNStartReceipt.ReplyError, expected) }
        }
        let receipt = VPNStartReceipt(operation: "op", attempt: "attempt", group: "group.example", stages: [])
        XCTAssertTrue(try VPNStartReceipt.decodeReply(JSONEncoder().encode(receipt)).matches(operation: "op", issued: "attempt"))
    }

    func testSharedTimelineConfirmsOnlyTheExactAttemptAndBuild() {
        func event(_ process: String, _ stage: String, _ attempt: String, _ build: String = "56") -> DiagnosticsLog.Event {
            DiagnosticsLog.Event(id: UUID().uuidString, ts: 0, process: process, session: "test", build: build,
                                 operation: "op", attempt: attempt, stage: stage, result: "PASS",
                                 errorDomain: nil, errorCode: nil, durationMs: nil, details: nil)
        }
        let events = [
            event("APP", "vpn.session.connected", "first"), event("APP", "vpn.session.connected", "recovery"),
            event("TUNNEL", "tunnel.start.completed", "first", "55"), event("TUNNEL", "tunnel.start.completed", "recovery")
        ]
        XCTAssertEqual(DiagnosticsLog.startAttributions(in: events, build: "56"), [
            "vpn session op=op attempted=first source=unobserved", "vpn session op=op attempted=recovery source=tunnelCompleted"
        ])
    }
}
