import Foundation
import Libbox
import NetworkExtension
import os.log
#if os(iOS)
    import WidgetKit
#endif
#if os(macOS)
    import CoreLocation
#endif

// Small, versioned command sent by the Control Center widget via
// NETunnelProviderSession.sendProviderMessage. Keep separate from the
// existing start-options payload; never reload the VPN for a node change.
private struct LXWidgetControlRequest: Decodable {
    let lxControl: String
    let version: Int
}

open class ExtensionProvider: NEPacketTunnelProvider {
    private static let logger = Logger(category: "ExtensionProvider")

    private let serviceQueue = VPNServiceQueue()
    let paths = VPNPathMonitorOwner()
    private var acceptingControls = false
    private var activeOperation: String?
    private var activeAttempt: String?

    public private(set) var commandServer: LibboxCommandServer?
    private var platformInterface: ExtensionPlatformInterface?
    public var tunnelOptions: [String: NSObject]?
    private var startOptionsURL: URL?
    private var lastGoodStartOptionsURL: URL?

    public struct OverridePreferences {
        public var includeAllNetworks: Bool = false
        public var systemProxyEnabled: Bool = true
        public var excludeDefaultRoute: Bool = false
        public var autoRouteUseSubRangesByDefault: Bool = false
        public var excludeAPNsRoute: Bool = false
    }

    public var overridePreferences: OverridePreferences?
    #if os(iOS)
        private var screenStateObserver: ScreenStateObserver?
    #endif

    private func applyStartOptions(_ options: [String: NSObject]) throws {
        try ApplicationLocale.apply(options["locale"] as? String)
        tunnelOptions = options
        overridePreferences = OverridePreferences(
            includeAllNetworks: (options["includeAllNetworks"] as? NSNumber)?.boolValue ?? false,
            systemProxyEnabled: (options["systemProxyEnabled"] as? NSNumber)?.boolValue ?? true,
            excludeDefaultRoute: (options["excludeDefaultRoute"] as? NSNumber)?.boolValue ?? false,
            autoRouteUseSubRangesByDefault: (options["autoRouteUseSubRangesByDefault"] as? NSNumber)?.boolValue ?? false,
            excludeAPNsRoute: (options["excludeAPNsRoute"] as? NSNumber)?.boolValue ?? false
        )
    }

    private func platformMetadata() -> String {
        var metadata: [String: Any] = [:]
        #if !os(tvOS)
            var networkExtension: [String: Any] = [
                "includeAllNetworks": protocolConfiguration.includeAllNetworks,
                "excludeLocalNetworks": protocolConfiguration.excludeLocalNetworks,
                "enforceRoutes": protocolConfiguration.enforceRoutes,
            ]
            if #available(iOS 16.4, macOS 13.3, *) {
                networkExtension["excludeAPNs"] = protocolConfiguration.excludeAPNs
                networkExtension["excludeCellularServices"] = protocolConfiguration.excludeCellularServices
            }
            if #available(iOS 17.4, macOS 14.4, *) {
                networkExtension["excludeDeviceCommunication"] = protocolConfiguration.excludeDeviceCommunication
            }
            metadata["networkExtension"] = networkExtension
        #endif
        if let overridePreferences {
            metadata["profileOverride"] = [
                "systemProxyEnabled": overridePreferences.systemProxyEnabled,
                "excludeDefaultRoute": overridePreferences.excludeDefaultRoute,
                "autoRouteUseSubRangesByDefault": overridePreferences.autoRouteUseSubRangesByDefault,
                "excludeAPNsRoute": overridePreferences.excludeAPNsRoute,
            ]
        }
        return PlatformMetadata.json(metadata)
    }

    private func persistLastGoodStartOptions(_ options: [String: NSObject]) throws {
        guard let lastGoodStartOptionsURL else { return }
        // Same invariant as the app-side desired snapshot: correlation
        // identifiers stay in the live payload only, never in persisted files.
        let data = try ExtensionStartOptions.encode(ExtensionStartOptions.persistable(options))
        try data.write(to: lastGoodStartOptionsURL, options: .atomic)
    }

    // Compare the complete options dictionary while holding the same
    // cross-process lock used by the containing app. Comparing only configContent
    // misses concurrent changes to routing and NetworkExtension preferences.
    private func publishDesiredStartOptions(
        _ options: [String: NSObject], expected: [String: NSObject]?
    ) throws {
        guard let startOptionsURL else { return }
        try ExtensionStartOptions.writeSnapshot(
            options,
            to: startOptionsURL,
            expectedCurrent: expected
        )
    }

    private func loadStartOptions(from url: URL?) throws -> [String: NSObject]? {
        guard let url, FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        return try ExtensionStartOptions.decode(data)
    }

    private func loadPersistedStartOptions() throws -> [String: NSObject]? {
        try loadStartOptions(from: startOptionsURL)
    }

    private func loadLastGoodStartOptions() throws -> [String: NSObject]? {
        try loadStartOptions(from: lastGoodStartOptionsURL)
    }

    private func validateStartOptions(_ options: [String: NSObject]) throws {
        guard let configContent = options["configContent"] as? String else {
            throw ExtensionStartupError("(packet-tunnel) error: missing configContent in tunnel options")
        }
        var error: NSError?
        LibboxCheckConfig(configContent, &error)
        if let error {
            throw ExtensionStartupError("(packet-tunnel) error: validate config: \(error.localizedDescription)")
        }
    }

    private func resolveStartOptions(_ startOptions: [String: NSObject]?, operationID: String?, attemptID: String?) throws -> [String: NSObject] {
        if let startOptions, startOptions["configContent"] as? String != nil {
            DiagnosticsLog.record("tunnel.options.resolved", result: .pass, operation: operationID, attempt: attemptID, details: "source=passed")
            return startOptions
        }
        // The desired snapshot is refreshed by the app whenever the selected
        // profile or its overrides change. If it is damaged or no longer valid,
        // retain the last successfully started configuration.
        if let desired = try? loadPersistedStartOptions() {
            do {
                try validateStartOptions(desired)
                DiagnosticsLog.record("tunnel.options.resolved", result: .pass, operation: operationID, attempt: attemptID, details: "source=desiredSnapshot")
                return desired
            } catch {
                let nsError = error as NSError
                DiagnosticsLog.record("tunnel.options.rejected", result: .fail, operation: operationID, attempt: attemptID,
                                       errorDomain: nsError.domain, errorCode: nsError.code, details: "source=desiredSnapshot")
                Self.logger.error("Desired start snapshot rejected: \(error.localizedDescription)")
            }
        } else {
            DiagnosticsLog.record("tunnel.options.rejected", result: .unknown, operation: operationID, attempt: attemptID, details: "source=desiredSnapshot missing")
        }
        if let lastGood = try? loadLastGoodStartOptions() {
            do {
                try validateStartOptions(lastGood)
                DiagnosticsLog.record("tunnel.options.resolved", result: .pass, operation: operationID, attempt: attemptID, details: "source=lastGoodSnapshot")
                return lastGood
            } catch {
                let nsError = error as NSError
                DiagnosticsLog.record("tunnel.options.rejected", result: .fail, operation: operationID, attempt: attemptID,
                                       errorDomain: nsError.domain, errorCode: nsError.code, details: "source=lastGoodSnapshot")
                throw error
            }
        }
        #if os(iOS)
            if !FilePath.hasSharedContainer {
                DiagnosticsLog.record("tunnel.options.resolved", result: .fail, operation: operationID, attempt: attemptID, details: "source=none isolatedMode")
                throw ExtensionStartupError(
                    "(packet-tunnel) error: no saved configuration in isolated mode. Open the app and start VPN once from Dashboard before using Control Center or On Demand."
                )
            }
        #endif
        DiagnosticsLog.record("tunnel.options.resolved", result: .fail, operation: operationID, attempt: attemptID, details: "source=none")
        throw ExtensionStartupError("(packet-tunnel) error: missing valid start options")
    }

    #if os(macOS)
        private var xpcListener: NSXPCListener!
        private var xpcService: CommandXPCService!
        private var locationManager: CLLocationManager?
        private var locationDelegate: stubLocationDelegate?
    #endif

    private static func installCrashReporting() {
        LibboxPrepareCrashSignalHandlers()
        #if os(macOS)
            if Variant.useSystemExtension {
                NativeCrashReporter.installForCurrentProcess(
                    basePath: FileManager.default.homeDirectoryForCurrentUser
                        .appendingPathComponent("NativeCrash")
                )
            } else {
                NativeCrashReporter.installForCurrentProcess()
            }
        #else
            NativeCrashReporter.installForCurrentProcess()
        #endif
        LibboxReinstallCrashSignalHandlers()
    }

    #if os(iOS)
    private static let crashReporting: Void = installCrashReporting()
    #endif

    override public init() {
        VPNActivationTrace.mark("provider.init.begin")
        #if !os(iOS)
        Self.installCrashReporting()
        #endif
        super.init()
        VPNActivationTrace.mark("provider.init.ready")
        DiagnosticsLog.record("tunnel.init.ready", details: VPNActivationTrace.identity)
    }

    override open func startTunnel(options startOptions: [String: NSObject]?) async throws {
        // Record the entry FIRST, before any App Group resolution: diagnostics
        // must not change when the tunnel's startup path first resolves the
        // group. The tunnel may be started by the app (with diagnostic
        // identifiers in the options) or externally (Control Center control,
        // On Demand) with snapshot-only options; both paths are visible.
        paths.beginSession()
        let tunnelStartBegan = Date()
        let operationID = startOptions?["diagnosticOperationID"] as? String
        let attemptID = startOptions?["diagnosticAttemptID"] as? String ?? UUID().uuidString
        VPNActivationTrace.mark("provider.start", operation: operationID, attempt: attemptID)
        DiagnosticsLog.record("tunnel.start.entered", operation: operationID, attempt: attemptID,
                            details: "origin=\(operationID != nil ? "app" : "external")")
        DiagnosticsLog.configureSharedDirectory(FilePath.hasSharedContainer ? FilePath.sharedDirectory : nil)
        #if os(iOS)
        defer { DiagnosticsLog.shareEarlyTunnelEvents() }
        #endif
        DiagnosticsLog.record("appgroup.access",
                            result: FilePath.hasSharedContainer ? .pass : .fail,
                            details: AppConfiguration.signingDiagnostics)
        // Probe IO runs on the diagnostics queue, never on this critical path.
        DiagnosticsLog.checkSharedContainerProbe(expectedSession: startOptions?["diagnosticSessionID"] as? String)
        #if os(iOS)
        // Keep optional filesystem and crash-handler setup out of NE's constructor.
        // Install once, after callback entry and before the first Libbox service.
        let crashStart = ProcessInfo.processInfo.systemUptime
        DiagnosticsLog.record("tunnel.crashReporter.entered", operation: operationID, attempt: attemptID)
        _ = Self.crashReporting
        DiagnosticsLog.record("tunnel.crashReporter.ready", operation: operationID, attempt: attemptID,
                              durationMs: Int((ProcessInfo.processInfo.systemUptime - crashStart) * 1000))
        #endif
        do {
            try await serviceQueue.perform { [self] in
                guard !acceptingControls else { throw ExtensionStartupError("VPN service already running") }
                do {
                    try startTunnelBody(startOptions, operationID: operationID, attemptID: attemptID)
                    activeOperation = operationID
                    activeAttempt = attemptID
                    acceptingControls = true
                } catch {
                    releaseServiceResources()
                    throw error
                }
            }
            DiagnosticsLog.record("tunnel.start.completed", result: .pass, operation: operationID,
                                attempt: attemptID,
                                durationMs: Int(Date().timeIntervalSince(tunnelStartBegan) * 1000))
        } catch {
            let nsError = error as NSError
            DiagnosticsLog.record("tunnel.start.failed", result: .fail, operation: operationID,
                                attempt: attemptID,
                                errorDomain: nsError.domain, errorCode: nsError.code)
            throw error
        }
    }

    private func startTunnelBody(_ startOptions: [String: NSObject]?, operationID: String?, attemptID: String?) throws {
        #if os(iOS)
            Self.logger.info("Packet Tunnel startTunnel entered")
            // The validated config is supplied by the containing app through
            // startVPNTunnel(options:). A missing App Group is NOT fatal to
            // packet-tunnel setup: use this extension's private Application
            // Support container and keep its own last-good startup snapshot.
            if !FilePath.hasSharedContainer {
                Self.logger.warning("Packet Tunnel using process-local storage (no shared App Group): \(AppConfiguration.signingDiagnostics)")
            }
        #endif
        let basePath: String
        let workingPath: String
        let tempPath: String

        #if os(macOS)
            if Variant.useSystemExtension {
                let containerURL = FileManager.default.homeDirectoryForCurrentUser
                basePath = containerURL.path
                workingPath = containerURL.appendingPathComponent("Working").path
                tempPath = containerURL.appendingPathComponent("Temp").path
            } else {
                basePath = FilePath.sharedDirectory.relativePath
                workingPath = FilePath.workingDirectory.relativePath
                tempPath = FilePath.cacheDirectory.relativePath
            }
        #else
            basePath = FilePath.sharedDirectory.relativePath
            workingPath = FilePath.workingDirectory.relativePath
            tempPath = FilePath.cacheDirectory.relativePath
        #endif

        startOptionsURL = URL(fileURLWithPath: basePath).appendingPathComponent(ExtensionStartOptions.snapshotFileName)
        lastGoodStartOptionsURL = URL(fileURLWithPath: basePath).appendingPathComponent(ExtensionStartOptions.lastGoodSnapshotFileName)

        #if os(macOS)
            if Variant.useSystemExtension {
                let socketPath = basePath + "/command.sock"
                let machServiceName = AppConfiguration.systemExtensionMachServiceName
                xpcService = CommandXPCService(socketPath: socketPath)
                xpcListener = NSXPCListener(machServiceName: machServiceName)
                xpcListener.delegate = xpcService
            }
        #endif

        let requestedOptions = try resolveStartOptions(startOptions, operationID: operationID, attemptID: attemptID)
        let effectiveOptions = ExtensionStartOptions.persistable(requestedOptions)
        do {
            try validateStartOptions(effectiveOptions)
            DiagnosticsLog.record("tunnel.options.validated", result: .pass, operation: operationID, attempt: attemptID)
        } catch {
            let nsError = error as NSError
            DiagnosticsLog.record("tunnel.options.validated", result: .fail, operation: operationID, attempt: attemptID,
                                   errorDomain: nsError.domain, errorCode: nsError.code)
            throw error
        }
        do {
            try applyStartOptions(effectiveOptions)
            DiagnosticsLog.record("tunnel.options.applied", result: .pass, operation: operationID, attempt: attemptID)
        } catch {
            let nsError = error as NSError
            DiagnosticsLog.record("tunnel.options.applied", result: .fail, operation: operationID, attempt: attemptID,
                                   errorDomain: nsError.domain, errorCode: nsError.code)
            throw error
        }
        let options = LibboxSetupOptions()
        options.basePath = basePath
        options.workingPath = workingPath
        options.tempPath = tempPath

        options.logMaxLines = 3000
        options.debug = Variant.inDebug
        options.crashReportSource = "NetworkExtension"
        options.appVersion = Bundle.application.versionNumber
        options.appMarketingVersion = Bundle.application.version
        options.platformMetadata = platformMetadata()

        #if os(iOS)
            let commandPort = effectiveOptions["commandServerPort"] as? NSNumber
            let commandSecret = effectiveOptions["commandServerSecret"] as? String
            DiagnosticsLog.record("tunnel.command.transport", operation: operationID, attempt: attemptID,
                                        details: "mode=\(commandPort != nil && commandSecret != nil ? "isolated" : "shared") passedPort=\(commandPort != nil) passedSecret=\(commandSecret != nil) container=\(FilePath.hasSharedContainer)")
            if commandPort != nil || commandSecret != nil || !FilePath.hasSharedContainer {
                // Fail closed: never expose gRPC over localhost with an empty,
                // stale or malformed authentication secret.
                guard IsolatedCommandTransport.validCredentials(
                    port: commandPort, secret: commandSecret
                ), let commandPort, let commandSecret else {
                    throw ExtensionStartupError(
                        "(packet-tunnel) isolated command transport requires the " +
                        "current app's secure start options; start VPN from Dashboard."
                    )
                }
                options.commandServerListenPort = commandPort.int32Value
                options.commandServerSecret = commandSecret
            }
        #elseif os(tvOS)
            if let port = effectiveOptions["commandServerPort"] as? NSNumber {
                options.commandServerListenPort = port.int32Value
            }
            if let secret = effectiveOptions["commandServerSecret"] as? String {
                options.commandServerSecret = secret
            }
        #endif

        #if os(macOS)
            options.oomKillerEnabled = (effectiveOptions["oomKillerEnabled"] as? NSNumber)?.boolValue ?? false
            let oomMemoryLimitMB = (effectiveOptions["oomMemoryLimitMB"] as? NSNumber)?.int64Value ?? 0
            options.oomMemoryLimit = oomMemoryLimitMB * 1024 * 1024
            options.oomKillerDisabled = !((effectiveOptions["oomKillerKillConnections"] as? NSNumber)?.boolValue ?? false)
        #else
            options.oomKillerEnabled = true
        #endif
        options.powerReportEnabled = (effectiveOptions["powerReportEnabled"] as? NSNumber)?.boolValue ?? false

        var setupError: NSError?
        LibboxSetup(options, &setupError)
        if let setupError {
            DiagnosticsLog.record("tunnel.libbox.setup", result: .fail, operation: operationID, attempt: attemptID,
                                   errorDomain: setupError.domain, errorCode: setupError.code)
            throw ExtensionStartupError("(packet-tunnel) error: setup service: \(setupError.localizedDescription)")
        }
        DiagnosticsLog.record("tunnel.libbox.setup", result: .pass, operation: operationID, attempt: attemptID)
        LibboxPromoteOOMDraft()
        LibboxDiscardPowerReportDraft()

        var error: NSError?
        let platform = ExtensionPlatformInterface(self)
        platformInterface = platform
        commandServer = LibboxNewCommandServer(platform, platform, &error)
        guard let commandServer, error == nil else {
            let error = error ?? NSError(domain: "ExtensionProvider.CommandServer", code: 1)
            DiagnosticsLog.record("tunnel.command.create", result: .fail, operation: operationID, attempt: attemptID,
                                   errorDomain: error.domain, errorCode: error.code)
            throw ExtensionStartupError("(packet-tunnel): create command server error: \(error.localizedDescription)")
        }
        DiagnosticsLog.record("tunnel.command.create", result: .pass, operation: operationID, attempt: attemptID)
        do {
            try commandServer.start()
            DiagnosticsLog.record("tunnel.command.start", result: .pass, operation: operationID, attempt: attemptID)
        } catch {
            let nsError = error as NSError
            DiagnosticsLog.record("tunnel.command.start", result: .fail, operation: operationID, attempt: attemptID,
                                   errorDomain: nsError.domain, errorCode: nsError.code)
            throw ExtensionStartupError("(packet-tunnel): start command server error: \(error.localizedDescription)")
        }

        #if os(macOS)
            if Variant.useSystemExtension {
                xpcListener.resume()
                Self.logger.info("set Command Server")
                xpcService.commandServer = commandServer
            }
        #endif

        do {
            let serviceBegan = Date()
            try startService()
            DiagnosticsLog.record("tunnel.service.start", result: .pass, operation: operationID, attempt: attemptID,
                                   durationMs: Int(Date().timeIntervalSince(serviceBegan) * 1000))
        } catch {
            let nsError = error as NSError
            DiagnosticsLog.record("tunnel.service.start", result: .fail, operation: operationID, attempt: attemptID,
                                   errorDomain: nsError.domain, errorCode: nsError.code)
            #if os(macOS)
                if Variant.useSystemExtension {
                    xpcService.markServiceNotReady(error)
                }
            #endif
            throw error
        }
        // Promote only after the service has actually started. A failed candidate
        // must never replace the previous last-known-good configuration.
        #if os(iOS)
        if FilePath.hasSharedContainer, let startOptionsURL,
           startOptions?["configContent"] != nil, operationID != nil {
            do {
                let committed = try ExtensionStartOptions.commitSuccessfulStart(requestedOptions, to: startOptionsURL)
                DiagnosticsLog.record("tunnel.snapshot.persist", result: committed ? .pass : .unknown,
                                      operation: operationID, attempt: attemptID, details: committed ? nil : "noExpectedRevisionOrIDs")
            } catch {
                let error = error as NSError
                DiagnosticsLog.record("tunnel.snapshot.persist", result: .fail, operation: operationID, attempt: attemptID,
                                      errorDomain: error.domain, errorCode: error.code)
            }
        }
        #endif
        do {
            try persistLastGoodStartOptions(effectiveOptions)
            DiagnosticsLog.record("tunnel.lastgood.persist", result: .pass, operation: operationID, attempt: attemptID)
        } catch {
            DiagnosticsLog.record("tunnel.lastgood.persist", result: .fail, operation: operationID, attempt: attemptID,
                                    errorDomain: (error as NSError).domain, errorCode: (error as NSError).code)
            Self.logger.error("Unable to persist last-good start options: \(error.localizedDescription)")
        }
        writeMessage("(packet-tunnel): Here I stand")
        #if os(iOS)
            screenStateObserver = ScreenStateObserver(commandServer: commandServer)
        #endif
        #if os(macOS)
            if Variant.useSystemExtension {
                xpcService.markServiceReady()
            }
        #endif
        #if os(iOS)
            if #available(iOS 18.0, *) {
                ControlCenter.shared.reloadControls(ofKind: ExtensionProfile.controlKind)
            }
        #endif
    }

    func writeMessage(_ message: String, level: LogLevel = .error) {
        if let commandServer {
            commandServer.writeMessage(Int32(level.rawValue), message: message)
        }
    }

    private func startService() throws {
        guard let commandServer else { throw ExtensionStartupError("VPN command server unavailable") }
        guard let configContent = tunnelOptions?["configContent"] as? String else {
            throw ExtensionStartupError("(packet-tunnel) error: missing configContent in tunnel options")
        }

        let options = LibboxOverrideOptions()
        do {
            try commandServer.startOrReloadService(configContent, options: options)
        } catch {
            throw ExtensionStartupError("(packet-tunnel) error: start service: \(error.localizedDescription)")
        }
        #if os(macOS)
            if !Variant.useSystemExtension, commandServer.needWIFIState() {
                locationManager = CLLocationManager()
                locationDelegate = stubLocationDelegate()
                locationManager!.delegate = locationDelegate
                locationManager!.requestLocation()
            }
        #endif
    }

    #if os(macOS)

        class stubLocationDelegate: NSObject, CLLocationManagerDelegate {
            func locationManagerDidChangeAuthorization(_: CLLocationManager) {}

            func locationManager(_: CLLocationManager, didUpdateLocations _: [CLLocation]) {}

            func locationManager(_: CLLocationManager, didFailWithError _: Error) {}
        }

    #endif

    func stopService() { serviceQueue.sync { stopServiceLocked() } }

    private func stopServiceLocked() {
        do {
            try commandServer?.closeService()
        } catch {
            writeMessage("(packet-tunnel) stop service: \(error.localizedDescription)")
        }
        platformInterface?.reset()
    }

    func reloadService() async throws {
        try await serviceQueue.perform { [self] in
            #if os(iOS)
            if FilePath.hasSharedContainer {
                let directory = VPNSharedReload.directory(in: FilePath.sharedDirectory)
                if try VPNSharedReload.consume(in: directory, apply: { options, request in
                    DiagnosticsLog.record("tunnel.reload.request", operation: request.id.uuidString, details: "shared-libbox")
                    do {
                        try applyConfiguration(options, request: request)
                        DiagnosticsLog.record("tunnel.reload.applied", result: .pass, operation: request.id.uuidString)
                    } catch {
                        DiagnosticsLog.record("tunnel.reload.failed", result: .fail, operation: request.id.uuidString,
                                              errorDomain: (error as NSError).domain, errorCode: (error as NSError).code)
                        throw error
                    }
                }) { return }
            }
            #endif
            try reloadServiceLocked()
        }
    }

    private func reloadServiceLocked() throws {
        guard acceptingControls else { throw ExtensionStartupError("VPN service is stopped") }
        writeMessage("(packet-tunnel) reloading service")
        reasserting = true
        defer {
            reasserting = false
        }
        try startService()
    }

    private func releaseServiceResources() {
        acceptingControls = false
        activeOperation = nil
        activeAttempt = nil
        #if os(iOS)
        screenStateObserver?.cancel()
        screenStateObserver = nil
        #endif
        stopServiceLocked()
        commandServer?.close()
        commandServer = nil
        platformInterface = nil
        tunnelOptions = nil
        overridePreferences = nil
    }

    override open func stopTunnel(with reason: NEProviderStopReason) async {
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            VPNActivationTrace.mark("provider.stop.completed")
            DiagnosticsLog.record("tunnel.stop.completed", result: .pass,
                                  durationMs: Int((ProcessInfo.processInfo.systemUptime - began) * 1000),
                                  details: "reason=\(reason.rawValue) \(VPNActivationTrace.identity)")
        }
        paths.closeMonitor(stoppingSession: true)
        VPNActivationTrace.mark("provider.stop.reason.\(reason.rawValue)")
        DiagnosticsLog.record("tunnel.stop", details: "reason=\(reason.rawValue) \(VPNActivationTrace.identity)")
        _ = try? await serviceQueue.perform { [self] in
            writeMessage("(packet-tunnel) stopping, reason: \(reason)")
            releaseServiceResources()
        }
        #if os(macOS)
            if Variant.useSystemExtension {
                xpcService.markServiceNotReady(NSError(domain: "CommandXPC", code: -1, userInfo: [
                    NSLocalizedDescriptionKey: "Command server stopped",
                ]))
                xpcListener.invalidate()
                xpcListener = nil
                xpcService.commandServer = nil
                xpcService = nil
            }
            locationManager = nil
            locationDelegate = nil
        #endif
        #if os(iOS)
            if #available(iOS 18.0, *) {
                ControlCenter.shared.reloadControls(ofKind: ExtensionProfile.controlKind)
            }
        #endif
    }

    /// Process the active Strategy group's *current* selected child. Both the
    /// Dashboard and the Control Center use the same LX command for URLTest,
    /// so Smart base/white preference and 30-second healthy-node hold are
    /// enforced by the core, not duplicated in a widget process.
    private static func snapshotGroups(_ client: LibboxCommandClient) throws -> [OutboundGroup] {
        let iterator = try client.getGroups()
        var groups: [OutboundGroup] = []
        while iterator.hasNext() {
            if let group = iterator.next() {
                groups.append(OutboundGroup(group))
            }
        }
        return groups
    }

    private static func changeActiveNode() throws -> (previousNode: String, selectedNode: String) {
        let client = try CommandTarget.standaloneClient()
        let groups = try snapshotGroups(client)
        guard let previousNode = LXNextNodeSelection.activeLeafTag(in: groups) else {
            throw ExtensionStartupError("LX: текущий узел не определён")
        }
        guard let strategy = groups.first(where: { $0.tag == LXNextNodeSelection.strategyGroupTag }),
              strategy.type == "selector",
              let active = groups.first(where: { $0.tag == strategy.selected }) else {
            throw ExtensionStartupError("LX: активная стратегия не найдена")
        }

        switch active.type {
        case "urltest":
            // The Go URLTest group rotates the leaf of the active tier.
            // Strategy, Gemini and established connections stay unchanged.
            try client.selectOutbound(active.tag, outboundTag: LXNextNodeSelection.commandTag)
        case "selector":
            guard let next = LXNextNodeSelection.nextHealthyTag(
                current: active.selected,
                candidates: active.items.map { (tag: $0.tag, delayMs: $0.urlTestDelay) }
            ) else {
                throw ExtensionStartupError("В выбранном режиме нет другого доступного узла")
            }
            try client.selectOutbound(active.tag, outboundTag: next)
        default:
            throw ExtensionStartupError("Этот режим не поддерживает ручную смену узла")
        }

        // A successful RPC alone is not sufficient: verify the *live* route,
        // including nested Smart base -> white -> leaf groups. This prevents
        // the widget from reporting success when Dashboard still shows the
        // previous node.
        let updatedGroups = try snapshotGroups(client)
        guard let selectedNode = LXNextNodeSelection.activeLeafTag(in: updatedGroups),
              selectedNode != previousNode else {
            throw ExtensionStartupError("Команда отправлена, но активный узел не изменился")
        }
        return (previousNode, selectedNode)
    }

    // The system owns the provider instance; the protocol router below can
    // also be exercised without constructing an NEProvider in the host app.
    override open func handleAppMessage(_ messageData: Data, completionHandler: (@Sendable (Data?) -> Void)? = nil) {
        VPNProviderMessageRouter.respond(to: messageData, completion: completionHandler) { [self] data in
            await processAppMessage(data)
        }
    }

    private func processAppMessage(_ messageData: Data) async -> Data? {
        VPNActivationTrace.mark("provider.message")
        DiagnosticsLog.record("tunnel.message.entered", details: "bytes=\(messageData.count)")
        return await VPNProviderMessageRouter.handle(messageData, readReceipt: { [self] id in
            #if os(iOS)
            let ids = try? await serviceQueue.perform { [self] in (activeOperation, activeAttempt) }
            let (operation, attempt) = ids ?? (nil, nil)
            let stages: [String]
            if FilePath.hasSharedContainer {
                stages = []
            } else {
                stages = await Task.detached(priority: .utility) { DiagnosticsLog.startStages(operation: id.uuidString) }.value
            }
            return VPNStartReceipt(operation: operation, attempt: attempt, group: AppConfiguration.signingDiagnostics, stages: stages)
            #else
            return VPNStartReceipt(operation: nil, attempt: nil, group: "", stages: [])
            #endif
        }, changeNode: { [self] in
            try await serviceQueue.perform { [self] in
                guard acceptingControls else { throw ExtensionStartupError("VPN service is stopped") }
                return try Self.changeActiveNode()
            }
        }, apply: { [self] options, request in
            try await serviceQueue.perform { [self] in
                try applyConfiguration(options, request: request)
            }
        })
    }

    private func applyConfiguration(_ options: [String: NSObject], request: VPNReloadIPC.Request?) throws {
        guard acceptingControls, let previous = tunnelOptions, let startOptionsURL else {
            throw ExtensionStartupError("VPN service is stopped")
        }
        try validateStartOptions(options)
        let previousOptions = ExtensionStartOptions.persistable(previous)
        // The host supplies its pre-edit revision when storage is shared.
        // In isolated mode only this provider owns its local desired snapshot.
        let revision = try request?.expectedRevision ?? ExtensionStartOptions.revision(at: startOptionsURL)
        try applyStartOptions(options)
        do {
            try reloadServiceLocked()
            try persistLastGoodStartOptions(options)
            // Last fallible step: a rollback must never rewrite another writer's desired file.
            if request != nil {
                try ExtensionStartOptions.writeSnapshot(options, to: startOptionsURL, expectedRevision: revision)
            } else {
                try publishDesiredStartOptions(options, expected: previousOptions)
            }
        } catch {
            let applyError = error
            do {
                try applyStartOptions(previousOptions)
                try reloadServiceLocked()
            } catch {
                let failure = ExtensionStartupError("Apply failed: \(applyError.localizedDescription); rollback failed: \(error.localizedDescription)")
                acceptingControls = false
                cancelTunnelWithError(failure)
                throw failure
            }
            try persistLastGoodStartOptions(previousOptions)
            throw applyError
        }
    }

    override open func sleep() async {
        _ = try? await serviceQueue.perform { [self] in commandServer?.pause() }
    }

    override open func wake() {
        serviceQueue.sync { commandServer?.wake() }
    }
}

/// Protocol and callback dispatch independent of Apple's extension-process
/// construction. The provider supplies serialized live operations; unit tests
/// supply deterministic operations and exercise the exact same routing.
enum VPNProviderMessageRouter {
    private static let logger = Logger(category: "ExtensionProvider")

    static func respond(to data: Data, completion: (@Sendable (Data?) -> Void)?,
                        handler: @escaping (Data) async -> Data?) {
        Task {
            let answer = await handler(data)
            completion?(answer)
        }
    }

    private static func widgetControlReply(
        ok: Bool, error: String? = nil, previousNode: String? = nil, selectedNode: String? = nil
    ) -> Data {
        var payload: [String: Any] = [
            "ok": ok,
            "error": error ?? "",
        ]
        if let previousNode { payload["previousNode"] = previousNode }
        if let selectedNode { payload["selectedNode"] = selectedNode }
        return (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
    }

    static func handle(_ messageData: Data,
                       readReceipt: (UUID) async -> VPNStartReceipt,
                       changeNode: () async throws -> (previousNode: String, selectedNode: String),
                       apply: ([String: NSObject], VPNReloadIPC.Request?) async throws -> Void) async -> Data? {
        #if os(iOS)
        let prefix = VPNStartReceipt.prefix
        if messageData.count == prefix.utf8.count + 36,
           let message = String(data: messageData, encoding: .utf8), message.hasPrefix(prefix),
           let id = UUID(uuidString: String(message.dropFirst(prefix.count))) {
            DiagnosticsLog.record("tunnel.receipt.request", operation: id.uuidString)
            let receipt = await readReceipt(id)
            let attempt = receipt.attempt
            let reply = try? JSONEncoder().encode(receipt)
            DiagnosticsLog.record("tunnel.receipt.reply", result: reply == nil ? .fail : .pass,
                                  operation: id.uuidString, attempt: attempt, details: "bytes=\(reply?.count ?? 0)")
            return reply
        }
        #endif
        // The control command must be recognized BEFORE the legacy settings
        // decoder. Otherwise a widget tap would trigger reloadService().
        if let request = try? JSONDecoder().decode(LXWidgetControlRequest.self, from: messageData) {
            guard request.version == 1, request.lxControl == "changeNode" else {
                return Self.widgetControlReply(ok: false, error: "Неизвестная команда LX")
            }
            do {
                let change = try await changeNode()
                logger.info("LX next-node widget changed the active leaf")
                return Self.widgetControlReply(
                    ok: true, previousNode: change.previousNode, selectedNode: change.selectedNode
                )
            } catch {
                logger.error("LX next-node widget command failed: \(error.localizedDescription)")
                return Self.widgetControlReply(ok: false, error: error.localizedDescription)
            }
        }
        let request = try? PropertyListDecoder().decode(VPNReloadIPC.Request.self, from: messageData)
        if let request { DiagnosticsLog.record("tunnel.reload.request", operation: request.id.uuidString) }
        do {
            let options = try ExtensionStartOptions.decode(request?.payload ?? messageData)
            try await apply(options, request)
            guard let request else { return nil }
            DiagnosticsLog.record("tunnel.reload.applied", result: .pass, operation: request.id.uuidString)
            return try JSONEncoder().encode(VPNReloadIPC.Reply(id: request.id, error: nil))
        } catch {
            guard let request else { return error.localizedDescription.data(using: .utf8) }
            DiagnosticsLog.record("tunnel.reload.failed", result: .fail, operation: request.id.uuidString,
                                  errorDomain: (error as NSError).domain, errorCode: (error as NSError).code)
            return try? JSONEncoder().encode(VPNReloadIPC.Reply(id: request.id, error: error.localizedDescription))
        }
    }
}
