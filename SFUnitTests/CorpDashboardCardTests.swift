import XCTest
@testable import ApplicationLibrary

/// Dashboard migration relies on stable card IDs, not on SwiftUI view order.
final class CorpDashboardCardTests: XCTestCase {
    func testCorpIsIndependentCardImmediatelyAfterResilienceByDefault() {
        let cards = DashboardCard.defaultOrder
        XCTAssertEqual(cards.first, .currentRoutes)
        guard let resilienceIndex = cards.firstIndex(of: .resilience) else {
            return XCTFail("Resilience card missing from Dashboard")
        }
        XCTAssertEqual(cards[resilienceIndex + 1], .corp)
        XCTAssertTrue(DashboardCard.allCases.contains(.corp))
        XCTAssertNotEqual(DashboardCard.corp.rawValue, DashboardCard.resilience.rawValue)
    }

    func testCorpIsNotPairedWithTrafficOrStatusWidgets() {
        XCTAssertNil(DashboardCard.corp.pairGroup)
        XCTAssertTrue(DashboardCard.groupIntoRows([.strategyMode, .corp]).allSatisfy {
            $0.count == 1
        })
    }

    func testCardNameSurvivesPersistence() {
        let stored = DashboardCard.corp.rawValue
        XCTAssertEqual(DashboardCard(rawValue: stored), .corp)
    }
}
