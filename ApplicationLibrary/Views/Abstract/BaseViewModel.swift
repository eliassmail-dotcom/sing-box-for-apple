import Foundation
import SwiftUI

@MainActor
open class BaseViewModel: ObservableObject {
    @Published public var alert: AlertState?
    @Published public var isLoading = false

    public init() {}

    public func showError(_ error: Error, action: String) {
        alert = AlertState(action: action, error: error)
    }

    public func execute(_ operation: () async throws -> Void, action: String) async {
        do {
            try await operation()
        } catch {
            alert = AlertState(action: action, error: error)
        }
    }

    public func executeOnBackground(_ operation: @escaping @Sendable () async throws -> Void, action: String) async {
        do {
            try await operation()
        } catch {
            await MainActor.run {
                alert = AlertState(action: action, error: error)
            }
        }
    }
}

// A new run invalidates every callback and late session from the previous run.
struct DiagnosticRunGate {
    private(set) var active: UUID?

    mutating func begin() -> UUID {
        let id = UUID()
        active = id
        return id
    }

    func accepts(_ id: UUID) -> Bool { active == id }

    mutating func end() { active = nil }
}
