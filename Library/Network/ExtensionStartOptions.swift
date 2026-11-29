import CryptoKit
import Darwin
import Foundation

enum ExtensionStartOptions {
    static let snapshotFileName = "start_options.plist"
    static let lastGoodSnapshotFileName = "last_good_start_options.plist"
    static let expectedRevisionKey = "expectedDesiredSnapshotRevision"
    private static let snapshotWriteLock = NSLock()

    static func persistable(_ options: [String: NSObject]) -> [String: NSObject] {
        var value = options
        for key in ["diagnosticOperationID", "diagnosticSessionID", "diagnosticAttemptID", expectedRevisionKey] {
            value.removeValue(forKey: key)
        }
        return value
    }

    static func encode(_ options: [String: NSObject]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: options, format: .binary, options: 0)
    }

    static func decode(_ data: Data) throws -> [String: NSObject] {
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let options = plist as? [String: NSObject] else {
            throw NSError(domain: "ExtensionStartOptions", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Invalid start options payload",
            ])
        }
        return options
    }

    private static func readSnapshotData(from url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    static func readSnapshot(from url: URL) throws -> [String: NSObject]? {
        try readSnapshotData(from: url).map(decode)
    }

    private static func revision(of bytes: Data?) -> String {
        guard let bytes else { return "absent" }
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    static func revision(at url: URL) throws -> String {
        revision(of: try readSnapshotData(from: url))
    }

    private enum Expected {
        case contents([String: NSObject]?)
        case revision(String)
    }

    // Called by the provider after it starts the effective configuration.
    // A newer user edit wins even when the app cannot receive the provider's reply.
    static func commitSuccessfulStart(_ options: [String: NSObject], to url: URL) throws -> Bool {
        guard let expected = options[expectedRevisionKey] as? String,
              let op = options["diagnosticOperationID"] as? String, UUID(uuidString: op) != nil,
              let attempt = options["diagnosticAttemptID"] as? String, UUID(uuidString: attempt) != nil
        else { return false }
        try writeSnapshot(persistable(options), to: url, expected: .revision(expected))
        return true
    }

    /// Compare-and-write the complete start-options snapshot under a cross-process
    /// advisory lock. The lock file is stable while the snapshot itself is replaced
    /// atomically, so the app and Packet Tunnel cannot race a stale rollback.
    static func writeSnapshot(
        _ options: [String: NSObject],
        to url: URL,
        expectedCurrent: [String: NSObject]?
    ) throws {
        try writeSnapshot(options, to: url, expected: .contents(expectedCurrent))
    }

    static func writeSnapshot(_ options: [String: NSObject], to url: URL, expectedRevision: String) throws {
        try writeSnapshot(options, to: url, expected: .revision(expectedRevision))
    }

    private static func writeSnapshot(_ options: [String: NSObject], to url: URL, expected: Expected) throws {
        // POSIX record locks serialize processes, but two callers in the same
        // process share a lock owner.
        snapshotWriteLock.lock()
        defer { snapshotWriteLock.unlock() }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let lockURL = url.appendingPathExtension("lock")
        let descriptor = Darwin.open(lockURL.path, O_CREAT | O_RDWR, mode_t(0o600))
        guard descriptor >= 0 else {
            throw posixError("open snapshot lock")
        }
        defer { _ = Darwin.close(descriptor) }

        // Swift imports Darwin.flock as the POSIX lock *structure*, not the
        // flock(2) function. Use the supported fcntl record-lock API instead.
        var recordLock = Darwin.flock()
        recordLock.l_type = Int16(F_WRLCK)
        recordLock.l_whence = Int16(SEEK_SET)
        recordLock.l_start = 0
        recordLock.l_len = 0
        guard Darwin.fcntl(descriptor, F_SETLKW, &recordLock) != -1 else {
            throw posixError("lock snapshot")
        }
        defer {
            recordLock.l_type = Int16(F_UNLCK)
            _ = Darwin.fcntl(descriptor, F_SETLK, &recordLock)
        }

        let bytes = try readSnapshotData(from: url)
        let current = try bytes.map(decode)
        if let current, dictionariesEqual(current, options) { return }
        let expectedMatches: Bool
        switch expected {
        case .contents(let target):
            if let current {
                expectedMatches = dictionariesEqual(current, target)
            } else {
                expectedMatches = target == nil
            }
        case .revision(let target):
            expectedMatches = revision(of: bytes) == target
        }

        guard expectedMatches else {
            throw NSError(domain: "ExtensionStartOptions.Snapshot", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Desired VPN configuration changed concurrently; refusing to overwrite a newer snapshot.",
            ])
        }

        try encode(options).write(to: url, options: .atomic)
    }

    private static func dictionariesEqual(
        _ lhs: [String: NSObject],
        _ rhs: [String: NSObject]?
    ) -> Bool {
        guard let rhs else { return false }
        return NSDictionary(dictionary: lhs).isEqual(NSDictionary(dictionary: rhs))
    }

    private static func posixError(_ operation: String) -> NSError {
        let code = errno
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [
            NSLocalizedDescriptionKey: "\(operation) failed (errno \(code)).",
        ])
    }
}

/// Active identity comes from the actual startTunnel callback. A missing app ID
/// denotes an external start (Widget, On Demand or Settings).
struct VPNStartReceipt: Codable {
    static let prefix = "sfi.start.receipt/"
    let operation: String?
    let attempt: String?
    let group: String
    let stages: [String]

    enum ReplyError: Error, Equatable { case noData, empty, tooLarge, invalidReceipt }

    static func decodeReply(_ data: Data?) throws -> Self {
        guard let data else { throw ReplyError.noData }
        guard !data.isEmpty else { throw ReplyError.empty }
        guard data.count <= 16384 else { throw ReplyError.tooLarge }
        guard let receipt = try? JSONDecoder().decode(Self.self, from: data) else { throw ReplyError.invalidReceipt }
        return receipt
    }

    func matches(operation requested: String, issued: String) -> Bool {
        operation == requested && attempt == issued
    }
}
