import XCTest
@testable import ApplicationLibrary

/// Dashboard migration relies on stable card IDs, not on SwiftUI view order.
final class CorpDashboardCardTests: XCTestCase {
    func testCorpIsIndependentCardImmediatelyAfterResilienceByDefault() {
        let cards = DashboardCard.defaultOrder
        let resilienceIndex = cards.firstIndex(of: .resilience)
        XCTAssertNotNil(resilienceIndex)
        XCTAssertEqual(cards.firstIndex(of: .corp), resilienceIndex.map { $0 + 1 })
        XCTAssertTrue(DashboardCard.allCases.contains(.corp))
        XCTAssertNil(DashboardCard.corp.pairGroup)
    }

    func testCorpRawValueIsStableIdentifier() {
        XCTAssertEqual(DashboardCard.corp.rawValue, "corp")
        XCTAssertEqual(DashboardCard(rawValue: "corp"), .corp)
        XCTAssertNotEqual(DashboardCard.corp.rawValue, DashboardCard.resilience.rawValue)
    }

    func testCorpGroupsIntoRowsWithOperationalCards() {
        XCTAssertTrue(DashboardCard.groupIntoRows([.strategyMode, .corp]).allSatisfy { $0.count == 1 })
        XCTAssertTrue(DashboardCard.groupIntoRows([.strategyMode, .resilience, .corp]).allSatisfy { $0.count == 1 })
    }
}
