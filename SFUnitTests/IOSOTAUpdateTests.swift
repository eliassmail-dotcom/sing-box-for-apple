#if os(iOS)
import Foundation
import XCTest
@testable import ApplicationLibrary

final class IOSOTAUpdateTests: XCTestCase {
    func testChannelURLAndIdentityValidation() throws {
        let endpoint = "https://functions.yandexcloud.net/d4example"
        let token = String(repeating: "a", count: 64)
        let c = try XCTUnwrap(IOSOTACredentials(link: endpoint + "#" + token))
        XCTAssertEqual(c.endpoint.absoluteString, endpoint)
        XCTAssertNil(IOSOTACredentials(link: "http://functions.yandexcloud.net/d4example#" + token))
        XCTAssertNil(IOSOTACredentials(link: "https://example.com/d4example#" + token))
        XCTAssertNil(IOSOTACredentials(link: endpoint + "?x=1#" + token))
        let grant = "ios-sign-personal.57.1795875000." + String(repeating: "b", count: 64)
        let feed = IOSOTAFeed(schema: 1, build: 57, version: "1.14.9", bundle: "example.vpn", team: "TEAM", group: "group.example.vpn", sha256: String(repeating: "c", count: 64), size: 100, manifestURL: URL(string: endpoint + "?action=manifest&grant=" + grant)!)
        XCTAssertTrue(feed.valid(for: c, bundleID: "example.vpn", teamID: "TEAM", appGroup: "group.example.vpn"))
        XCTAssertFalse(feed.valid(for: c, bundleID: "example.vpn", teamID: "OTHER", appGroup: "group.example.vpn"))
        XCTAssertFalse(feed.valid(for: c, bundleID: "example.vpn", teamID: "TEAM", appGroup: "group.other"))
        let install = try XCTUnwrap(feed.installationURL)
        XCTAssertEqual(install.scheme, "itms-services")
        XCTAssertEqual(URLComponents(url: install, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value, feed.manifestURL.absoluteString)
    }
}
#endif
