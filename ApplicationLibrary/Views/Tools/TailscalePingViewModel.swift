import Foundation
import Libbox
import Library
import SwiftUI

@MainActor
public final class TailscalePingViewModel: BaseViewModel {
    @Published public var isRunning = false
    private var runGate = DiagnosticRunGate()
    @Published public var latencyMs: Double = 0
    @Published public var isDirect: Bool = false
    @Published public var derpRegionCode: String = ""
    @Published public var endpoint: String = ""
    @Published public var peerRelay: String = ""
    @Published public var hasResult = false
    @Published public var pingError: String = ""
    @Published public var latencyHistory: [CGFloat] = []

    private let maxHistorySize = 30
    private var pingSession: LibboxTailscalePingSession?

    public func start(endpointTag: String, peerIP: String) {
        guard !isRunning else { return }
        let runID = runGate.begin()
        latencyHistory = []
        hasResult = false
        pingError = ""
        isRunning = true

        let handler = PingHandler(self, runID: runID)

        Task { [weak self] in
            do {
                let session = try await Task.detached {
                    try CommandTarget.standaloneClient().startTailscalePing(endpointTag, peerIP: peerIP, handler: handler)
                }.value
                guard let self, self.runGate.accepts(runID) else {
                        // Cancelled, completed, or replaced while the RPC was opening.
                        Task.detached { try? session.close() }
                        return
                    }
                    self.pingSession = session
            } catch {
                guard let self, self.runGate.accepts(runID) else { return }
                    self.runGate.end()
                self.isRunning = false
            }
        }
    }

    public func stop() {
        runGate.end()
        try? pingSession?.close()
        pingSession = nil
        isRunning = false
    }

    fileprivate func appendLatency(_ ms: Double) {
        latencyHistory.append(CGFloat(ms))
        if latencyHistory.count > maxHistorySize {
            latencyHistory.removeFirst()
        }
    }

    private final class PingHandler: NSObject, LibboxTailscalePingHandlerProtocol, @unchecked Sendable {
        private weak var viewModel: TailscalePingViewModel?
        private let runID: UUID

        init(_ viewModel: TailscalePingViewModel?, runID: UUID) {
            self.viewModel = viewModel
            self.runID = runID
        }

        func onPingResult(_ result: LibboxTailscalePingResult?) {
            guard let result else { return }
            let latencyMs = result.latencyMs
            let isDirect = result.isDirect
            let derpRegionCode = result.derpRegionCode
            let endpoint = result.endpoint
            let peerRelay = result.peerRelay
            let error = result.error
            DispatchQueue.main.async { [self] in
                guard let viewModel, viewModel.runGate.accepts(runID) else { return }
                if !error.isEmpty {
                    viewModel.pingError = error
                    return
                }
                viewModel.latencyMs = latencyMs
                viewModel.isDirect = isDirect
                viewModel.derpRegionCode = derpRegionCode
                viewModel.endpoint = endpoint
                viewModel.peerRelay = peerRelay
                viewModel.pingError = ""
                viewModel.hasResult = true
                viewModel.appendLatency(latencyMs)
            }
        }

        func onError(_: String?) {
            DispatchQueue.main.async { [self] in
                guard let viewModel, viewModel.runGate.accepts(runID) else { return }
                viewModel.runGate.end()
                viewModel.isRunning = false
                viewModel.pingSession = nil
            }
        }
    }
}
