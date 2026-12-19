import Foundation
import Library

// gru: configurable binding behind the Dashboard Corp toggle. The card is
// deliberately profile-agnostic: which profile means "corp on" and which
// means "corp off" is user configuration, never a hard-coded profile name,
// tag or URL. Kept free of SwiftUI so the state machine is unit-testable.

/// The pair of profiles the Corp card switches between.
public struct CorpProfileBinding: Hashable {
    public let corpProfileID: Int64
    public let regularProfileID: Int64

    public init(corpProfileID: Int64, regularProfileID: Int64) {
        self.corpProfileID = corpProfileID
        self.regularProfileID = regularProfileID
    }

    public enum State: Hashable {
        /// The corp profile is the active profile.
        case on
        /// The regular profile is the active profile.
        case off
        /// The active profile is neither side of the binding.
        case unbound
    }

    /// Both sides configured to distinct existing-style IDs (> 0).
    public var isConfigured: Bool {
        corpProfileID > 0 && regularProfileID > 0 && corpProfileID != regularProfileID
    }

    /// nil means the binding itself is not configured yet.
    public func state(selectedProfileID: Int64) -> State? {
        guard isConfigured else { return nil }
        if selectedProfileID == corpProfileID { return .on }
        if selectedProfileID == regularProfileID { return .off }
        return .unbound
    }

    /// The profile the toggle should switch to from the current selection:
    /// on -> regular, off or unbound -> corp. nil when unconfigured.
    public func toggleTarget(selectedProfileID: Int64) -> Int64? {
        guard isConfigured else { return nil }
        return selectedProfileID == corpProfileID ? regularProfileID : corpProfileID
    }

    /// Keep the binding only while both profiles still exist, so a deleted
    /// profile surfaces as "reconfigure" instead of a broken toggle.
    public func validated(availableProfileIDs: [Int64]) -> CorpProfileBinding? {
        guard isConfigured,
              availableProfileIDs.contains(corpProfileID),
              availableProfileIDs.contains(regularProfileID) else { return nil }
        return self
    }
}

/// Persistence for the binding. Unset sides are stored as -1, matching the
/// selectedProfileID sentinel; the card treats that as "not configured".
public enum CorpProfileBindingStore {
    public static func load() async -> CorpProfileBinding {
        let corp = await SharedPreferences.corpToggleCorpProfileID.get()
        let regular = await SharedPreferences.corpToggleRegularProfileID.get()
        return CorpProfileBinding(corpProfileID: corp, regularProfileID: regular)
    }

    public static func save(_ binding: CorpProfileBinding) async {
        await SharedPreferences.corpToggleCorpProfileID.set(binding.corpProfileID)
        await SharedPreferences.corpToggleRegularProfileID.set(binding.regularProfileID)
    }
}
