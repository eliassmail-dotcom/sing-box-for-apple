import Library
import SwiftUI
#if canImport(AppKit)
    import AppKit
#endif

// gru: Dashboard Corp toggle. The card switches the active profile between
// two user-configured profiles (corp <-> regular); it never assumes profile
// names, tags or URLs. Switching reuses the shared profile-switch path: a
// connected VPN reloads onto the new profile, a disconnected one only
// changes the desired start profile. The action is deliberately a button,
// not a Toggle: a profile switch is a slow, rollback-capable operation.
@MainActor
public struct CorpCard: View {
    @Binding private var profileList: [ProfilePreview]
    @Binding private var selectedProfileID: Int64

    @State private var storedBinding: CorpProfileBinding?
    @State private var showSettings = false

    public init(
        profileList: Binding<[ProfilePreview]>,
        selectedProfileID: Binding<Int64>
    ) {
        _profileList = profileList
        _selectedProfileID = selectedProfileID
    }

    public var body: some View {
        DashboardCardView(title: "") {
            VStack(alignment: .leading, spacing: 12) {
                headerView
                contentView
            }
        }
        .task {
            if storedBinding == nil {
                storedBinding = await CorpProfileBindingStore.load()
            }
        }
        .corpBindingSheet(
            isPresented: $showSettings,
            profileList: profileList,
            initial: storedBinding ?? CorpProfileBinding(corpProfileID: -1, regularProfileID: -1)
        ) { binding in
            storedBinding = binding
        }
    }

    private var headerView: some View {
        HStack {
            DashboardCardHeader(icon: "building.2.fill", title: "Corp")
            Spacer(minLength: 4)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16))
                    .frame(width: 44, height: 32)
                    .contentShape(Rectangle())
            }
            #if !os(tvOS)
                .buttonStyle(.plain)
            #endif
            .actionButtonStyle()
            .disabled(profileList.isEmpty)
            .accessibilityLabel("Настроить переключение Corp")
        }
    }

    @ViewBuilder
    private var contentView: some View {
        if storedBinding == nil {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 44)
        } else if profileList.isEmpty {
            messageView("Добавьте хотя бы две конфигурации, чтобы настроить переключение.")
        } else if let binding = effectiveBinding {
            configuredContent(binding)
        } else if let stored = storedBinding, stored.isConfigured {
            VStack(alignment: .leading, spacing: 10) {
                Text("Привязанные конфигурации удалены. Настройте переключение заново.")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                configureButton
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Привяжите конфигурации для включения и выключения Corp.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                configureButton
            }
        }
    }

    private var configureButton: some View {
        Button {
            showSettings = true
        } label: {
            Text("Настроить")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Настроить переключение Corp")
    }

    private var effectiveBinding: CorpProfileBinding? {
        guard let storedBinding else { return nil }
        return storedBinding.validated(availableProfileIDs: profileList.map(\.id))
    }

    private func configuredContent(_ binding: CorpProfileBinding) -> some View {
        guard let state = binding.state(selectedProfileID: selectedProfileID) else {
            return AnyView(messageView("Привязка Corp настроена неверно."))
        }
        return AnyView(
            VStack(alignment: .leading, spacing: 10) {
                statusRow(state)
                toggleButton(state)
                captionView(binding, state)
            }
        )
    }

    private func statusRow(_ state: CorpProfileBinding.State) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state == .on ? Color.urlTestGood : Color.secondary.opacity(0.55))
                .frame(width: 10, height: 10)
            Text(statusTitle(state))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }

    private func statusTitle(_ state: CorpProfileBinding.State) -> String {
        switch state {
        case .on: return "Corp включён"
        case .off: return "Corp выключен"
        case .unbound: return "Corp вне привязки"
        }
    }

    private func toggleButton(_ state: CorpProfileBinding.State) -> some View {
        let isOn = state == .on
        return Button {
            performToggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isOn ? "stop.circle.fill" : "play.circle.fill")
                Text(isOn ? "Выключить Corp" : "Включить Corp")
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel(isOn ? "Выключить корпоративный VPN" : "Включить корпоративный VPN")
    }

    private func captionView(_ binding: CorpProfileBinding, _ state: CorpProfileBinding.State) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch state {
            case .on:
                if let name = profileName(binding.corpProfileID) {
                    Text("Активна конфигурация: \(name)")
                }
            case .off:
                if let name = profileName(binding.regularProfileID) {
                    Text("Активна конфигурация: \(name)")
                }
            case .unbound:
                if let name = profileName(selectedProfileID) {
                    Text("Активна другая конфигурация: \(name)")
                }
            }
            Text("Переключение сменяет активную конфигурацию; при включённом VPN соединение перезапустится.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func profileName(_ id: Int64) -> String? {
        profileList.first { $0.id == id }?.name
    }

    private func performToggle() {
        guard let binding = effectiveBinding,
              let target = binding.toggleTarget(selectedProfileID: selectedProfileID) else { return }
        selectedProfileID = target
    }
}

private func messageView(_ text: String) -> some View {
    Text(text)
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
}

// MARK: - Settings sheet presentation

// An extension on View (not on CorpCard): the modifier is applied to the
// card's modified view chain (DashboardCardView + .task), whose type is
// `some View`, so a CorpCard extension would not be visible there.
private extension View {
    @ViewBuilder
    func corpBindingSheet(
        isPresented: Binding<Bool>,
        profileList: [ProfilePreview],
        initial: CorpProfileBinding,
        onSave: @escaping (CorpProfileBinding) -> Void
    ) -> some View {
        #if os(tvOS)
            self.navigationDestination(isPresented: isPresented) {
                CorpBindingSheet(profileList: profileList, initial: initial, onSave: onSave)
                    .navigationTitle("Corp")
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            BackButton()
                        }
                    }
            }
        #else
            self.sheet(isPresented: isPresented) {
                NavigationSheet(title: "Corp") {
                    CorpBindingSheet(profileList: profileList, initial: initial, onSave: onSave)
                }
                #if os(macOS)
                    .frame(minWidth: 420, minHeight: 360)
                #endif
            }
        #endif
    }
}

// MARK: - CorpBindingSheet

/// Configures which profile means "corp on" and which means "corp off".
/// A profile already picked for one role cannot be picked for the other.
@MainActor
private struct CorpBindingSheet: View {
    let profileList: [ProfilePreview]
    let initial: CorpProfileBinding
    let onSave: (CorpProfileBinding) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var corpID: Int64 = -1
    @State private var regularID: Int64 = -1

    private var candidate: CorpProfileBinding {
        CorpProfileBinding(corpProfileID: corpID, regularProfileID: regularID)
    }

    var body: some View {
        listContent
            .onAppear {
                corpID = initial.corpProfileID
                regularID = initial.regularProfileID
            }
            #if os(macOS)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            Spacer()
                            Button("Отмена") { dismiss() }
                                .keyboardShortcut(.escape, modifiers: [])
                            saveButton
                        }
                        .padding()
                        .background(Color(nsColor: .controlBackgroundColor))
                    }
                }
            #else
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        saveButton
                    }
                }
            #endif
    }

    private var saveButton: some View {
        Button("Сохранить") {
            let binding = candidate
            Task {
                await CorpProfileBindingStore.save(binding)
                onSave(binding)
                dismiss()
            }
        }
        .disabled(!candidate.isConfigured)
    }

    private var listContent: some View {
        List {
            Section {
                ForEach(profileList, id: \.id) { profile in
                    roleRow(profile, selectedID: corpID, counterpartID: regularID) { newID in
                        corpID = newID
                    }
                }
            } header: {
                Text("Включение Corp")
            } footer: {
                Text("Конфигурация, активируемая при включении Corp.")
            }
            Section {
                ForEach(profileList, id: \.id) { profile in
                    roleRow(profile, selectedID: regularID, counterpartID: corpID) { newID in
                        regularID = newID
                    }
                }
            } header: {
                Text("Выключение Corp")
            } footer: {
                Text("Конфигурация, активируемая при выключении Corp.")
            }
            Section {
                Text("Corp переключается сменой активной конфигурации. При включённом VPN соединение перезапустится; при выключенном — сменится конфигурация следующего запуска.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        #if os(macOS)
            .listStyle(.plain)
        #endif
    }

    private func roleRow(
        _ profile: ProfilePreview,
        selectedID: Int64,
        counterpartID: Int64,
        onSelect: @escaping (Int64) -> Void
    ) -> some View {
        let isSelected = profile.id == selectedID
        let isBlocked = profile.id == counterpartID
        return Button {
            onSelect(profile.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checkmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.tint)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                    HStack(spacing: 4) {
                        Image(systemName: profile.type.presentationSymbol)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(profile.type.presentationLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBlocked)
        .opacity(isBlocked ? 0.35 : 1)
        .accessibilityLabel(profile.name)
        .accessibilityHint(isBlocked ? "Уже выбрана для другой стороны переключения" : "")
    }
}
