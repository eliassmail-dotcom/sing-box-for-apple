import XCTest
@testable import ApplicationLibrary

/// The Corp card must stay profile-agnostic: every transition is derived
/// from the user-configured binding, never from hard-coded profile names.
final class CorpProfileBindingTests: XCTestCase {
    private let binding = CorpProfileBinding(corpProfileID: 10, regularProfileID: 20)

    // MARK: Configuration

    func testUnconfiguredWhenSidesAreMissingOrEqual() {
        XCTAssertFalse(CorpProfileBinding(corpProfileID: -1, regularProfileID: 20).isConfigured)
        XCTAssertFalse(CorpProfileBinding(corpProfileID: 10, regularProfileID: -1).isConfigured)
        XCTAssertFalse(CorpProfileBinding(corpProfileID: 0, regularProfileID: 20).isConfigured)
        XCTAssertFalse(CorpProfileBinding(corpProfileID: 20, regularProfileID: 20).isConfigured)
        XCTAssertTrue(binding.isConfigured)
    }

    func testUnconfiguredBindingHasNoStateAndNoTarget() {
        let unconfigured = CorpProfileBinding(corpProfileID: -1, regularProfileID: -1)
        XCTAssertNil(unconfigured.state(selectedProfileID: 10))
        XCTAssertNil(unconfigured.state(selectedProfileID: 99))
        XCTAssertNil(unconfigured.toggleTarget(selectedProfileID: 10))
    }

    // MARK: State

    func testStateFollowsActiveProfile() {
        XCTAssertEqual(binding.state(selectedProfileID: 10), .on)
        XCTAssertEqual(binding.state(selectedProfileID: 20), .off)
        XCTAssertEqual(binding.state(selectedProfileID: 30), .unbound)
    }

    // MARK: Toggle target

    func testToggleFromOnSwitchesToRegular() {
        XCTAssertEqual(binding.toggleTarget(selectedProfileID: 10), 20)
    }

    func testToggleFromOffOrUnboundSwitchesToCorp() {
        XCTAssertEqual(binding.toggleTarget(selectedProfileID: 20), 10)
        XCTAssertEqual(binding.toggleTarget(selectedProfileID: 30), 10)
    }

    // MARK: Validation against live profile list

    func testValidationKeepsBindingOnlyWhileBothProfilesExist() {
        XCTAssertNil(binding.validated(availableProfileIDs: []))
        XCTAssertNil(binding.validated(availableProfileIDs: [10]))
        XCTAssertNil(binding.validated(availableProfileIDs: [20]))
        XCTAssertNil(binding.validated(availableProfileIDs: [10, 30, 40]))
        XCTAssertEqual(binding.validated(availableProfileIDs: [10, 20, 30]), binding)
    }

    func testUnconfiguredBindingNeverValidates() {
        let unconfigured = CorpProfileBinding(corpProfileID: -1, regularProfileID: 20)
        XCTAssertNil(unconfigured.validated(availableProfileIDs: [-1, 20]))
    }
}
