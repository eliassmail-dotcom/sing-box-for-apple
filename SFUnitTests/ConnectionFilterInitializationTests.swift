import XCTest
@testable import Library

final class ConnectionFilterInitializationTests: XCTestCase {
    func testEveryInitialStateIsAppliedBeforeEvents() {
        for state in [Int32(0), Int32(1), Int32(2)] {
            var cache = ConnectionFilterCache()
            XCTAssertTrue(cache.needsApply(state))
            XCTAssertFalse(cache.needsApply(state))
        }
    }

    func testFilterChangeReappliesWithoutRepeatedWork() {
        var cache = ConnectionFilterCache()
        XCTAssertTrue(cache.needsApply(1))
        XCTAssertFalse(cache.needsApply(1))
        XCTAssertTrue(cache.needsApply(2))
        XCTAssertFalse(cache.needsApply(2))
        XCTAssertTrue(cache.needsApply(0))
        XCTAssertTrue(cache.needsApply(1))
    }
}
