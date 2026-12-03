import Foundation
import GRDB
import Libbox

public extension Profile {
    nonisolated func updateRemoteProfile() async throws {
        guard type == .remote else { return }
        let remoteContent = try await HTTPClient.getStringAsync(remoteURL)
        try await BlockingIO.run {
            var error: NSError?
            LibboxCheckConfig(try LXProfileOverrides.normalizeWireGuardIdleForLX36(remoteContent), &error)
            if let error { throw error }
        }
        // Do not accept a new source which invalidates profile-specific edits.
        // This also covers inactive remote profiles, not just the active tunnel.
        if let profileID = id {
            let overrides = await SharedPreferences.lxOverridesJSON.get()
            let effective = try LXProfileOverrides.apply(remoteContent, profileID: profileID, storedJSON: overrides)
            try await BlockingIO.run {
                var error: NSError?
                LibboxCheckConfig(effective, &error)
                if let error { throw error }
            }
        }
        // Save the source too: a syntactically valid profile may fail to start.
        let previousContent = try await readAsync()
        if previousContent != remoteContent {
            try await writeAsync(remoteContent)
            do {
                try await onProfileUpdated()
            } catch {
                let applyError = error
                do {
                    try await writeAsync(previousContent)
                    try await onProfileUpdated()
                } catch {
                    throw NSError(domain: "Profile.RemoteUpdate", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "Обновление профиля не применено: \(applyError.localizedDescription). Не удалось полностью восстановить прежний профиль: \(error.localizedDescription).",
                        NSUnderlyingErrorKey: applyError
                    ])
                }
                throw applyError
            }
        }
        await MainActor.run { lastUpdated = Date() }
        try await ProfileManager.update(self)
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
