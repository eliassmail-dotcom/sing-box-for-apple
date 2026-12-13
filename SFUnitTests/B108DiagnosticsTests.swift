#if os(iOS)
import Foundation
import XCTest
@testable import ApplicationLibrary

final class B108DiagnosticsTests: XCTestCase {
    func testCancelledAndCompletedRunsRejectLateCallbacks() {
        var gate = DiagnosticRunGate()
        let a = gate.begin()
        XCTAssertTrue(gate.accepts(a))
        gate.end()
        XCTAssertFalse(gate.accepts(a))
        let b = gate.begin()
        XCTAssertNotEqual(a, b)
        XCTAssertFalse(gate.accepts(a))
        XCTAssertTrue(gate.accepts(b))
        gate.end()
        XCTAssertFalse(gate.accepts(b))
    }

    func testTraceInputRejectsInvalidAndCredentialURLs() {
        for url in ["", "https://", "example.org", "file:///tmp/file", "ftp://example.org", "https://user:pass@example.org", String(repeating: "a", count: 2049)] {
            XCTAssertNil(ConnectionTraceInput.validatedURL(url), url)
        }
        XCTAssertEqual(ConnectionTraceInput.serviceTargets.count, 5)
        for target in ConnectionTraceInput.serviceTargets {
            XCTAssertEqual(ConnectionTraceInput.validatedURL(target.url), target.url)
        }
        XCTAssertEqual(ConnectionTraceInput.validatedURL(" https://example.org/path "), "https://example.org/path")
        XCTAssertEqual(ConnectionTraceInput.validatedURL("http://[2001:db8::1]:80"), "http://[2001:db8::1]:80")
    }

    func testTraceBufferReplacesUpdatesEvenAtCapacity() {
        var buffer = ConnectionTraceBuffer(limit: 2)
        func stage(_ id: Int32, _ result: Int32) -> ConnectionTraceStage {
            ConnectionTraceStage(id: id, parent: 0, kind: "dns", subject: "fixture", duration: 1, result: result, error: "", attributes: [])
        }
        buffer.insert(stage(1, 0))
        buffer.insert(stage(2, 0))
        buffer.insert(stage(3, 0))
        XCTAssertTrue(buffer.truncated)
        buffer.insert(stage(1, 1))
        XCTAssertEqual(buffer.stages, [stage(1, 1), stage(2, 0)])
    }

    private func fixture() -> Connection {
        Connection(id: "fixture", inbound: "tun-in", inboundType: "tun", ipVersion: 6,
                   network: "tcp", source: "[::1]:1234", destination: "[2001:db8::1]:443",
                   domain: "Example.org", displayDestination: "example.org:443",
                   protocolName: "tls", user: "", fromOutbound: "base",
                   createdAt: Date(), closedAt: nil, upload: 0, download: 0,
                   uploadTotal: 0, downloadTotal: 0, rule: "DomainSuffix(example.org)",
                   outbound: "Smart", outboundType: "urltest", chain: ["Smart", "Russia", "node-1"])
    }

    func testConnectionSearchSupportsRouteAndAddressFields() {
        let item = fixture()
        for text in ["EXAMPLE.ORG", "outbound:smart", "rule:domainsuffix", "chain:russia", "ip:6 network:TCP", "protocol:TLS", "[2001:db8::1]:443", "destination:[2001:db8::1]:443", "example.org:443", "  ", "state:active"] {
            XCTAssertTrue(item.performSearch(text), text)
        }
    }

    func testConnectionSearchRejectsUnmatchedAndEmptyFilters() {
        let item = fixture()
        for text in ["state:closed", "network:udp", "chain:missing", "outbound:", "ip:4", "domain:example.org chain:missing"] {
            XCTAssertFalse(item.performSearch(text), text)
        }
    }
}
#endif
