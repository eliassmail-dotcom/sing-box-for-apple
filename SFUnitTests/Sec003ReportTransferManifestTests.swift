#if os(iOS)
import XCTest
@testable import ApplicationLibrary

/// sec003: a report manifest arrives from another process through an
/// application service; file names must stay inside the staging directory.
final class Sec003ReportTransferManifestTests: XCTestCase {
    private func manifest(_ names: [String], totalBytes: UInt64? = nil) -> ReportTransferManifest {
        let files = names.map { ReportTransferManifestFile(name: $0, size: 1) }
        return ReportTransferManifest(
            reportType: .crash,
            timestamp: 0,
            totalBytes: totalBytes ?? UInt64(files.count),
            files: files
        )
    }

    func testPlainNamesAreAccepted() throws {
        let names = try manifest(["metadata.json", "go.log", "native.log", "hang.json"]).validatedFileNames()
        XCTAssertEqual(names, ["metadata.json", "go.log", "native.log", "hang.json"])
    }

    func testTraversalAndSeparatorNamesAreRejected() {
        for name in ["../evil", "..", ".", "a/b", "a\\b", "C:evil", "", "/etc/passwd", "evil\u{0000}.log", "a\u{001F}b"] {
            XCTAssertThrowsError(try manifest([name]).validatedFileNames(), "must reject \(name.debugDescription)")
        }
    }

    func testDuplicatesAndEmptyManifestAreRejected() {
        XCTAssertThrowsError(try manifest(["metadata.json", "metadata.json"]).validatedFileNames())
        XCTAssertThrowsError(try manifest([]).validatedFileNames())
    }

    func testTooManyFilesAreRejected() {
        let name = { (index: Int) in "file-\(index).log" }
        let limit = ReportTransferLimits.maximumFiles
        XCTAssertNoThrow(try manifest((0..<limit).map(name)).validatedFileNames())
        XCTAssertThrowsError(try manifest((0..<(limit + 1)).map(name)).validatedFileNames())
    }

    func testTotalBytesLimit() {
        XCTAssertLessThanOrEqual(ReportTransferLimits.maximumTotalBytes, 64 * 1024 * 1024)
        XCTAssertGreaterThan(ReportTransferLimits.maximumTotalBytes, 0)
        XCTAssertGreaterThan(ReportTransferLimits.maximumFiles, 0)
    }
}
#endif
