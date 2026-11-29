#if os(iOS)
import CoreGraphics
import XCTest
@testable import ApplicationLibrary

final class XVEdgeSwipePolicyTests: XCTestCase {
    func testOnlyRightwardHorizontalDragStartingAtLeftEdgeIsEligible() {
        XCTAssertEqual(XVEdgeSwipePolicy.distance(startX: 4, translation: CGSize(width: 75, height: 10)), 75)
        XCTAssertEqual(XVEdgeSwipePolicy.distance(startX: 25, translation: CGSize(width: 200, height: 0)), 0)
        XCTAssertEqual(XVEdgeSwipePolicy.distance(startX: 4, translation: CGSize(width: 25, height: 100)), 0)
        XCTAssertEqual(XVEdgeSwipePolicy.distance(startX: 4, translation: CGSize(width: -150, height: 0)), 0)
    }

    func testShortDragCancelsAndDeliberateOrFastSwipeReturns() {
        XCTAssertFalse(XVEdgeSwipePolicy.shouldReturn(startX: 5, translation: CGSize(width: 22, height: 0), projectedX: 250))
        XCTAssertFalse(XVEdgeSwipePolicy.shouldReturn(startX: 5, translation: CGSize(width: 60, height: 5), projectedX: 90))
        XCTAssertTrue(XVEdgeSwipePolicy.shouldReturn(startX: 5, translation: CGSize(width: 112, height: 10), projectedX: 112))
        XCTAssertTrue(XVEdgeSwipePolicy.shouldReturn(startX: 5, translation: CGSize(width: 35, height: 5), projectedX: 200))
        XCTAssertFalse(XVEdgeSwipePolicy.shouldReturn(startX: 80, translation: CGSize(width: 200, height: 0), projectedX: 300))
    }
}
#endif
