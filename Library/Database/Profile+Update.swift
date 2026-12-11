import Foundation
import GRDB
import Libbox

// Serialize manual, dashboard and scheduled refreshes of the same profile.
actor RemoteProfileRefreshGate {
    static let shared = RemoteProfileRefreshGate()
    private var active = Set<Int64>()
    func begin(_ id: Int64) -> Bool { active.insert(id).inserted }
    func end(_ id: Int64) { active.remove(id) }
}

// A download is an immutable snapshot. Applying it still goes through the
// existing per-profile transaction gate, and stale snapshots are rejected.
public struct RemoteProfileDownload: Sendable {
    let profileID: Int64
    let path: String
    let url: String?
    let lastUpdated: Date?
    let previousContent: String
    let remoteContent: String

    nonisolated func matches(id: Int64, path: String, url: String?, lastUpdated: Date?, content: String) -> Bool {
        profileID == id && self.path == path && self.url == url &&
            self.lastUpdated == lastUpdated && previousContent == content
    }
}

public extension Profile {
    nonisolated static func downloadRemoteProfile(_ profileID: Int64) async throws -> RemoteProfileDownload {
        try Task.checkCancellation()
        guard let current = try await ProfileManager.get(profileID), current.type == .remote else {
            throw Self.remoteUpdateConflict()
        }
        let sourcePath = current.path
        let sourceURL = current.remoteURL
        let timestamp = current.persistedLastUpdated
        let previousContent = try await current.readAsync()
        let remoteContent = try await HTTPClient.getStringAsync(sourceURL)
        try Task.checkCancellation()
        return RemoteProfileDownload(profileID: profileID, path: sourcePath, url: sourceURL,
                                     lastUpdated: timestamp, previousContent: previousContent, remoteContent: remoteContent)
    }

    nonisolated func updateRemoteProfile(download: RemoteProfileDownload? = nil) async throws {
        guard type == .remote, let profileID = id else { return }
        guard await RemoteProfileRefreshGate.shared.begin(profileID) else {
            throw Self.remoteUpdateConflict()
        }
        do {
            try await updateRemoteProfileTransaction(profileID, download: download)
            await RemoteProfileRefreshGate.shared.end(profileID)
        } catch {
            await RemoteProfileRefreshGate.shared.end(profileID)
            throw error
        }
    }

    private nonisolated static func remoteUpdateConflict() -> NSError {
        NSError(domain: "Profile.RemoteUpdate", code: 3, userInfo: [
            NSLocalizedDescriptionKey: "Профиль или его настройки изменились. Повторите обновление."
        ])
    }

    private nonisolated func updateRemoteProfileTransaction(_ profileID: Int64, download: RemoteProfileDownload?) async throws {
        guard let current = try await ProfileManager.get(profileID),
              current.type == .remote, current.path == path, current.remoteURL == remoteURL else {
            throw Self.remoteUpdateConflict()
        }
        let sourcePath = current.path
        let sourceURL = current.remoteURL
        let timestampBeforeDownload = current.persistedLastUpdated
        let previousContent = try await current.readAsync()
        let overrides = await SharedPreferences.lxOverridesJSON.get()
        let remoteContent: String
        if let download {
            guard download.matches(id: profileID, path: sourcePath, url: sourceURL,
                                   lastUpdated: timestampBeforeDownload, content: previousContent) else {
                throw Self.remoteUpdateConflict()
            }
            remoteContent = download.remoteContent
        } else {
            remoteContent = try await HTTPClient.getStringAsync(sourceURL)
        }
        try await BlockingIO.run {
            var error: NSError?
            LibboxCheckConfig(try LXProfileOverrides.normalizeWireGuardIdleForLX36(remoteContent), &error)
            if let error { throw error }
            let effective = try LXProfileOverrides.apply(remoteContent, profileID: profileID, storedJSON: overrides)
            LibboxCheckConfig(effective, &error)
            if let error { throw error }
        }
        try Task.checkCancellation()
        guard let accepted = try await ProfileManager.get(profileID),
              accepted.type == .remote, accepted.path == sourcePath, accepted.remoteURL == sourceURL,
              accepted.persistedLastUpdated == timestampBeforeDownload,
              try await accepted.readAsync() == previousContent,
              await SharedPreferences.lxOverridesJSON.get() == overrides else {
            throw Self.remoteUpdateConflict()
        }
        var written = false
        do {
            if previousContent != remoteContent {
                try await accepted.writeAsync(remoteContent)
                written = true
                try await accepted.onProfileUpdated()
            }
            try Task.checkCancellation()
            guard try await accepted.readAsync() == remoteContent,
                  await SharedPreferences.lxOverridesJSON.get() == overrides else {
                throw Self.remoteUpdateConflict()
            }
            let timestamp = Date()
            try await ProfileManager.markRemoteUpdated(profileID, path: sourcePath, url: sourceURL, at: timestamp)
            await MainActor.run { lastUpdated = timestamp }
        } catch {
            let applyError = error
            if written {
                do {
                    // A concurrent editor owns a different revision. Never overwrite it.
                    guard let latest = try await ProfileManager.get(profileID),
                          latest.type == .remote, latest.path == sourcePath,
                          latest.remoteURL == sourceURL,
                          try await latest.readAsync() == remoteContent else {
                        throw Self.remoteUpdateConflict()
                    }
                    try await latest.writeAsync(previousContent)
                    try await latest.onProfileUpdated()
                } catch {
                    throw NSError(domain: "Profile.RemoteUpdate", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "Не удалось полностью восстановить прежний профиль.",
                        NSUnderlyingErrorKey: applyError
                    ])
                }
            }
            throw applyError
        }
    }

    nonisolated func onProfileUpdated() async throws {
        guard await SharedPreferences.selectedProfileID.get() == id else { return }
        guard let profile = try await ExtensionProfile.load() else {
            #if os(iOS)
                if !FilePath.hasSharedContainer {
                    DiagnosticsLog.record("vpn.snapshot.deferred", result: .unknown,
                                          details: "isolated storage; VPN manager not installed")
                    return
                }
            #endif
            throw NSError(domain: "Profile.Update", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "VPN manager unavailable while updating the active profile."
            ])
        }
        switch await profile.status {
        case .connected:
            try await profile.reloadService()
        case .disconnected, .invalid:
            #if os(iOS)
                try await profile.refreshDesiredStartOptions(allowDeferredWhenIsolated: true)
            #else
                try await profile.refreshDesiredStartOptions()
            #endif
        default:
            throw NSError(domain: "Profile.Update", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "VPN is transitioning; retry profile update after it connects or disconnects."
            ])
        }
    }
}
