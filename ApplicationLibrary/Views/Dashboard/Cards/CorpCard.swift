import Library
import SwiftUI

// gru: Dashboard Corp toggle. One press reproduces the manual scenario:
// flip the CorpVPN checkbox in the local generator settings, regenerate
// the configuration from the stored subscription and (re)start the VPN on
// the generator-owned profile named in those settings (profileName, e.g.
// "Brak"). The card follows the generator settings; no profile name, tag
// or URL is hard-coded. The action is a button, not a Toggle: regeneration
// plus a VPN restart is a slow, rollback-capable transaction.
@MainActor
public struct CorpCard: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @State private var corpOn = false
    @State private var settingsLoaded = false
    @State private var isRunning = false
    @State private var targetName = ""
    @State private var alert: AlertState?

    public init() {}

    public var body: some View {
        DashboardCardView(title: "") {
            VStack(alignment: .leading, spacing: 12) {
                headerView
                contentView
            }
        }
        .task { await reload() }
        .onReceive(environments.profileUpdate) { _ in
            Task { await reload() }
        }
        .alert($alert)
    }

    private var headerView: some View {
        DashboardCardHeader(icon: "building.2.fill", title: "Corp")
    }

    @ViewBuilder
    private var contentView: some View {
        #if os(iOS)
        if !settingsLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                statusRow
                toggleButton
                captionView
            }
        }
        #else
        Text("Corp-переключение доступно в iOS-приложении.")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        #endif
    }

    private var statusRow: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(corpOn ? Color.urlTestGood : Color.secondary.opacity(0.55))
                .frame(width: 10, height: 10)
            Text(corpOn ? "Corp включён" : "Corp выключен")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    private var toggleButton: some View {
        Button {
            performToggle()
        } label: {
            HStack(spacing: 8) {
                if isRunning {
                    ProgressView()
                } else {
                    Image(systemName: corpOn ? "stop.circle.fill" : "play.circle.fill")
                }
                Text(buttonTitle)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderedProminent)
        .disabled(isRunning)
        .accessibilityLabel(isRunning ? "Выполняется переключение Corp" : (corpOn ? "Выключить корпоративный VPN" : "Включить корпоративный VPN"))
    }

    private var buttonTitle: String {
        if isRunning { return "Переключение…" }
        return corpOn ? "Выключить Corp" : "Включить Corp"
    }

    private var captionView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(targetName.isEmpty ? "Профиль локального генератора не назван." : "Профиль: «\(targetName)» · локальный генератор")
            Text("Одно нажатие переключает галочку CorpVPN в параметрах генератора, заново формирует профиль и запускает VPN.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @MainActor
    private func performToggle() {
        #if os(iOS)
        guard !isRunning else { return }
        isRunning = true
        Task {
            do {
                let newState = try await LocalGeneratorView.runCorpToggle(environments: environments)
                corpOn = newState
                alert = AlertState(
                    title: "Corp",
                    message: newState
                        ? "Корпоративный VPN включён: профиль «\(targetName)» сформирован и запущен."
                        : "Корпоративный VPN выключен: профиль «\(targetName)» сформирован и запущен."
                )
            } catch {
                await reload()
                alert = AlertState(title: "Corp", message: error.localizedDescription)
            }
            isRunning = false
        }
        #endif
    }

    @MainActor
    private func reload() async {
        #if os(iOS)
        do {
            let settings = try CS01Settings.load()
            corpOn = settings.corpEnabled
            targetName = settings.profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            corpOn = false
        }
        settingsLoaded = true
        #endif
    }
}
