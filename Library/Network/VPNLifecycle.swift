import CryptoKit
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
        log.notice("stage=\(stage, privacy: .public) pid=\(getpid()) uptime=\(ProcessInfo.processInfo.systemUptime) op=\(operation ?? "-", privacy: .public) at=\(attempt ?? "-", privacy: .public)")
    }
}

enum VPNRecoveryDecision {
    static func allows(_ error: NSError, issued: Bool, status: NEVPNStatus?) -> Bool {
        guard status == .disconnected else { return false }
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
