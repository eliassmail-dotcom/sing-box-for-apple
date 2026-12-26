import Combine
import Foundation
import Libbox
import os
#if canImport(UIKit)
    import UIKit
#endif

private let logger = Logger(category: "CommandClient")

public struct LogEntry: Identifiable {
    public let id = UUID()
    public let level: Int
    public let message: String

    public init(level: Int, message: String) {
        self.level = level
        self.message = message
    }
}

public struct LogBuffer {
    public var entries: [LogEntry]
    /// Cumulative count of entries trimmed from the front since the last reset,
    /// letting consumers compute incremental deltas after the buffer saturates.
    public var droppedCount: Int

    public init(entries: [LogEntry] = [], droppedCount: Int = 0) {
        self.entries = entries
        self.droppedCount = droppedCount
    }

    public var totalCount: Int {
        droppedCount + entries.count
    }
}

public enum LogLevel: Int, CaseIterable, Identifiable {
    public var id: Self {
        self
    }

    case error = 2
    case warn = 3
    case info = 4
    case debug = 5
    case trace = 6

    public var name: String {
        switch self {
        case .error:
            return "Error"
        case .warn:
            return "Warn"
        case .info:
            return "Info"
        case .debug:
            return "Debug"
        case .trace:
            return "Trace"
        }
    }
}

public struct TrafficSnapshot {
    public var status: LibboxStatusMessage?
    public var uplinkHistory: [CGFloat]
    public var downlinkHistory: [CGFloat]

    public init(
        status: LibboxStatusMessage? = nil,
        uplinkHistory: [CGFloat] = Array(repeating: 0, count: 30),
        downlinkHistory: [CGFloat] = Array(repeating: 0, count: 30)
    ) {
        self.status = status
        self.uplinkHistory = uplinkHistory
        self.downlinkHistory = downlinkHistory
    }
}

// Access only on the serial connection queue; a fresh store must get the
// selected state before its very first event, even if the UI's initial sink
// ran while no store existed.
struct ConnectionFilterCache {
    private var applied: Int32?

    mutating func needsApply(_ state: Int32) -> Bool {
        guard applied != state else { return false }
        applied = state
        return true
    }
}

public class CommandClient: ObservableObject {
    public enum ConnectionType {
        case status
        case groups
        case log
        case clashMode
        case connections
        case outbounds
    }

    private let connectionTypes: [ConnectionType]
    private let logMaxLines: Int
    private let localOnly: Bool
    private var commandClient: LibboxCommandClient?
    private var connectTask: Task<Void, Never>?
    private var activeConnectionToken: UInt64 = 0
    private var groupEpoch = GroupReadEpoch()
    private var isConnecting = false
    private var suspended = false
    private var cancellables = Set<AnyCancellable>()
    @Published public var isConnected: Bool
    @Published public private(set) var isReconnecting = false
    @Published public private(set) var startedAt: Date?
    @Published public var lastError: String?
    // Coalesce traffic updates so SwiftUI re-renders once per status tick.
    @Published private var trafficSnapshot = TrafficSnapshot()
    public var status: LibboxStatusMessage? {
        trafficSnapshot.status
    }

    public var statusPublisher: AnyPublisher<LibboxStatusMessage?, Never> {
        $trafficSnapshot
            .map(\.status)
            .eraseToAnyPublisher()
    }

    @Published public var groups: [OutboundGroup]?
    @Published public var outbounds: [LibboxOutboundGroupItem]?
    @Published public var logBuffer = LogBuffer()
    /// The server always sends the saved log backlog as the first message after
    /// subscribing (even when it is empty), so until it arrives an empty buffer
    /// means "still loading", not "no logs".
    @Published public private(set) var initialLogsReceived = false
    @Published public var defaultLogLevel = 0
    @Published public var selectedLogLevel: Int?
    @Published public var clashModeList: [String]
    @Published public var clashMode: String

    @Published public var connectionStateFilter = ConnectionStateFilter.active
    @Published public var connectionSort = ConnectionSort.byDate
    @Published public var connections: [LibboxConnection]?
    // Connection events are applied, filtered and sorted off the main thread;
    // only the resulting snapshot hops back to the main actor, guarded by the
    // active connection token and the filter/sort values captured at submit
    // time (port of upstream sing-box-for-apple ca0cd94).
    private lazy var connectionQueue = DispatchQueue(label: "CommandClient.connections", qos: .userInitiated)
    private var connectionsStore: LibboxConnections?
    // Queue-confined; connectionsStore is created once and reused.
    private var connectionFilterCache = ConnectionFilterCache()

    public var uplinkHistory: [CGFloat] {
        trafficSnapshot.uplinkHistory
    }

    public var downlinkHistory: [CGFloat] {
        trafficSnapshot.downlinkHistory
    }

    // Batch processing for logs
    private var pendingLogs: [LogEntry] = []
    private var logBatchTimer: DispatchWorkItem?
    private let logBatchInterval: TimeInterval = 0.1 // 100ms batch window

    public init(_ connectionTypes: [ConnectionType], logMaxLines: Int = 3000, localOnly: Bool = false) {
        self.connectionTypes = connectionTypes
        self.logMaxLines = min(3000, max(1, logMaxLines))
        self.localOnly = localOnly
        clashModeList = []
        clashMode = ""
        isConnected = false
        #if canImport(UIKit)
            NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
                .sink { [weak self] _ in
                    self?.suspend()
                }
                .store(in: &cancellables)
            NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
                .sink { [weak self] _ in
                    self?.resume()
                }
                .store(in: &cancellables)
        #endif
    }

    public convenience init(_ connectionType: ConnectionType, logMaxLines: Int = 300, localOnly: Bool = false) {
        self.init([connectionType], logMaxLines: logMaxLines, localOnly: localOnly)
    }

    public func setupMockData() {
        isConnected = true
        clashModeList = ["rule", "global", "direct"]
        clashMode = "rule"
        trafficSnapshot = TrafficSnapshot(
            uplinkHistory: Array(repeating: CGFloat(1000), count: 30),
            downlinkHistory: Array(repeating: CGFloat(5000), count: 30)
        )
    }

    public func connect() {
        if isConnected || isConnecting || suspended {
            return
        }
        startConnection()
    }

    private func startConnection() {
        groupEpoch.advance()
        groups = nil
        if let commandClient {
            try? commandClient.disconnect()
            self.commandClient = nil
        }
        isConnecting = true
        activeConnectionToken &+= 1
        let token = activeConnectionToken
        connectTask = Task { [weak self] in
            await self?.performConnection(token: token)
        }
    }

    public func disconnect() {
        suspended = false
        isReconnecting = false
        closeConnection()
        if isConnected {
            isConnected = false
        }
        startedAt = nil
    }

    private func closeConnection() {
        if let connectTask {
            connectTask.cancel()
            self.connectTask = nil
        }
        isConnecting = false
        activeConnectionToken &+= 1
        groupEpoch.advance()
        groups = nil
        if let commandClient {
            try? commandClient.disconnect()
            self.commandClient = nil
        }
    }

    private func suspend() {
        guard !localOnly, CommandTarget.isRemote, isConnected || isConnecting else {
            return
        }
        closeConnection()
        suspended = true
    }

    private func resume() {
        guard suspended else {
            return
        }
        suspended = false
        isReconnecting = true
        startConnection()
    }

    /// Force a fresh group snapshot after returning from Control Center.
    /// The push subscription normally handles changes; this pull covers a
    /// missed/suspended update without restarting the VPN or changing routes.
    @MainActor
    public func refreshGroups() {
        guard isConnected, connectionTypes.contains(.groups), !CommandTarget.isRemote else {
            return
        }
        let token = activeConnectionToken
        let revision = groupEpoch.advance()
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                guard let client = LibboxNewStandaloneCommandClient() else { return }
                defer { try? client.disconnect() }
                let iterator = try client.getFullGroups()
                var fresh: [OutboundGroup] = []
                while iterator.hasNext() {
                    if let group = iterator.next() { fresh.append(OutboundGroup(group)) }
                }
                await MainActor.run {
                    guard let self, self.isConnected, self.activeConnectionToken == token,
                          self.groupEpoch.accepts(revision), !CommandTarget.isRemote else {
                        return
                    }
                    if self.groups != fresh { self.groups = fresh }
                }
            } catch {
                // The existing group subscription continues to retry; a one-
                // shot refresh failure must not bring down the Dashboard.
                logger.debug("LX refreshGroups: \(error.localizedDescription)")
            }
        }
    }

    public func loadStartedAt() {
        guard isConnected, startedAt == nil else { return }
        let token = activeConnectionToken
        Task.detached { [weak self] in
            guard let client = try? CommandTarget.standaloneClient() else { return }
            var value: Int64 = 0
            try? client.getStartedAt(&value)
            guard value > 0 else { return }
            let date = Date(timeIntervalSince1970: Double(value) / 1000)
            await MainActor.run {
                guard let self, self.activeConnectionToken == token, self.isConnected else { return }
                self.startedAt = date
            }
        }
    }

    private func flushPendingLogs() {
        logBatchTimer = nil
        guard !pendingLogs.isEmpty else { return }

        // Build the new buffer locally so subscribers see a single, consistent publish.
        var buffer = logBuffer
        buffer.entries.append(contentsOf: pendingLogs)
        pendingLogs.removeAll()
        if buffer.entries.count > logMaxLines {
            let removeCount = buffer.entries.count - logMaxLines
            buffer.entries.removeFirst(removeCount)
            buffer.droppedCount += removeCount
        }
        logBuffer = buffer
    }

    public func clearLogs() {
        logBatchTimer?.cancel()
        logBatchTimer = nil
        pendingLogs.removeAll()
        logBuffer = LogBuffer()
    }

    public func filterConnectionsNow() {
        guard let store = connectionsStore else {
            return
        }
        updateConnections(store, events: nil)
    }

    private func updateConnections(_ store: LibboxConnections, events: LibboxConnectionEvents?) {
        let token = activeConnectionToken
        let state = connectionStateFilter
        let sort = connectionSort
        connectionQueue.async { [weak self] in
            guard let self else { return }
            let rawState = Int32(state.rawValue)
            if self.connectionFilterCache.needsApply(rawState) {
                store.filterState(rawState)
            }
            if let events {
                store.apply(events)
            }
            switch sort {
            case .byDate:
                store.sortByDate()
            case .byTraffic:
                store.sortByTraffic()
            case .byTrafficTotal:
                store.sortByTrafficTotal()
            }
            let connectionIterator = store.iterator()!
            var snapshot: [LibboxConnection] = []
            while connectionIterator.hasNext() {
                snapshot.append(connectionIterator.next()!)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.activeConnectionToken == token,
                      self.connectionStateFilter == state, self.connectionSort == sort else { return }
                self.connections = snapshot
            }
        }
    }

    private func initializeConnectionFilterState() async {
        let newFilter: ConnectionStateFilter = await .init(rawValue: SharedPreferences.connectionStateFilter.get()) ?? .active
        let newSort: ConnectionSort = await .init(rawValue: SharedPreferences.connectionSort.get()) ?? .byDate
        await MainActor.run {
            connectionStateFilter = newFilter
            connectionSort = newSort
        }
    }

    private nonisolated func performConnection(token: UInt64) async {
        if connectionTypes.contains(.connections) {
            await initializeConnectionFilterState()
        }

        let clientOptions = LibboxCommandClientOptions()
        for connectionType in connectionTypes {
            switch connectionType {
            case .status:
                clientOptions.addCommand(LibboxCommandStatus)
            case .groups:
                clientOptions.fullGroups = true
                clientOptions.addCommand(LibboxCommandGroup)
            case .log:
                clientOptions.addCommand(LibboxCommandLog)
            case .clashMode:
                clientOptions.addCommand(LibboxCommandClashMode)
            case .connections:
                clientOptions.addCommand(LibboxCommandConnections)
            case .outbounds:
                clientOptions.addCommand(LibboxCommandOutbounds)
            }
        }
        clientOptions.statusInterval = Int64(NSEC_PER_SEC)
        let client: LibboxCommandClient
        if !localOnly, let server = CommandTarget.remoteServer {
            var clientError: NSError?
            let remoteClient = LibboxNewRemoteCommandClient(clientHandler(self, connectionToken: token), clientOptions, CommandTarget.libboxOptions(server), &clientError)
            if let clientError {
                await reportConnectError(token: token, error: clientError)
                await finishConnectionAttempt(token: token, client: nil)
                return
            }
            client = remoteClient!
        } else {
            client = LibboxNewCommandClient(clientHandler(self, connectionToken: token), clientOptions)!
        }
        do {
            try client.connect()
        } catch {
            await reportConnectError(token: token, error: error)
            await finishConnectionAttempt(token: token, client: nil)
            return
        }
        await finishConnectionAttempt(token: token, client: client)
    }

    private func reportConnectError(token: UInt64, error: Error) async {
        await MainActor.run { [self] in
            guard token == activeConnectionToken else { return }
            lastError = error.localizedDescription
            if isConnected {
                isConnected = false
            }
            isReconnecting = false
            startedAt = nil
        }
    }

    private func finishConnectionAttempt(token: UInt64, client: LibboxCommandClient?) async {
        await MainActor.run { [self] in
            guard token == activeConnectionToken else {
                if let client {
                    try? client.disconnect()
                }
                return
            }
            isConnecting = false
            connectTask = nil
            if let client {
                commandClient = client
            }
        }
    }

    private class clientHandler: NSObject, LibboxCommandClientHandlerProtocol {
        private let commandClient: CommandClient
        private let connectionToken: UInt64

        init(_ commandClient: CommandClient, connectionToken: UInt64) {
            self.commandClient = commandClient
            self.connectionToken = connectionToken
        }

        private func isActiveConnection() -> Bool {
            commandClient.activeConnectionToken == connectionToken
        }

        func connected() {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                if commandClient.connectionTypes.contains(.log) {
                    commandClient.initialLogsReceived = false
                    commandClient.clearLogs()
                }
                commandClient.lastError = nil
                commandClient.isConnected = true
                commandClient.isReconnecting = false
                if commandClient.startedAt != nil {
                    commandClient.startedAt = nil
                    commandClient.loadStartedAt()
                }
            }
        }

        func disconnected(_ message: String?) {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                if let message {
                    commandClient.lastError = message
                }
                commandClient.groupEpoch.advance()
                commandClient.groups = nil
                commandClient.isConnected = false
                commandClient.isReconnecting = false
                commandClient.startedAt = nil
            }
            if let message {
                logger.debug("client disconnected: \(message)")
            }
        }

        func setDefaultLogLevel(_ level: Int32) {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                commandClient.defaultLogLevel = Int(level)
            }
        }

        func clearLogs() {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                commandClient.clearLogs()
            }
        }

        func writeLogs(_ messageList: (any LibboxLogIteratorProtocol)?) {
            guard let messageList else {
                return
            }
            guard isActiveConnection() else { return }

            // Collect new logs
            var newLogs: [LogEntry] = []
            // The core iterator is a foreign-code boundary. A malformed or
            // interrupted iterator must not crash the app. Bound the retained
            // backlog before enqueueing UI work, even if a core sends a huge batch.
            let cap = max(1, commandClient.logMaxLines)
            while messageList.hasNext() {
                guard let logEntry = messageList.next() else { break }
                let message = logEntry.message
                let bounded = String(decoding: message.utf8.prefix(4096), as: UTF8.self)
                newLogs.append(LogEntry(level: Int(logEntry.level), message: bounded))
                if newLogs.count >= cap * 2 {
                    newLogs.removeFirst(newLogs.count - cap)
                }
            }
            if newLogs.count > cap { newLogs.removeFirst(newLogs.count - cap) }

            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                if !commandClient.initialLogsReceived {
                    commandClient.initialLogsReceived = true
                }
                guard !newLogs.isEmpty else { return }
                commandClient.pendingLogs.append(contentsOf: newLogs)
                if commandClient.pendingLogs.count > cap {
                    commandClient.pendingLogs.removeFirst(commandClient.pendingLogs.count - cap)
                }
                if commandClient.logBatchTimer == nil {
                    if commandClient.logBuffer.entries.isEmpty {
                        // First batch after connect: paint the backlog immediately
                        // instead of waiting out the batch window.
                        commandClient.flushPendingLogs()
                    } else {
                        let workItem = DispatchWorkItem { [weak commandClient] in
                            guard let commandClient else { return }
                            commandClient.flushPendingLogs()
                        }
                        commandClient.logBatchTimer = workItem
                        DispatchQueue.main.asyncAfter(deadline: .now() + commandClient.logBatchInterval, execute: workItem)
                    }
                }
            }
        }

        func writeStatus(_ message: LibboxStatusMessage?) {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                var snapshot = commandClient.trafficSnapshot
                snapshot.status = message
                if let message, message.trafficAvailable {
                    snapshot.uplinkHistory.removeFirst()
                    snapshot.uplinkHistory.append(CGFloat(message.uplink))

                    snapshot.downlinkHistory.removeFirst()
                    snapshot.downlinkHistory.append(CGFloat(message.downlink))
                }
                commandClient.trafficSnapshot = snapshot
            }
        }

        func writeGroups(_ groups: LibboxOutboundGroupIteratorProtocol?) {
            guard let groups else {
                return
            }
            var snapshot: [OutboundGroup] = []
            while groups.hasNext() {
                guard let group = groups.next() else { return }
                snapshot.append(OutboundGroup(group))
            }
            // Compare with the published graph, including any foreground
            // pull. A stream frame takes precedence over an older pull.
            let newGroups = snapshot
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                commandClient.groupEpoch.advance()
                if commandClient.groups != newGroups { commandClient.groups = newGroups }
            }
        }

        func writeOutbounds(_ message: (any LibboxOutboundGroupItemIteratorProtocol)?) {
            guard let message else { return }
            guard isActiveConnection() else { return }
            var newOutbounds: [LibboxOutboundGroupItem] = []
            while message.hasNext() {
                newOutbounds.append(message.next()!)
            }
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                commandClient.outbounds = newOutbounds
            }
        }

        func initializeClashMode(_ modeList: LibboxStringIteratorProtocol?, currentMode: String?) {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                commandClient.clashModeList = modeList!.toArray()
                commandClient.clashMode = currentMode!
            }
        }

        func updateClashMode(_ newMode: String?) {
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                commandClient.clashMode = newMode!
            }
        }

        func write(_ events: LibboxConnectionEvents?) {
            guard let events else {
                return
            }
            DispatchQueue.main.async { [self] in
                guard isActiveConnection() else { return }
                if commandClient.connectionsStore == nil {
                    commandClient.connectionsStore = LibboxNewConnections()
                }
                if let store = commandClient.connectionsStore {
                    commandClient.updateConnections(store, events: events)
                }
            }
        }

        // lx: SPEC 018 — structured DNS-query events (CommandDNS).
        // The SFI UI has no DNS-queries screen yet, so events are accepted and dropped.
        func write(_ query: LibboxDnsQuery?) {
        }
    }
}

public enum ConnectionStateFilter: Int, CaseIterable, Identifiable {
    public var id: Self {
        self
    }

    case all
    case active
    case closed
}

public extension ConnectionStateFilter {
    var name: String {
        switch self {
        case .all:
            return NSLocalizedString("All", comment: "")
        case .active:
            return NSLocalizedString("Active", comment: "")
        case .closed:
            return NSLocalizedString("Closed", comment: "")
        }
    }
}

public enum ConnectionSort: Int, CaseIterable, Identifiable {
    public var id: Self {
        self
    }

    case byDate
    case byTraffic
    case byTrafficTotal
}

public extension ConnectionSort {
    var name: String {
        switch self {
        case .byDate:
            return NSLocalizedString("Date", comment: "")
        case .byTraffic:
            return NSLocalizedString("Traffic", comment: "")
        case .byTrafficTotal:
            return NSLocalizedString("Traffic Total", comment: "")
        }
    }
}
