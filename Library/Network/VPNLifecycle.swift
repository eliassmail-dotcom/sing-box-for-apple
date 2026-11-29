import CryptoKit
import Darwin
import Foundation
import Network
import NetworkExtension
import os

enum VPNActivationTrace {
    private static let log = Logger(subsystem: "org.yc.vpn.lifecycle", category: "activation")

    // Both processes live under the same installed .app. Keep the path private.
    static func imageToken(_ url: URL) -> String {
        var url = url
        while url.pathComponents.count > 1 && url.pathExtension != "app" {
            url.deleteLastPathComponent()
        }
        guard url.pathExtension == "app" else { return "unknown" }
        return SHA256.hash(data: Data(url.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    static let image = imageToken(Bundle.main.bundleURL)
    static var identity: String { "pid=\(getpid()) image=\(image)" }

    // This entry can precede super.init, bundle discovery and our JSONL queue.
    static func mark(_ stage: String, operation: String? = nil, attempt: String? = nil) {
        log.notice("stage=\(stage, privacy: .public) pid=\(getpid(), privacy: .public) uptime=\(ProcessInfo.processInfo.systemUptime, privacy: .public) op=\(operation ?? "-", privacy: .public) at=\(attempt ?? "-", privacy: .public)")
    }
}

/// Local diagnostic preference: intentionally off by default; affects starts
/// initiated from this app only, not background/widget processes.
public enum VPNColdStartDiagnostics {
    public static let disableRecoveryKey = "yc.diagnostics.disableStartRecovery"
    public static var disableRecovery: Bool {
        UserDefaults.standard.bool(forKey: disableRecoveryKey)
    }
}

enum VPNRecoveryDecision {
    static func allows(_ error: NSError, issued: Bool, status: NEVPNStatus?, diagnosticSingleAttempt: Bool = false) -> Bool {
        guard !diagnosticSingleAttempt, status == .disconnected else { return false }
        if issued && error.domain == "ExtensionProfile.Start" {
            return error.code == 4 || error.code == 5
        }
        guard error.domain == NEVPNErrorDomain, error.userInfo["VPNStartStage"] as? String == "startVPNTunnel" else { return false }
        return error.code == NEVPNError.configurationStale.rawValue || error.code == NEVPNError.connectionFailed.rawValue
    }
}

@MainActor
enum VPNStopObservation {
    // Subscribe to the exact NE connection before issuing stop. App Intents
    // can have a fresh ExtensionProfile without a dashboard status observer.
    static func wait(object: AnyObject, status: () -> NEVPNStatus, request: () -> Void,
                     timeoutNanoseconds: UInt64 = 5 * NSEC_PER_SEC) async throws {
        func stopped() -> Bool {
            switch status() {
            case .disconnected, .invalid: return true
            default: return false
            }
        }
        try Task.checkCancellation()
        guard !stopped() else { return }
        var subscription: AsyncStream<Void>.Continuation!
        let updates = AsyncStream<Void>(bufferingPolicy: .bufferingNewest(1)) { subscription = $0 }
        let sink = subscription!
        let observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: object, queue: nil) { _ in
            sink.yield(())
        }
        let deadline = Task {
            do { try await Task.sleep(nanoseconds: timeoutNanoseconds) } catch { return }
            sink.finish()
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            deadline.cancel()
            sink.finish()
        }
        sink.yield(())
        if !stopped(), status() != .disconnecting { request() }
        for await _ in updates {
            try Task.checkCancellation()
            if stopped() { return }
        }
        try Task.checkCancellation()
        guard stopped() else {
            throw NSError(domain: "ExtensionProfile.Stop", code: 1, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Restart service timeout")
            ])
        }
    }
}

// One ordered transaction for service changes, including rollback. SDK and Go
// callbacks can arrive on different queues. No lock is held across Swift awaits.
final class VPNServiceQueue {
    private let queue = DispatchQueue(label: "org.yc.vpn.service")
    func perform<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    func sync<T>(_ work: () throws -> T) rethrows -> T { try queue.sync(execute: work) }
}

// A missing NE reply also denotes a transport error. Correlate a successful
// apply with the exact request. Older providers reject the envelope as it has
// no top-level configContent. Older callers retain their existing reply format.
enum VPNReloadIPC {
    struct Request: Codable {
        enum Command: String, Codable { case applyConfigurationV1 }
        let command: Command
        let id: UUID
        let expectedRevision: String?
        let payload: Data
    }

    struct Reply: Codable {
        let id: UUID
        let error: String?
    }

    static func request(_ options: [String: NSObject], id: UUID, expectedRevision: String? = nil) throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(Request(command: .applyConfigurationV1, id: id, expectedRevision: expectedRevision,
                                           payload: ExtensionStartOptions.encode(options)))
    }

    static func verify(_ data: Data?, id: UUID) throws {
        guard let data, let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.id == id else {
            throw NSError(domain: "ExtensionProfile.ConfigSync", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Туннель не подтвердил применение этой конфигурации."
            ])
        }
        if let error = reply.error {
            throw NSError(domain: "ExtensionProfile.ConfigSync", code: 3, userInfo: [NSLocalizedDescriptionKey: error])
        }
    }
}


// Go requires the first path before Start returns. A stop or replacement must
// also wake that waiter, even if Network.framework has yet to deliver any path.
final class VPNPathRegistration {
    private let condition = NSCondition()
    private var active = true
    private var received = false
    private let cancelMonitor: () -> Void

    init(cancel: @escaping () -> Void) { cancelMonitor = cancel }

    var isActive: Bool {
        condition.lock()
        defer { condition.unlock() }
        return active
    }
    func delivered() {
        condition.lock()
        received = true
        condition.broadcast()
        condition.unlock()
    }
    func cancel() {
        condition.lock()
        guard active else { condition.unlock(); return }
        active = false
        condition.broadcast()
        condition.unlock()
        cancelMonitor()
    }
    func waitForFirstUpdate() throws {
        condition.lock()
        defer { condition.unlock() }
        while active && !received { condition.wait() }
        if !active { throw CancellationError() }
    }
}

final class VPNPathMonitorOwner {
    private let lock = NSLock()
    private var stopped = false
    private var current: (VPNPathRegistration, NWPathMonitor)?

    var currentMonitor: NWPathMonitor? {
        lock.lock()
        defer { lock.unlock() }
        return current?.1
    }

    func beginSession() {
        lock.lock()
        stopped = false
        lock.unlock()
    }

    func install(_ registration: VPNPathRegistration, monitor: NWPathMonitor, start: () -> Void = {}) -> Bool {
        lock.lock()
        guard !stopped else { lock.unlock(); registration.cancel(); return false }
        let previous = current
        current = (registration, monitor)
        start()
        lock.unlock()
        previous?.0.cancel()
        return true
    }

    func closeMonitor(stoppingSession: Bool = false) {
        lock.lock()
        if stoppingSession { stopped = true }
        let previous = current
        current = nil
        lock.unlock()
        previous?.0.cancel()
    }
}


#if os(iOS)
/// The local Libbox managed-service RPC wakes the running provider. The
/// request lives in the verified shared container, never in the live desired
/// snapshot. Both sides serialize the short-lived transaction using the same
/// cross-process lock; a provider only acknowledges after apply/rollback.
enum VPNSharedReload {
    private struct Pending: Codable {
        let id: UUID
        let deadline: Date
        let bytes: Data
    }

    private static let lock = NSLock()

    private static func withLock<T>(_ directory: URL, _ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = Darwin.open(directory.appendingPathComponent("transaction.lock").path, O_CREAT | O_RDWR, mode_t(0o600))
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { _ = Darwin.close(fd) }
        var fileLock = Darwin.flock()
        fileLock.l_type = Int16(F_WRLCK)
        fileLock.l_whence = Int16(SEEK_SET)
        guard Darwin.fcntl(fd, F_SETLKW, &fileLock) != -1 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer {
            fileLock.l_type = Int16(F_UNLCK)
            _ = Darwin.fcntl(fd, F_SETLK, &fileLock)
        }
        return try body()
    }

    private static func pendingURL(_ directory: URL) -> URL {
        directory.appendingPathComponent("pending.plist")
    }

    private static func replyURL(_ directory: URL, _ id: UUID) -> URL {
        directory.appendingPathComponent("reply-\(id.uuidString).json")
    }

    private static func readPending(_ directory: URL) throws -> Pending? {
        do {
            return try PropertyListDecoder().decode(Pending.self, from: Data(contentsOf: pendingURL(directory)))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    static func directory(in shared: URL) -> URL {
        shared.appendingPathComponent("vpn-reload-ipc", isDirectory: true)
    }

    static func stage(_ bytes: Data, id: UUID, in directory: URL, now: Date = Date()) throws {
        let request = try PropertyListDecoder().decode(VPNReloadIPC.Request.self, from: bytes)
        guard request.id == id, request.expectedRevision != nil else {
            throw NSError(domain: "VPNSharedReload", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid shared reload request"])
        }
        try withLock(directory) {
            if let pending = try readPending(directory), pending.deadline > now {
                throw NSError(domain: "VPNSharedReload", code: 2, userInfo: [NSLocalizedDescriptionKey: "Another VPN configuration is being applied"])
            }
            // Remove only expired reply files from abandoned host transactions.
            for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
                if url.lastPathComponent.hasPrefix("reply-"),
                   let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   now.timeIntervalSince(date) > 300 {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            let pending = Pending(id: id, deadline: now.addingTimeInterval(30), bytes: bytes)
            try PropertyListEncoder().encode(pending).write(to: pendingURL(directory), options: .atomic)
        }
    }

    /// Called only on the provider's serialized service queue. A nil pending
    /// request means the legacy managed reload RPC was used. A staged request
    /// is consumed once, even when its application fails.
    static func consume(in directory: URL, now: Date = Date(),
                        apply: ([String: NSObject], VPNReloadIPC.Request) throws -> Void) throws -> Bool {
        try withLock(directory) {
            guard let pending = try readPending(directory) else { return false }
            defer { try? FileManager.default.removeItem(at: pendingURL(directory)) }
            let error: String?
            do {
                guard pending.deadline > now else {
                    throw NSError(domain: "VPNSharedReload", code: 3, userInfo: [NSLocalizedDescriptionKey: "VPN reload request expired"])
                }
                let request = try PropertyListDecoder().decode(VPNReloadIPC.Request.self, from: pending.bytes)
                guard request.id == pending.id, request.expectedRevision != nil else {
                    throw NSError(domain: "VPNSharedReload", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid shared reload request"])
                }
                try apply(ExtensionStartOptions.decode(request.payload), request)
                error = nil
            } catch let failure {
                error = failure.localizedDescription
            }
            try JSONEncoder().encode(VPNReloadIPC.Reply(id: pending.id, error: error))
                .write(to: replyURL(directory, pending.id), options: .atomic)
            return true
        }
    }

    /// If the RPC fails before dispatch, cancel our pending request. If the
    /// provider has begun applying it, wait for its locked transaction and
    /// consume its exact reply before the caller decides whether to rollback.
    static func finish(id: UUID, in directory: URL) throws -> Data? {
        try withLock(directory) {
            if let pending = try readPending(directory), pending.id == id {
                try FileManager.default.removeItem(at: pendingURL(directory))
            }
            let url = replyURL(directory, id)
            do {
                let bytes = try Data(contentsOf: url)
                try FileManager.default.removeItem(at: url)
                return bytes
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                return nil
            }
        }
    }
}
#endif
