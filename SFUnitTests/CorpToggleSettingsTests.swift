import XCTest
@testable import ApplicationLibrary

// CORP-001: the Corp card flips the same "corp" checkbox the local
// generator settings screen shows. These tests pin the exact checkbox
// semantics: on is "true", off is "false" or absent, and the flip always
// writes an explicit value so the settings UI and the card agree.
final class CorpToggleSettingsTests: XCTestCase {
    func testCorpDefaultsToDisabled() {
        let settings = CS01Settings()
        XCTAssertNil(settings.query["corp"])
        XCTAssertFalse(settings.corpEnabled)
    }

    func testCorpFlipMatchesManualCheckboxValues() {
        var settings = CS01Settings().withCorp(true)
        XCTAssertEqual(settings.query["corp"], "true")
        XCTAssertTrue(settings.corpEnabled)
        settings = settings.withCorp(false)
        XCTAssertEqual(settings.query["corp"], "false")
        XCTAssertFalse(settings.corpEnabled)
        // An absent key is off, exactly like the Toggle getter.
        settings.query["corp"] = nil
        XCTAssertFalse(settings.corpEnabled)
        settings = settings.withCorp(true)
        XCTAssertTrue(settings.corpEnabled)
    }

    func testCorpSettingsCodableRoundTripPreservesFlag() throws {
        var settings = CS01Settings()
        settings.query["corp"] = "true"
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(CS01Settings.self, from: data)
        XCTAssertTrue(decoded.corpEnabled)
        XCTAssertEqual(decoded.query["corp"], "true")
    }
}
