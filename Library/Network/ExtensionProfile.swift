import Foundation
import Libbox
import NetworkExtension
import os
#if os(iOS)
    import FileProvider
#endif

private let logger = Logger(category: "ExtensionProfile")

// Pure observation policy: a transient disconnected status immediately after
// startVPNTunnel is not a failure. No network or background timer is introduced.
struct VPNStartupWaitPolicy {
    private let startedAt: TimeInterval
    private var disconnectedSince: TimeInterval?
    private var lastProgress: TimeInterval?

    init(startedAt: TimeInterval = -.infinity) { self.startedAt = startedAt }

    mutating func observe(_ status: NEVPNStatus, at time: TimeInterval) {
        guard time >= startedAt, time >= (lastProgress ?? startedAt) else { return }
        switch status {
        case .connecting, .reasserting, .connected:
            lastProgress = time
            if let since = disconnectedSince, since <= time { disconnectedSince = nil }
        case .disconnected:
            disconnectedSince = min(disconnectedSince ?? time, time)
        default:
            disconnectedSince = nil
        }
    }

    mutating func shouldFail(status: NEVPNStatus, now: TimeInterval) -> Bool {
        observe(status, at: now)
        guard status == .disconnected, let since = disconnectedSince else { return false }
        return now - since >= (lastProgress == nil ? 6.0 : 0.75)
    }
}

/// Correlate an external connecting -> disconnected sequence. A start initiated
/// by this process already has an owner that will report the final result.
public struct VPNDisconnectAlertObservation {
    private var connectingGeneration: UInt64?
    public init() {}

    public mutating func update(_ status: NEVPNStatus, unmanagedGeneration: UInt64?) -> UInt64? {
        switch status {
        case .connecting:
            connectingGeneration = unmanagedGeneration
        case .disconnected:
            defer { connectingGeneration = nil }
            if connectingGeneration == unmanagedGeneration { return connectingGeneration }
        case .connected, .disconnecting, .invalid:
            connectingGeneration = nil
        default:
            break
        }
        return nil
    }
}

@MainActor
public class ExtensionProfile: ObservableObject {
    public static let controlKind = AppConfiguration.widgetControlKind

    private var manager: NEVPNManager?
    private var needsColdSession = true
    private var observationIDs: (operation: String?, attempt: String?)?
    private var startupWaitPolicy: VPNStartupWaitPolicy?

    private var connection: NEVPNConnection?
    private var connectionGeneration = 0
    private var observer: Any?
    private var observesStatus = false
    private let isMock: Bool

    @Published public var status: NEVPNStatus
    @Published public var connectedDate: Date?
    @Published public private(set) var isTransitioning = false
    private static var transitionInProgress = false
    private static var transitionGeneration: UInt64 = 0
    /// A passive UI observer may report a disconnect only within one unmanaged transition.
    public static var passiveStatusGeneration: UInt64? {
        transitionInProgress ? nil : transitionGeneration
    }

    private func beginTransition() throws {
        guard !Self.transitionInProgress else {
            throw NSError(domain: "ExtensionProfile.Transition", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "A VPN start, stop or restart is already in progress."
            ])
        }
        Self.transitionInProgress = true
        Self.transitionGeneration &+= 1
        isTransitioning = true
    }

    private func endTransition() {
        startupWaitPolicy = nil
        if !observesStatus, let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        isTransitioning = false
        Self.transitionInProgress = false
    }

    public init(_ manager: NEVPNManager) {
        self.manager = manager
        connection = manager.connection
        status = manager.connection.status
        connectedDate = manager.connection.connectedDate
        isMock = false
    }

    private init(mockStatus: NEVPNStatus, mockConnectedDate: Date?) {
        manager = nil
        connection = nil
        status = mockStatus
        connectedDate = mockConnectedDate
        isMock = true
    }

    private static var _mock: ExtensionProfile?

    public static var mock: ExtensionProfile {
        if _mock == nil {
            _mock = ExtensionProfile(mockStatus: .connected, mockConnectedDate: Date().addingTimeInterval(-3600))
        }
        return _mock!
    }

    public func register() {
        guard !isMock else { return }
        observesStatus = true
        rebindConnection()
    }

    // Reloading NE preferences may replace manager.connection.
    // Observe the reloaded session rather than a stale connection.
    private func rebindConnection() {
        guard !isMock, let manager else { return }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let current = manager.connection
        if connection !== current { connectionGeneration += 1 }
        connection = current
        status = current.status
        connectedDate = current.connectedDate
        guard observesStatus || startupWaitPolicy != nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NEVPNStatusDidChange,
            object: current,
            queue: nil
        ) { [weak self] notification in
            guard let connection = notification.object as? NEVPNConnection else {
                return
            }
            let observed = connection.status
            let observedAt = ProcessInfo.processInfo.systemUptime
            Task { @MainActor in
                // Ignore notifications queued before a preferences reload rebound the session.
                guard let self, self.connection === connection else { return }
                self.startupWaitPolicy?.observe(observed, at: observedAt)
                if let ids = self.observationIDs {
                    DiagnosticsLog.record("vpn.status.notification", operation: ids.operation, attempt: ids.attempt,
                                          details: "status=\(observed.rawValue)")
                }
                guard self.observesStatus else { return }
                self.status = connection.status
                self.connectedDate = connection.connectedDate
                if connection.status == .disconnected {
                    Self.schedulePromoteOOMDraft()
                }
                #if os(iOS)
                    if #available(iOS 16.0, *) {
                        if connection.status == .connected || connection.status == .disconnected {
                            Self.signalFileProviderChanges()
                        }
                    }
                #endif
            }
        }
    }

    private static func schedulePromoteOOMDraft() {
        Task.detached {
            try? await Task.sleep(nanoseconds: 2 * NSEC_PER_SEC)
            #if os(macOS)
                if Variant.useSystemExtension {
                    guard HelperServiceManager.rootHelperStatus == .enabled else {
                        return
                    }
                    do {
                        try RootHelperClient.shared.promoteOOMDraft()
                    } catch {
                        logger.warning("promote OOM draft: \(error.localizedDescription)")
                    }
                    return
                }
            #endif
            LibboxPromoteOOMDraft()
        }
    }

    #if os(iOS)
        @available(iOS 16.0, *)
        private static func signalFileProviderChanges() {
            Task.detached {
                guard let domain = try? await NSFileProviderManager.domains()
                    .first(where: { $0.identifier.rawValue == AppConfiguration.fileProviderDomainID }),
                    let manager = NSFileProviderManager(for: domain)
                else {
                    DiagnosticsLog.record("fp.signal.enumerator", result: .unknown,
                        details: "domain not registered, VPN status change not signaled")
                    return
                }
                do {
                    try await manager.signalEnumerator(for: .workingSet)
                    DiagnosticsLog.record("fp.signal.enumerator", result: .pass)
                } catch {
                    DiagnosticsLog.record("fp.signal.enumerator", result: .fail,
                        errorDomain: (error as NSError).domain, errorCode: (error as NSError).code)
                }
            }
        }
    #endif

    nonisolated deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private static func makeDefaultOnDemandRules() -> [NEOnDemandRule] {
        let rule = NEOnDemandRuleConnect()
        rule.interfaceTypeMatch = .any
        rule.probeURL = URL(string: "http://captive.apple.com")
        return [rule]
    }

    // Compare all fields emitted by OnDemandRule.toNERule(). Unknown rule
    // classes are conservatively treated as different.
    nonisolated static func sameOnDemandRules(_ lhs: [NEOnDemandRule], _ rhs: [NEOnDemandRule]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { left, right in
            guard type(of: left) == type(of: right),
                  left.action == right.action,
                  left.interfaceTypeMatch == right.interfaceTypeMatch,
                  left.ssidMatch == right.ssidMatch,
                  left.dnsSearchDomainMatch == right.dnsSearchDomainMatch,
                  left.dnsServerAddressMatch == right.dnsServerAddressMatch,
                  left.probeURL == right.probeURL else { return false }
            if let l = left as? NEOnDemandRuleEvaluateConnection,
               let r = right as? NEOnDemandRuleEvaluateConnection {
                let lr = l.connectionRules ?? []
                let rr = r.connectionRules ?? []
                return lr.count == rr.count && zip(lr, rr).allSatisfy { x, y in
                    x.action == y.action && x.matchDomains == y.matchDomains &&
                    x.useDNSServers == y.useDNSServers && x.probeURL == y.probeURL
                }
            }
            return left is NEOnDemandRuleConnect || left is NEOnDemandRuleDisconnect || left is NEOnDemandRuleIgnore
        }
    }

    @discardableResult
    private func setOnDemandRules(useDefaultRules: Bool) async -> Bool {
        guard let manager else { return false }
        let desired: [NEOnDemandRule]
        if useDefaultRules {
            desired = Self.makeDefaultOnDemandRules()
        } else {
            let rules = await SharedPreferences.onDemandRules.get()
            desired = rules.isEmpty ? Self.makeDefaultOnDemandRules() : rules.map { $0.toNERule() }
        }
        guard !Self.sameOnDemandRules(manager.onDemandRules ?? [], desired) else { return false }
        manager.onDemandRules = desired
        return true
    }

    public func updateOnDemand(enabled: Bool, useDefaultRules: Bool) async throws {
        guard let manager else { return }
        manager.isOnDemandEnabled = enabled
        if !enabled {
            if let proto = manager.protocolConfiguration as? NETunnelProviderProtocol {
                var config = proto.providerConfiguration ?? [:]
                if config.removeValue(forKey: "wasOnDemandEnabled") != nil {
                    proto.providerConfiguration = config
                    manager.protocolConfiguration = proto
                }
            }
        }
        await setOnDemandRules(useDefaultRules: useDefaultRules)
        try await manager.saveToPreferences()
    }

    @discardableResult
    private func applyProtocolConfiguration() async -> Bool {
        #if !os(tvOS)
            guard let protocolConfiguration = manager?.protocolConfiguration else { return false }
            var changed = false
            func apply(_ keyPath: ReferenceWritableKeyPath<NEVPNProtocol, Bool>, _ value: Bool) {
                guard protocolConfiguration[keyPath: keyPath] != value else { return }
                protocolConfiguration[keyPath: keyPath] = value
                changed = true
            }
            apply(\.includeAllNetworks, await SharedPreferences.includeAllNetworks.get())
            apply(\.excludeLocalNetworks, await SharedPreferences.excludeLocalNetworks.get())
            apply(\.enforceRoutes, await SharedPreferences.enforceRoutes.get())
            if #available(iOS 16.4, macOS 13.3, *) {
                apply(\.excludeAPNs, await SharedPreferences.excludeAPNs.get())
                apply(\.excludeCellularServices, await SharedPreferences.excludeCellularServices.get())
            }
            if #available(iOS 17.4, macOS 14.4, *) {
                apply(\.excludeDeviceCommunication, await SharedPreferences.excludeDeviceCommunication.get())
            }
            if changed { manager?.protocolConfiguration = protocolConfiguration }
            return changed
        #else
            return false
        #endif
    }

    public func updateProtocolConfiguration() async throws {
        guard let manager else { return }
        await applyProtocolConfiguration()
        try await manager.saveToPreferences()
    }

    @available(iOS 16.0, macOS 13.0, tvOS 17.0, *)
    public func fetchLastDisconnectError() async throws {
        guard let connection else { return }
        try await connection.fetchLastDisconnectError()
    }

    public func start() async throws {
        try beginTransition()
        defer { endTransition() }
        try await startImpl()
    }

    private func startImpl() async throws {
        if isMock {
            status = .connecting
            try await Task.sleep(nanoseconds: 500_000_000)
            status = .connected
            connectedDate = Date()
            return
        }
        #if os(iOS)
            // A shared container is preferred for cross-process commands, but
            // NOT an iOS prerequisite for launching a Packet Tunnel. The app
            // passes the validated config directly in startVPNTunnel(options:).
            // Without App Group the extension stores its own last-good snapshot.
            if !FilePath.hasSharedContainer {
                logger.warning("VPN starting in isolated container mode: \(AppConfiguration.signingDiagnostics)")
            }
        #else
            guard FilePath.hasSharedContainer else {
                throw NSError(domain: "SigningCompatibility", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Shared application container is unavailable.",
                ])
            }
        #endif
        // Capture the current snapshot before preparing the candidate. The
        // post-connect write is compare-and-swap: a newer concurrent change wins.
        #if os(iOS)
        let revision = desiredRevisionForStart()
        #else
        let expectedDesiredOptions = currentDesiredStartOptionsForWrite()
        #endif
        DiagnosticsLog.configureSharedDirectory(FilePath.hasSharedContainer ? FilePath.sharedDirectory : nil)
        let operationID = UUID().uuidString
        let firstAttemptID = UUID().uuidString
        DiagnosticsLog.record("appgroup.access",
                               result: FilePath.hasSharedContainer ? .pass : .fail,
                               details: "group=\(AppConfiguration.resolvedAppGroupID ?? "none") container=\(FilePath.hasSharedContainer)")
        DiagnosticsLog.record("vpn.start.entered", operation: operationID, attempt: firstAttemptID,
                               details: FilePath.hasSharedContainer ? nil : "isolated container mode")
        // Build and validate the complete effective configuration before
        // asking NetworkExtension to start. Never persist an unvalidated candidate.
        var options: [String: NSObject]
        do {
            options = try await prepareStartOptions()
            DiagnosticsLog.record("vpn.prepare.options", result: .pass, operation: operationID)
        } catch {
            DiagnosticsLog.record("vpn.prepare.options", result: .fail, operation: operationID,
                                   errorDomain: (error as NSError).domain, errorCode: (error as NSError).code)
            throw error
        }
        options["diagnosticOperationID"] = NSString(string: operationID)
        options["diagnosticSessionID"] = NSString(string: DiagnosticsLog.session)
        options["diagnosticAttemptID"] = NSString(string: firstAttemptID)
        #if os(iOS)
        if let revision { options[ExtensionStartOptions.expectedRevisionKey] = revision as NSString }
        #endif
        do {
            defer { observationIDs = nil }
            let issuedAttempt = try await connectWithOneSessionRecovery(options)
            DiagnosticsLog.record("vpn.session.connected", result: .pass, operation: operationID, attempt: issuedAttempt,
                                  details: "requestedAttempt=\(issuedAttempt ?? "none")")
            #if os(iOS)
            confirmStart(operation: operationID, issued: issuedAttempt)
            #else
            DiagnosticsLog.record("vpn.start.connected", result: .pass, operation: operationID, attempt: issuedAttempt)
            persistConnectedSnapshot(options: options, expected: expectedDesiredOptions, operation: operationID)
            #endif
        } catch {
            let nsError = error as NSError
            let stage = nsError.userInfo["VPNStartStage"] as? String ?? "unspecified"
            DiagnosticsLog.record("vpn.start.failed", result: .fail, operation: operationID,
                                   errorDomain: nsError.domain, errorCode: nsError.code,
                                   details: "stage=\(stage)")
            throw await makeStartDiagnosticError(error, fallbackStage: "start / wait for connected / recovery")
        }
    }

    // A system-wide connected status cannot attribute a session to our request.
    // A small read-only reply names the successful start from inside the provider.
    // It is asynchronous so a missing receipt never delays or restarts a live VPN.
    #if os(iOS)
    private func confirmStart(operation: String, issued: String?) {
        guard let session = connection as? NETunnelProviderSession, session.status == .connected else { return }
        do {
            DiagnosticsLog.record("vpn.receipt.request", operation: operation, attempt: issued)
            try session.sendProviderMessage(Data((VPNStartReceipt.prefix + operation).utf8)) { data in
                do {
                    let receipt = try VPNStartReceipt.decodeReply(data)
                    DiagnosticsLog.record("vpn.start.attribution", operation: operation,
                        details: "providerOperation=\(receipt.operation ?? "external") providerAttempt=\(receipt.attempt ?? "none") \(receipt.group)")
                    for line in receipt.stages.prefix(24) {
                        DiagnosticsLog.record("tunnel.receipt", operation: operation, details: line)
                    }
                    guard let issued, receipt.matches(operation: operation, issued: issued) else {
                        DiagnosticsLog.record("vpn.start.sessionObserved", result: .pass, operation: operation,
                                              details: "existing or concurrent provider start")
                        return
                    }
                    DiagnosticsLog.record("vpn.start.connected", result: .pass, operation: operation, attempt: issued)
                } catch {
                    DiagnosticsLog.record("vpn.start.attribution", operation: operation, attempt: issued,
                        details: "providerReplyUnavailable reason=\(error) bytes=\(data?.count ?? 0)")
                }
            }
        } catch {
            DiagnosticsLog.record("vpn.start.attribution", operation: operation, errorDomain: (error as NSError).domain,
                                  errorCode: (error as NSError).code, details: "providerMessageFailed")
        }
    }
    private func desiredRevisionForStart() -> String? {
        guard FilePath.hasSharedContainer else { return nil }
        do {
            return try ExtensionStartOptions.revision(at: FilePath.sharedDirectory.appendingPathComponent(ExtensionStartOptions.snapshotFileName))
        } catch {
            let error = error as NSError
            DiagnosticsLog.record("vpn.snapshot.revision", result: .fail, errorDomain: error.domain, errorCode: error.code)
            return nil
        }
    }
    #else

    private func persistConnectedSnapshot(options: [String: NSObject], expected: [String: NSObject]?, operation: String) {
        guard FilePath.hasSharedContainer else { return }
        do {
            try persistDesiredStartOptions(ExtensionStartOptions.persistable(options), expectedCurrent: expected)
            DiagnosticsLog.record("vpn.snapshot.persist", result: .pass, operation: operation)
        } catch {
            DiagnosticsLog.record("vpn.snapshot.persist", result: .fail, operation: operation,
                                  errorDomain: (error as NSError).domain, errorCode: (error as NSError).code)
        }
    }
    #endif

    /// One fallback after an observed launch failure. A disconnect alone cannot
    /// identify which component failed to activate the provider.
    /// Returns the issued attempt, if any. Only a provider receipt establishes attribution.
    private func connectWithOneSessionRecovery(_ options: [String: NSObject]) async throws -> String? {
        let operationID = options["diagnosticOperationID"] as? String
        let attemptID = options["diagnosticAttemptID"] as? String
        let singleAttempt = VPNColdStartDiagnostics.disableRecovery
        var issued = false
        DiagnosticsLog.record("vpn.diagnostic.mode", operation: operationID, attempt: attemptID,
                              details: "singleAttempt=\(singleAttempt)")
        do {
            issued = try await start(with: options)
            try await awaitConnected(operationID: operationID, attemptID: attemptID)
            return issued ? attemptID : nil
        } catch {
            if error is CancellationError { throw error }
            let firstError = error as NSError
            DiagnosticsLog.record("vpn.attempt.failed", result: .fail, operation: operationID, attempt: attemptID,
                                  errorDomain: firstError.domain, errorCode: firstError.code)
            // Never reset a live or still-connecting tunnel.
            let recoveryAllowed = manager != nil && VPNRecoveryDecision.allows(firstError, issued: issued, status: connection?.status, diagnosticSingleAttempt: singleAttempt)
            DiagnosticsLog.record("vpn.recovery.decision", result: .unknown,
                                   operation: operationID, attempt: attemptID,
                                   details: "first=\(firstError.domain)/\(firstError.code) status=\(connection?.status.rawValue ?? -1) allowed=\(recoveryAllowed)")
            guard let manager, recoveryAllowed else {
                throw error
            }
            logger.warning("Initial VPN start failed (\(firstError.domain, privacy: .public)/\(firstError.code)); reloading NetworkExtension preferences and retrying once")
            try await Task.sleep(nanoseconds: 800_000_000)
            do {
                let reloadBegan = Date()
                try Task.checkCancellation()
                try await manager.loadFromPreferences()
                try Task.checkCancellation()
                rebindConnection()
                DiagnosticsLog.record("vpn.recovery.reload", result: .pass, operation: operationID,
                                       durationMs: Int(Date().timeIntervalSince(reloadBegan) * 1000))
                // A delayed system On Demand start may have begun in the meantime.
                if connection?.status.isStarted == true {
                    try await awaitConnected(operationID: operationID, attemptID: nil)
                    DiagnosticsLog.record("vpn.recovery.externalConnected", result: .pass, operation: operationID)
                    return nil
                }
                try Task.checkCancellation()
                guard connection?.status == .disconnected else { throw error }
                var retryOptions = options
                let retryAttemptID = UUID().uuidString
                retryOptions["diagnosticAttemptID"] = NSString(string: retryAttemptID)
                do {
                    let issued = try await start(with: retryOptions)
                    try await awaitConnected(operationID: operationID, attemptID: retryAttemptID)
                    DiagnosticsLog.record("vpn.recovery.retry", result: .pass, operation: operationID,
                                           attempt: retryAttemptID)
                    return issued ? retryAttemptID : nil
                } catch {
                    let retryError = error as NSError
                    DiagnosticsLog.record("vpn.attempt.failed", result: .fail, operation: operationID, attempt: retryAttemptID,
                                          errorDomain: retryError.domain, errorCode: retryError.code)
                    DiagnosticsLog.record("vpn.recovery.retry", result: .fail, operation: operationID,
                                           attempt: retryAttemptID,
                                           errorDomain: retryError.domain, errorCode: retryError.code)
                    throw error
                }
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                let secondError = error as NSError
                throw NSError(
                    domain: "ExtensionProfile.FirstStartRecovery",
                    code: secondError.code,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "Initial start: \(firstError.domain) code=\(firstError.code): \(firstError.localizedDescription)\n" +
                            "Single recovery attempt: \(secondError.domain) code=\(secondError.code): \(secondError.localizedDescription)",
                        NSUnderlyingErrorKey: secondError
                    ]
                )
            }
        }
    }

    // Surface NetworkExtension diagnostics in the app's error alert. The
    // standard "Copy" action only copies NSError.localizedDescription, so
    // technical fields must be included in that description explicitly.
    private func makeStartDiagnosticError(_ error: Error, fallbackStage: String) async -> NSError {
        let startError = error as NSError
        let nested = startError.userInfo[NSUnderlyingErrorKey] as? NSError
        let stage = startError.userInfo["VPNStartStage"] as? String ?? fallbackStage
        let disconnect: String
        if let connection, #available(iOS 16.0, macOS 13.0, tvOS 17.0, *) {
            do {
                try await connection.fetchLastDisconnectError()
                disconnect = "none reported"
            } catch {
                let value = error as NSError
                disconnect = "\(value.domain) code=\(value.code): \(value.localizedDescription)"
            }
        } else {
            disconnect = "unavailable on this OS or VPN session"
        }
        let statusValue = connection?.status.rawValue ?? -1
        let details = [
            "Stage: \(stage)",
            "NSError: \(startError.domain) code=\(startError.code)",
            "Underlying: \(nested.map { "\($0.domain) code=\($0.code): \($0.localizedDescription)" } ?? "none")",
            "Last disconnect: \(disconnect)",
            "VPN status: \(statusValue)",
            "Shared App Group: \(FilePath.hasSharedContainer ? "available" : "unavailable")"
        ].joined(separator: "\n")
        logger.error("VPN start diagnostics: \(details, privacy: .public)")
        return NSError(
            domain: "ExtensionProfile.StartDiagnostics",
            code: startError.code,
            userInfo: [
                NSLocalizedDescriptionKey: "\(startError.localizedDescription)\n\n--- VPN diagnostics ---\n\(details)",
                NSUnderlyingErrorKey: error
            ]
        )
    }

    // startVPNTunnel returning does not prove that the extension started.
    private func awaitConnected(timeout: TimeInterval = 20, operationID: String?, attemptID: String?) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var lastReportedStatus: Int?
        if startupWaitPolicy == nil { startupWaitPolicy = VPNStartupWaitPolicy(startedAt: ProcessInfo.processInfo.systemUptime) }
        defer { startupWaitPolicy = nil }
        while ProcessInfo.processInfo.systemUptime < deadline {
            try Task.checkCancellation()
            guard let connection else {
                throw NSError(domain: "ExtensionProfile.Start", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "VPN session was lost during startup."
                ])
            }
            if lastReportedStatus != connection.status.rawValue {
                lastReportedStatus = connection.status.rawValue
                DiagnosticsLog.record("vpn.await.status", operation: operationID, attempt: attemptID,
                                       details: "status=\(connection.status.rawValue)")
            }
            status = connection.status
            connectedDate = connection.connectedDate
            if connection.status == .connected { return }
            if connection.status == .invalid {
                throw NSError(domain: "ExtensionProfile.Start", code: 6, userInfo: [
                    NSLocalizedDescriptionKey: "VPN configuration became invalid during startup."
                ])
            }
            if startupWaitPolicy?.shouldFail(status: connection.status, now: ProcessInfo.processInfo.systemUptime) == true {
                var disconnectError: NSError?
                if #available(iOS 16.0, macOS 13.0, tvOS 17.0, *) {
                    DiagnosticsLog.record("vpn.lastError.query", operation: operationID, attempt: attemptID)
                    let began = ProcessInfo.processInfo.systemUptime
                    do {
                        try await connection.fetchLastDisconnectError()
                    } catch {
                        disconnectError = error as NSError
                    }
                    DiagnosticsLog.record("vpn.lastError.returned", operation: operationID, attempt: attemptID,
                        durationMs: Int((ProcessInfo.processInfo.systemUptime - began) * 1000))
                }
                // The status can change during the asynchronous system query.
                // Never retry a connection that has started in the meantime.
                guard self.connection === connection, connection.status == .disconnected,
                      startupWaitPolicy?.shouldFail(status: connection.status, now: ProcessInfo.processInfo.systemUptime) == true else {
                    continue
                }
                VPNActivationTrace.mark("host.disconnected", operation: operationID, attempt: attemptID)
                let underlying = disconnectError?.userInfo[NSUnderlyingErrorKey] as? NSError
                DiagnosticsLog.record("vpn.await.disconnected", result: .fail, operation: operationID,
                                      attempt: attemptID, errorDomain: disconnectError?.domain,
                                      errorCode: disconnectError?.code,
                                      details: "stable disconnected before connection underlying=\(underlying?.domain ?? "none")/\(underlying?.code ?? 0)")
                var info: [String: Any] = [
                    NSLocalizedDescriptionKey: "VPN remained disconnected during startup.",
                    "VPNStartStage": "awaitConnected"
                ]
                if let disconnectError { info[NSUnderlyingErrorKey] = disconnectError }
                throw NSError(domain: "ExtensionProfile.Start", code: 5, userInfo: info)
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        let currentStatus = connection?.status.rawValue ?? -1
        throw NSError(domain: "ExtensionProfile.Start", code: 4, userInfo: [
            NSLocalizedDescriptionKey: "VPN did not connect within \(Int(timeout)) seconds (status \(currentStatus))."
        ])
    }

    private func start(with options: [String: NSObject]) async throws -> Bool {
        let operationID = options["diagnosticOperationID"] as? String
        let attemptID = options["diagnosticAttemptID"] as? String
        func recorded<T>(_ stage: String, result: DiagnosticsLog.Result = .pass,
                        _ body: () async throws -> T) async throws -> T {
            let began = Date()
            do {
                let value = try await body()
                DiagnosticsLog.record(stage, result: result, operation: operationID, attempt: attemptID,
                                      durationMs: Int(Date().timeIntervalSince(began) * 1000))
                return value
            } catch {
                let nsError = error as NSError
                DiagnosticsLog.record(stage, result: .fail, operation: operationID, attempt: attemptID,
                                      errorDomain: nsError.domain, errorCode: nsError.code)
                throw error
            }
        }
        observationIDs = (operationID, attemptID)
        #if os(iOS)
        if needsColdSession {
            // An object held by the dashboard may predate installation or re-signing.
            // Acquire the registered manager before issuing the first provider message.
            let candidates = try await recorded("vpn.cold.loadAll") { try await NETunnelProviderManager.loadAllFromPreferences() }
            guard let current = try Self.ownedManager(in: candidates) else {
                throw NSError(domain: "ExtensionProfile.Preferences", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "The installed VPN configuration is unavailable."])
            }
            DiagnosticsLog.record("vpn.cold.manager", operation: operationID, attempt: attemptID,
                                  details: "provider=\(AppConfiguration.extensionBundleID) status=\(current.connection.status.rawValue) rebound=\(manager !== current)")
            manager = current
            rebindConnection()
            needsColdSession = false
        }
        #endif
        guard let manager else { return false }
        try await recorded("vpn.fetchProfile") {
            try await fetchProfile()
        }
        // Reload the actual preferences before deciding whether to mutate them.
        // Avoid a needless save/reload cycle at the first start after an IPA update.
        var stage = "loadFromPreferences"
        do {
            try await recorded("vpn.loadFromPreferences") {
                try await manager.loadFromPreferences()
            }
            rebindConnection()
            var changed = false
            if !manager.isEnabled {
                manager.isEnabled = true
                changed = true
            }
            let alwaysOn = await SharedPreferences.alwaysOn.get()
            let onDemandEnabled = await SharedPreferences.onDemandEnabled.get()
            let desiredOnDemand = alwaysOn || onDemandEnabled
            if manager.isOnDemandEnabled != desiredOnDemand {
                manager.isOnDemandEnabled = desiredOnDemand
                changed = true
            }
            if desiredOnDemand {
                if await setOnDemandRules(useDefaultRules: alwaysOn) { changed = true }
            }
            if let proto = manager.protocolConfiguration as? NETunnelProviderProtocol {
                var config = proto.providerConfiguration ?? [:]
                if config.removeValue(forKey: "wasOnDemandEnabled") != nil {
                    proto.providerConfiguration = config
                    manager.protocolConfiguration = proto
                    changed = true
                }
            }
            let protocolChanged = try await recorded("vpn.applyProtocolConfiguration") {
                await applyProtocolConfiguration()
            }
            if protocolChanged { changed = true }
            if changed {
                stage = "saveToPreferences"
                try await recorded("vpn.saveToPreferences") {
                    try await manager.saveToPreferences()
                }
                stage = "loadFromPreferences"
                try await recorded("vpn.loadFromPreferences") {
                    try await manager.loadFromPreferences()
                }
                rebindConnection()
            } else {
                DiagnosticsLog.record("vpn.saveToPreferences.skipped", result: .pass,
                                      operation: operationID, attempt: attemptID,
                                      details: "settings unchanged")
            }
            stage = "startVPNTunnel"
            startupWaitPolicy = VPNStartupWaitPolicy(startedAt: ProcessInfo.processInfo.systemUptime)
            if observer == nil { rebindConnection() }
            guard let connection else {
                throw NSError(domain: "ExtensionProfile.Start", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "VPN session unavailable after reloading preferences."
                ])
            }
            DiagnosticsLog.record("vpn.rebindConnection", operation: operationID, attempt: attemptID,
                                  details: "sessionGeneration=\(connectionGeneration) status=\(connection.status.rawValue)")
            // Saving an On Demand manager may already have started the tunnel.
            // Starting it again during .connecting can cause a spurious first-launch error.
            if connection.status.isStarted {
                logger.info("Using existing NetworkExtension session, status=\(connection.status.rawValue)")
                DiagnosticsLog.record("vpn.start.sessionReuse", operation: operationID, attempt: attemptID,
                                       details: "status=\(connection.status.rawValue)")
                return false
            } else {
                guard connection.status == .disconnected, let providerSession = connection as? NETunnelProviderSession else {
                    throw NSError(domain: "ExtensionProfile.Start", code: 6,
                        userInfo: [NSLocalizedDescriptionKey: "VPN session is not ready for a new connection."])
                }
                // Sample the historical error only during the opt-in experiment:
                // even an extra IPC round-trip can perturb the cold-start race.
                if VPNColdStartDiagnostics.disableRecovery {
                    if #available(iOS 16.0, macOS 13.0, tvOS 17.0, *) {
                        var historical: NSError?
                        do { try await connection.fetchLastDisconnectError() }
                        catch { historical = error as NSError }
                        DiagnosticsLog.record("vpn.diagnostic.preExistingError", operation: operationID, attempt: attemptID,
                                              errorDomain: historical?.domain, errorCode: historical?.code,
                                              details: "status=\(connection.status.rawValue)")
                    }
                    guard self.connection === connection else {
                        throw NSError(domain: "ExtensionProfile.Start", code: 6,
                                      userInfo: [NSLocalizedDescriptionKey: "Session changed during diagnostic query"])
                    }
                    if connection.status.isStarted { return false }
                    guard connection.status == .disconnected else {
                        throw NSError(domain: "ExtensionProfile.Start", code: 6,
                                      userInfo: [NSLocalizedDescriptionKey: "Session not ready after diagnostic query"])
                    }
                }
                DiagnosticsLog.record("vpn.diagnostic.managerIdentity", operation: operationID, attempt: attemptID,
                                      details: "manager=\(ObjectIdentifier(manager)) connection=\(ObjectIdentifier(connection)) enabled=\(manager.isEnabled) onDemand=\(manager.isOnDemandEnabled)")
                let configBytes = (options["configContent"] as? NSString)?.lengthOfBytes(using: String.Encoding.utf8.rawValue) ?? 0
                DiagnosticsLog.record("vpn.start.request", operation: operationID, attempt: attemptID,
                                      details: "configUTF8Bytes=\(configBytes) keys=\(options.count) sessionGeneration=\(connectionGeneration)")
                VPNActivationTrace.mark("host.issue", operation: operationID, attempt: attemptID)
                DiagnosticsLog.record("vpn.activation.identity", operation: operationID, attempt: attemptID, details: VPNActivationTrace.identity)
                try await recorded("vpn.startVPNTunnel") {
                    try providerSession.startTunnel(options: options)
                }
                return true
            }
        } catch {
            let nsError = error as NSError
            let nested = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
            logger.error("VPN start failed at \(stage, privacy: .public): \(nsError.domain, privacy: .public) code=\(nsError.code) underlying=\(nested?.domain ?? "none", privacy: .public)/\(nested?.code ?? 0); \(nsError.localizedDescription, privacy: .public)")
            var userInfo = nsError.userInfo
            userInfo["VPNStartStage"] = stage
            userInfo[NSUnderlyingErrorKey] = error
            throw NSError(domain: nsError.domain, code: nsError.code, userInfo: userInfo)
        }
    }

    /// Refresh the widget's desired configuration while the tunnel is stopped.
    /// The extension promotes this snapshot to last-good only after a successful start.
    public func refreshDesiredStartOptions(allowDeferredWhenIsolated: Bool = false) async throws {
        guard !isMock else { return }
        // Isolated app storage cannot feed a stopped extension's Control Center
        // start. Never silently claim that the new snapshot is synchronized.
        guard FilePath.hasSharedContainer else {
            if allowDeferredWhenIsolated {
                // Validate the effective config including overrides; the next
                // in-app start passes it directly to the packet tunnel.
                _ = try await prepareStartOptions()
                DiagnosticsLog.record("vpn.snapshot.deferred", result: .unknown,
                                      details: "isolated storage; next in-app start required")
                return
            }
            throw NSError(domain: "ExtensionProfile.ConfigSync", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Нет общего App Group: нельзя обновить конфигурацию для запуска из Пункта управления при выключенном VPN. Подключите VPN из приложения после изменения настроек."
            ])
        }
        let expectedDesiredOptions = try loadDesiredStartOptions()
        let options = try await prepareStartOptions()
        try persistDesiredStartOptions(options, expectedCurrent: expectedDesiredOptions)
    }

    private func loadDesiredStartOptions() throws -> [String: NSObject]? {
        guard FilePath.hasSharedContainer else { return nil }
        let url = FilePath.sharedDirectory.appendingPathComponent(ExtensionStartOptions.snapshotFileName)
        return try ExtensionStartOptions.readSnapshot(from: url)
    }

    private func currentDesiredStartOptionsForWrite() -> [String: NSObject]? {
        do {
            return try loadDesiredStartOptions()
        } catch {
            // The locked writer will reject an unreadable existing snapshot.
            logger.warning("Unable to read current desired snapshot before VPN start: \(error.localizedDescription)")
            return nil
        }
    }

    private func persistDesiredStartOptions(
        _ options: [String: NSObject],
        expectedCurrent: [String: NSObject]?
    ) throws {
        let url = FilePath.sharedDirectory.appendingPathComponent(ExtensionStartOptions.snapshotFileName)
        try ExtensionStartOptions.writeSnapshot(options, to: url, expectedCurrent: expectedCurrent)
    }

    private static func validateConfiguration(_ content: String) async throws {
        let errorMessage = await Task.detached(priority: .utility) {
            var error: NSError?
            LibboxCheckConfig(content, &error)
            return error?.localizedDescription
        }.value
        if let errorMessage {
            throw NSError(domain: "ExtensionProfile.ConfigValidation", code: 1, userInfo: [
                NSLocalizedDescriptionKey: errorMessage,
            ])
        }
    }

    public func reloadService() async throws {
        if isMock {
            return
        }
        try beginTransition()
        defer { endTransition() }
        var revision: String?
        #if os(iOS)
        if FilePath.hasSharedContainer {
            revision = try ExtensionStartOptions.revision(at: FilePath.sharedDirectory.appendingPathComponent(ExtensionStartOptions.snapshotFileName))
        }
        #endif
        let options = try await prepareStartOptions()
        let request = UUID()
        let data = try VPNReloadIPC.request(options, id: request, expectedRevision: revision)
        guard let session = connection as? NETunnelProviderSession, session.status == .connected else {
            throw NSError(domain: "ExtensionStartOptions", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Tunnel session unavailable",
            ])
        }
        DiagnosticsLog.record("vpn.reload.request", operation: request.uuidString)
        let response: Data?
        #if os(iOS)
        if FilePath.hasSharedContainer {
            let directory = VPNSharedReload.directory(in: FilePath.sharedDirectory)
            DiagnosticsLog.record("vpn.reload.transport", operation: request.uuidString, details: "shared-libbox")
            response = try await BlockingIO.run {
                try VPNSharedReload.stage(data, id: request, in: directory)
                var rpcError: Error?
                do {
                    guard let client = LibboxNewStandaloneCommandClient() else {
                        throw NSError(domain: "VPNSharedReload", code: 4, userInfo: [NSLocalizedDescriptionKey: "Local command server unavailable"])
                    }
                    defer { try? client.disconnect() }
                    try client.serviceReload()
                } catch { rpcError = error }
                let reply = try VPNSharedReload.finish(id: request, in: directory)
                if reply == nil, let rpcError { throw rpcError }
                return reply
            }
        } else {
            response = try await sendReloadMessage(data, session: session)
        }
        #else
        response = try await sendReloadMessage(data, session: session)
        #endif
        do {
            try VPNReloadIPC.verify(response, id: request)
            DiagnosticsLog.record("vpn.reload.confirmed", result: .pass, operation: request.uuidString)
        } catch {
            DiagnosticsLog.record("vpn.reload.unconfirmed", result: .fail, operation: request.uuidString,
                                  errorDomain: (error as NSError).domain, errorCode: (error as NSError).code,
                                  details: "replyBytes=\(response?.count ?? 0)")
            throw error
        }
        // The Packet Tunnel provider atomically commits the desired snapshot
        // before acknowledging this message. Do not perform a second, unlocked
        // host-side write that could overwrite a newer concurrent update.
    }

    private func sendReloadMessage(_ data: Data, session: NETunnelProviderSession) async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            do {
                try session.sendProviderMessage(data) { response in
                    continuation.resume(returning: response)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func prepareStartOptions() async throws -> [String: NSObject] {
        var options: [String: NSObject] = [
            "manualStart": NSNumber(value: true),
            "locale": NSString(string: ApplicationLocale.preferredIdentifier),
        ]

        let profileID = await SharedPreferences.selectedProfileID.get()
        guard let profile = try await ProfileManager.get(profileID) else {
            throw NSError(domain: "ExtensionProfile", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "Missing selected profile",
            ])
        }

        let originalContent = try await profile.readAsync()
        let lxSettings = await SharedPreferences.lxOverridesJSON.get()
        let configContent = try LXProfileOverrides.apply(originalContent, profileID: profileID, storedJSON: lxSettings)
        try await Self.validateConfiguration(configContent)
        options["profileID"] = NSNumber(value: profileID)
        options["configContent"] = NSString(string: configContent)

        #if os(macOS)
            options["oomKillerEnabled"] = await NSNumber(value: SharedPreferences.oomKillerEnabled.get())
            options["oomMemoryLimitMB"] = await NSNumber(value: SharedPreferences.oomMemoryLimitMB.get())
            options["oomKillerKillConnections"] = await NSNumber(value: SharedPreferences.oomKillerKillConnections.get())
        #endif
        options["powerReportEnabled"] = await NSNumber(value: SharedPreferences.powerReportEnabled.get())
        options["systemProxyEnabled"] = await NSNumber(value: SharedPreferences.systemProxyEnabled.get())
        options["excludeDefaultRoute"] = await NSNumber(value: SharedPreferences.excludeDefaultRoute.get())
        options["autoRouteUseSubRangesByDefault"] = await NSNumber(value: SharedPreferences.autoRouteUseSubRangesByDefault.get())
        options["excludeAPNsRoute"] = await NSNumber(value: SharedPreferences.excludeAPNsRoute.get())

        #if !os(tvOS)
            options["includeAllNetworks"] = await NSNumber(value: SharedPreferences.includeAllNetworks.get())
        #endif

        #if os(iOS)
            // Forward the same per-install loopback credentials as the host's
            // LibboxSetup. The tunnel must never create an unauthenticated TCP
            // command endpoint, and a signed IPA contains no fixed secret.
            if IsolatedCommandTransport.isRequired {
                let channel = try IsolatedCommandTransport.credentials()
                options["commandServerPort"] = NSNumber(value: channel.port)
                options["commandServerSecret"] = NSString(string: channel.secret)
            }
        #elseif os(tvOS)
            options["commandServerPort"] = await NSNumber(value: SharedPreferences.commandServerPort.get())
            options["commandServerSecret"] = await NSString(string: SharedPreferences.commandServerSecret.get())
        #endif

        return options
    }

    public func fetchProfile() async throws {
        let profileID = await SharedPreferences.selectedProfileID.get()
        if let profile = try await ProfileManager.get(profileID), profile.type == .icloud {
            _ = try await profile.readAsync()
        }
    }

    public func stop() async throws {
        try beginTransition()
        defer { endTransition() }
        try await stopImpl()
    }

    private func stopImpl() async throws {
        if isMock {
            status = .disconnecting
            try await Task.sleep(nanoseconds: 300_000_000)
            status = .disconnected
            connectedDate = nil
            return
        }
        guard let manager else { return }
        if manager.isOnDemandEnabled {
            if let proto = manager.protocolConfiguration as? NETunnelProviderProtocol {
                var config = proto.providerConfiguration ?? [:]
                config["wasOnDemandEnabled"] = true
                proto.providerConfiguration = config
                manager.protocolConfiguration = proto
            }
            manager.isOnDemandEnabled = false
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            rebindConnection()
        }
        let target = manager.connection
        #if !os(iOS)
        do {
            try await Task.detached(priority: .userInitiated) {
                try LibboxNewStandaloneCommandClient()!.serviceClose()
            }.value
        } catch {
            logger.debug("serviceClose error: \(error.localizedDescription)")
        }
        #endif
        // On iOS stopTunnel owns the service, socket, TUN and monitors. A
        // separate command-client close would stop the same service twice.
        try await VPNStopObservation.wait(object: target, status: { target.status },
                                          request: { target.stopVPNTunnel() })
        status = target.status
        connectedDate = target.connectedDate
    }

    public func restart() async throws {
        try beginTransition()
        defer { endTransition() }
        if isMock {
            try await stopImpl()
            try await startImpl()
            return
        }
        // Keep old desired/last-good until a new connection is confirmed.
        #if os(iOS)
        let revision = desiredRevisionForStart()
        #else
        let expectedDesiredOptions = currentDesiredStartOptionsForWrite()
        #endif
        var options = try await prepareStartOptions()
        #if os(iOS)
        if let revision { options[ExtensionStartOptions.expectedRevisionKey] = revision as NSString }
        #endif
        let operation = UUID().uuidString
        let attempt = UUID().uuidString
        options["diagnosticOperationID"] = NSString(string: operation)
        options["diagnosticAttemptID"] = NSString(string: attempt)
        options["diagnosticSessionID"] = NSString(string: DiagnosticsLog.session)
        defer { observationIDs = nil }
        try await stopImpl()
        do {
            let issued = try await start(with: options)
            try await awaitConnected(operationID: operation, attemptID: attempt)
            #if os(iOS)
            DiagnosticsLog.record("vpn.session.connected", result: .pass, operation: operation, attempt: issued ? attempt : nil,
                                  details: "restart")
            confirmStart(operation: operation, issued: issued ? attempt : nil)
            #else
            if issued { persistConnectedSnapshot(options: options, expected: expectedDesiredOptions, operation: operation) }
            #endif
        } catch {
            throw await makeStartDiagnosticError(error, fallbackStage: "restart / wait for connected")
        }
    }

    static func ownedManager(in managers: [NETunnelProviderManager]) throws -> NETunnelProviderManager? {
        let expected = Variant.useSystemExtension ? AppConfiguration.systemExtensionBundleID : AppConfiguration.extensionBundleID
        let matching = managers.filter { ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == expected }
        if matching.count <= 1 { return matching.first }
        let active = matching.filter { $0.connection.status.isStarted }
        if active.count == 1 { return active[0] }
        let enabled = matching.filter(\.isEnabled)
        if active.isEmpty && enabled.count == 1 { return enabled[0] }
        throw NSError(domain: "ExtensionProfile.Preferences", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Several VPN configurations match this packet tunnel."])
    }

    public static func load() async throws -> ExtensionProfile? {
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        guard let owned = try ownedManager(in: managers) else { return nil }
        let profile = ExtensionProfile(owned)
        if profile.status == .disconnected {
            schedulePromoteOOMDraft()
        }
        return profile
    }

    private static var installation: Task<Void, Error>?

    public static func install() async throws {
        if let installation { return try await installation.value }
        let task = Task { try await installRegisteredManager() }
        installation = task
        defer { installation = nil }
        try await task.value
    }

    private static func installRegisteredManager() async throws {
        #if os(iOS)
            // Do not reject VPN installation based solely on App Group
            // signatures: NETunnelProviderManager is the authority for whether
            // the current provisioning profile permits Packet Tunnel.
            if !FilePath.hasSharedContainer {
                logger.warning("Installing VPN without App Group; isolated start required: \(AppConfiguration.signingDiagnostics)")
            }
        #else
            guard FilePath.hasSharedContainer else {
                throw NSError(domain: "SigningCompatibility", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Shared application container is unavailable.",
                ])
            }
        #endif
        // Installation is idempotent and never removes a registered profile.
        let managers = try await NETunnelProviderManager.loadAllFromPreferences()
        if try ownedManager(in: managers) != nil { return }
        let manager = NETunnelProviderManager()
        manager.localizedDescription = Variant.applicationName
        let tunnelProtocol = NETunnelProviderProtocol()
        if Variant.useSystemExtension {
            tunnelProtocol.providerBundleIdentifier = AppConfiguration.systemExtensionBundleID
        } else {
            tunnelProtocol.providerBundleIdentifier = AppConfiguration.extensionBundleID
        }
        tunnelProtocol.serverAddress = "sing-box"
        manager.protocolConfiguration = tunnelProtocol
        manager.isEnabled = true
        try await manager.saveToPreferences()
        // Ensure the first start uses the registered configuration, not a
        // stale in-memory manager from before the system VPN approval.
        try await manager.loadFromPreferences()
    }
}
