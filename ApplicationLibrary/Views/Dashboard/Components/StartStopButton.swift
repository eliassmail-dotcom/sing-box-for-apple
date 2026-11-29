import Library
import NetworkExtension
import SwiftUI

@MainActor
public struct StartStopButton: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    private let showsRuntimeDuration: Bool
    private let customLabel: ((NEVPNStatus, Bool) -> AnyView)?
    private let onActivation: (() -> Void)?

    public init(showsRuntimeDuration: Bool = false, customLabel: ((NEVPNStatus, Bool) -> AnyView)? = nil, onActivation: (() -> Void)? = nil) {
        self.showsRuntimeDuration = showsRuntimeDuration
        self.customLabel = customLabel
        self.onActivation = onActivation
    }

    public var body: some View {
        Group {
            if let profile = environments.extensionProfile {
                ToggleConnectionButton(showsRuntimeDuration: showsRuntimeDuration, customLabel: customLabel, onActivation: onActivation)
                    .environmentObject(profile)
            } else {
                Button {} label: {
                    if let customLabel {
                        customLabel(.invalid, false)
                    } else {
                    #if os(tvOS)
                        Image(systemName: "play.fill")
                    #else
                        Label("Start", systemImage: "play.fill")
                    #endif
                    }
                }
                .labelStyle(.iconOnly)
                .disabled(true)
            }
        }
        .disabled(environments.emptyProfiles)
    }

    private struct ToggleConnectionButton: View {
        @EnvironmentObject private var environments: ExtensionEnvironments
        @EnvironmentObject private var profile: ExtensionProfile
        @State private var alert: AlertState?
        @State private var isStarting = false
        #if os(iOS)
            @Environment(\.horizontalSizeClass) private var horizontalSizeClass
        #endif
        let showsRuntimeDuration: Bool
        let customLabel: ((NEVPNStatus, Bool) -> AnyView)?
        let onActivation: (() -> Void)?

        var body: some View {
            Button {
                guard !isStarting, !profile.isTransitioning else { return }
                let shouldStart = !profile.status.isConnected
                isStarting = true
                onActivation?()
                Task { @MainActor in
                    await switchProfile(shouldStart)
                }
            } label: {
                if let customLabel {
                    customLabel(profile.status, isStarting)
                } else {
                #if os(iOS)
                    HStack(spacing: 8) {
                        if showsRuntimeDuration {
                            RuntimeDurationText(profile: profile)
                        }

                        if SidebarLayout.isEnabled(horizontalSizeClass) {
                            Image(systemName: profile.status.isConnected ? "stop.fill" : "play.fill")
                        } else if !profile.status.isConnected {
                            Label("Start", systemImage: "play.fill")
                                .padding(.horizontal, 12)
                        } else {
                            Label("Stop", systemImage: "stop.fill")
                        }
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: profile.status.isConnectedStrict)
                #elseif os(tvOS)
                    if !profile.status.isConnected {
                        Image(systemName: "play.fill")
                    } else {
                        Image(systemName: "stop.fill")
                    }
                #else
                    HStack(spacing: 8) {
                        RuntimeDurationText(profile: profile)

                        if !profile.status.isConnected {
                            Label("Start", systemImage: "play.fill")
                        } else {
                            Label("Stop", systemImage: "stop.fill")
                        }
                    }
                    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: profile.status.isConnectedStrict)
                #endif
                }
            }
            .labelStyle(.iconOnly)
            #if os(iOS)
                .modifier(PrimaryTintModifier())
            #endif
                .disabled(!profile.status.isEnabled || isStarting || profile.isTransitioning)
                .alert($alert)

        }

        @MainActor
        private func switchProfile(_ isEnabled: Bool) async {
            defer { isStarting = false }
            do {
                if isEnabled {
                    try await profile.start()
                    if profile.status.isConnectedStrict {
                        environments.connect()
                    }
                } else {
                    try await profile.stop()
                }
            } catch {
                let action = isEnabled ? "start service" : "stop service"
                alert = AlertState(action: action, error: error)
            }
        }
    }
}

#if os(iOS)
    private struct PrimaryTintModifier: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *), !Variant.debugNoIOS26 {
                content.tint(.primary)
            } else {
                content
            }
        }
    }
#endif
