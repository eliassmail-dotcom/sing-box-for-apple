#if os(iOS)
import Foundation
import Libbox
import Library
import SwiftUI

/// The selected profile is the source of truth. No subscription fetch on open.
@MainActor
public struct ConfigStudioView: View {
    public init() {}
    public var body: some View { StudioProfileSettingsView() }
}

@MainActor
private struct StudioProfileSettingsView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @State private var profileID: Int64?
    @State private var profileName = ""
    @State private var sourceJSON = ""
    @State private var originalStoreJSON = ""
    @State private var fields: [LXStudioField] = []
    @State private var trafficProfiles: [LXStudioTrafficProfile] = []
    @State private var saved: [LXStudioEdit] = []
    @State private var draft: [LXStudioEdit] = []
    @State private var busy = false
    @State private var errorText: String?
    @State private var conflictText: String?

    private var hasChanges: Bool { draft != saved }

    var body: some View {
        Form {
            if profileID == nil || hasChanges || errorText != nil || conflictText != nil {
                Section {
                    if busy && profileID == nil { ProgressView("Читаем профиль…") }
                    else if profileID == nil { Text("Выберите VPN-профиль") }
                    if hasChanges { Text("Есть неприменённые изменения").font(.footnote).foregroundStyle(.secondary) }
                    if let errorText { Text(errorText).font(.footnote).foregroundStyle(.red) }
                    if let conflictText { Text(conflictText).font(.footnote).foregroundStyle(.orange) }
                }
            }
            if profileID != nil {
                Section("Настройки VPN") {
                    NavigationLink {
                        StudioTrafficProfilesView(profileID: profileID ?? 0, profiles: trafficProfiles, edits: draft) { edited in
                            draft.removeAll { $0.id.hasPrefix("traffic:") }
                            draft += edited
                            draft.sort { $0.id < $1.id }
                            errorText = nil
                        }
                    } label: {
                        HStack {
                            Text("Профили трафика")
                            Spacer()
                            Text("\(trafficProfiles.count)").foregroundStyle(.secondary)
                        }
                    }.disabled(busy)
                    ForEach(["Маршрутизация", "DNS", "Группы", "Цепочки", "Локальные сети"], id: \.self) { name in
                        let items = fields.filter { $0.section == name }
                        if !items.isEmpty {
                            NavigationLink {
                                StudioProfileSectionView(title: name == "Группы" ? "Группы узлов" : name, fields: items, edits: draft) { edited in
                                    let ids = Set(items.map(\.id))
                                    draft.removeAll { ids.contains($0.id) }
                                    draft += edited.filter { ids.contains($0.id) }
                                    draft.sort { $0.id < $1.id }
                                    errorText = nil
                                }
                            } label: {
                                HStack {
                                    Text(name == "Группы" ? "Группы узлов" : name)
                                    Spacer()
                                    Text("\(items.count)").foregroundStyle(.secondary)
                                }
                            }.disabled(busy)
                        }
                    }
                }
                Section("Подключение") {
                    NavigationLink {
                        LXRuntimeSettingsView()
                    } label: { Label("Стратегии и устойчивость LX", systemImage: "bolt.shield") }
                    .disabled(hasChanges)
                }
                Section {
                    Button("Применить изменения") { Task { await apply() } }
                        .disabled(!hasChanges || busy)
                    if hasChanges {
                        Button("Отменить неприменённые изменения") { draft = saved; errorText = nil }
                            .disabled(busy)
                    }
                    if !draft.isEmpty {
                        Button("Вернуть настройки источника", role: .destructive) { draft = [] }
                            .disabled(busy)
                    }
                    if busy { ProgressView() }
                }
            }
            Section("Расширенные настройки") {
                NavigationLink {
                    CS01WorkspaceView()
                } label: { Label("Источники, узлы и политики", systemImage: "square.stack.3d.up") }
                .disabled(hasChanges || busy)
                NavigationLink {
                    LocalGeneratorView()
                } label: { Label("Локальная генерация", systemImage: "slider.horizontal.3") }
                .disabled(hasChanges || busy)
                NavigationLink {
                    StudioTechnicalConfigView()
                } label: { Label("Конфигурация и состояние ядра", systemImage: "curlybraces") }
            }
        }
        .navigationTitle(profileName.isEmpty || profileID == nil ? "Настройки профиля" : "Настройки · " + profileName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load() }
                } label: { Image(systemName: "arrow.clockwise") }
                .disabled(busy || hasChanges)
                .accessibilityLabel("Перечитать профиль")
            }
        }
        .task {
            if !hasChanges { await load() }
        }
        .onReceive(environments.profileUpdate) { _ in
            if !hasChanges && !busy { Task { await load() } }
        }
        .onReceive(environments.selectedProfileUpdate) { _ in
            if !hasChanges && !busy { Task { await load() } }
            else if hasChanges { errorText = "Проверьте выбранный профиль перед применением изменений." }
        }
    }

    private func load() async {
        guard !busy, !hasChanges else { return }
        busy = true
        defer { busy = false }
        errorText = nil; conflictText = nil
        do {
            let id = await SharedPreferences.selectedProfileID.get()
            guard let profile = try await ProfileManager.get(id) else {
                profileID = nil; fields = []; trafficProfiles = []; saved = []; draft = []; return
            }
            let source = try await profile.readAsync()
            let persisted = await SharedPreferences.lxOverridesJSON.get()
            var store = try LXOverridesStore.decode(persisted)
            let edits = (store.studioEdits?[String(id)] ?? []).sorted { $0.id < $1.id }
            store.studioEdits = nil
            let baseline = try LXProfileOverrides.apply(source, profileID: id, storedJSON: store.encode())
            let projected = try await BlockingIO.run { try LXStudioConfiguration.fields(baseline) }
            let traffic = try await BlockingIO.run { try LXStudioTrafficProfiles.profiles(baseline) }
            guard await SharedPreferences.selectedProfileID.get() == id else {
                throw NSError(domain: "ConfigStudio", code: 10, userInfo: [NSLocalizedDescriptionKey: "Выбранный профиль изменился."])
            }
            profileID = id; profileName = profile.name
            sourceJSON = source; originalStoreJSON = persisted; fields = projected; trafficProfiles = traffic
            saved = edits; draft = edits
            do { _ = try LXStudioConfiguration.apply(baseline, edits: edits) }
            catch { conflictText = error.localizedDescription }
        } catch {
            profileID = nil; fields = []; trafficProfiles = []; saved = []; draft = []
            errorText = error.localizedDescription
        }
    }

    private func apply() async {
        guard !busy, hasChanges, let id = profileID else { return }
        busy = true
        defer { busy = false }
        errorText = nil
        let previous = originalStoreJSON
        do {
            guard environments.remoteServer == nil,
                  await SharedPreferences.selectedProfileID.get() == id,
                  let profile = try await ProfileManager.get(id),
                  try await profile.readAsync() == sourceJSON,
                  await SharedPreferences.lxOverridesJSON.get() == previous else {
                throw NSError(domain: "ConfigStudio", code: 11, userInfo: [NSLocalizedDescriptionKey: "Профиль или настройки изменились. Отмените черновик и перечитайте профиль."])
            }
            var store = try LXOverridesStore.decode(previous)
            var edits = store.studioEdits ?? [:]
            if draft.isEmpty { edits.removeValue(forKey: String(id)) } else { edits[String(id)] = draft }
            store.studioEdits = edits.isEmpty ? nil : edits
            let desired = try store.encode()
            let candidate = try LXProfileOverrides.apply(sourceJSON, profileID: id, storedJSON: desired)
            try await BlockingIO.run {
                var error: NSError?
                LibboxCheckConfig(candidate, &error)
                if let error { throw error }
            }
            guard await SharedPreferences.selectedProfileID.get() == id,
                  try await profile.readAsync() == sourceJSON,
                  await SharedPreferences.lxOverridesJSON.get() == previous else {
                throw NSError(domain: "ConfigStudio", code: 12, userInfo: [NSLocalizedDescriptionKey: "Профиль изменился во время проверки."])
            }
            await SharedPreferences.lxOverridesJSON.set(desired)
            do {
                guard await SharedPreferences.lxOverridesJSON.get() == desired else {
                    throw NSError(domain: "ConfigStudio", code: 13, userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить настройки."])
                }
                try await profile.onProfileUpdated()
                guard await SharedPreferences.selectedProfileID.get() == id else {
                    throw NSError(domain: "ConfigStudio", code: 14, userInfo: [NSLocalizedDescriptionKey: "Активный профиль изменился во время применения."])
                }
            } catch {
                let applyError = error
                guard await SharedPreferences.lxOverridesJSON.get() == desired else { throw applyError }
                await SharedPreferences.lxOverridesJSON.set(previous)
                do { try await profile.onProfileUpdated() }
                catch {
                    throw NSError(domain: "ConfigStudio", code: 15, userInfo: [NSLocalizedDescriptionKey: "Не удалось применить настройки и полностью восстановить VPN: \(error.localizedDescription)"])
                }
                throw applyError
            }
            originalStoreJSON = desired; saved = draft; conflictText = nil
            NotificationCenter.default.post(name: .lxResilienceSettingsChanged, object: nil)
            environments.profileUpdate.send()
        } catch { errorText = error.localizedDescription }
    }
}

private struct StudioTrafficDisplayGroup: Identifiable {
    let id: String
    let defaultTitle: String
    let technical: Bool
    let members: [LXStudioTrafficProfile]
}

@MainActor
private struct StudioTrafficProfilesView: View {
    @Environment(\.dismiss) private var dismiss
    let profileID: Int64
    let profiles: [LXStudioTrafficProfile]
    let onSave: ([LXStudioEdit]) -> Void
    @State private var draft: [LXStudioEdit]
    @State private var names: [String: String]
    private let namesKey: String
    init(profileID: Int64, profiles: [LXStudioTrafficProfile], edits: [LXStudioEdit], onSave: @escaping ([LXStudioEdit]) -> Void) {
        self.profileID = profileID
        self.profiles = profiles
        self.onSave = onSave
        let key = "yc.studio.trafficNames." + String(profileID)
        namesKey = key
        _names = State(initialValue: UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:])
        _draft = State(initialValue: edits.filter { $0.id.hasPrefix("traffic:") })
    }
    private var groups: [StudioTrafficDisplayGroup] {
        let grouped = Dictionary(grouping: profiles) { $0.presentation.key }
        return grouped.compactMap { key, members -> StudioTrafficDisplayGroup? in
            guard let first = members.first else { return nil }
            return StudioTrafficDisplayGroup(id: key, defaultTitle: first.presentation.title,
                technical: first.presentation.technical, members: members)
        }.sorted {
            let comparison = title($0).localizedStandardCompare(title($1))
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }
    private func title(_ group: StudioTrafficDisplayGroup) -> String { names[group.id] ?? group.defaultTitle }
    private func row(_ group: StudioTrafficDisplayGroup) -> some View {
        NavigationLink {
            StudioTrafficGroupView(group: group, title: title(group), edits: draft) { name, edits in
                if name == group.defaultTitle { names.removeValue(forKey: group.id) }
                else { names[group.id] = name }
                let ids = Set(group.members.map(\.id))
                draft.removeAll { ids.contains($0.id) }
                draft += edits.filter { ids.contains($0.id) }
            }
        } label: {
            Text(title(group)).lineLimit(1)
        }
    }
    var body: some View {
        List {
            if profiles.isEmpty {
                Text("В сохранённом профиле нет распознанных условий.").foregroundStyle(.secondary)
            }
            let services = groups.filter { !$0.technical }
            let technical = groups.filter(\.technical)
            if !services.isEmpty {
                Section { ForEach(services) { group in row(group) } }
            }
            if !technical.isEmpty {
                Section("Системные") { ForEach(technical) { group in row(group) } }
            }
            Section {
                Button("Сохранить") {
                    UserDefaults.standard.set(names, forKey: namesKey)
                    onSave(draft)
                    dismiss()
                }
                Button("Отмена", role: .cancel) { dismiss() }
            }
        }
        .navigationTitle("Профили трафика")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct StudioTrafficGroupView: View {
    @Environment(\.dismiss) private var dismiss
    let group: StudioTrafficDisplayGroup
    let onSave: (String, [LXStudioEdit]) -> Void
    @State private var name: String
    @State private var draft: [LXStudioEdit]
    init(group: StudioTrafficDisplayGroup, title: String, edits: [LXStudioEdit], onSave: @escaping (String, [LXStudioEdit]) -> Void) {
        self.group = group
        self.onSave = onSave
        _name = State(initialValue: title)
        let ids = Set(group.members.map(\.id))
        _draft = State(initialValue: edits.filter { ids.contains($0.id) })
    }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        List {
            Section {
                TextField("Название", text: $name)
            }
            Section("Условия") {
                ForEach(Array(group.members.enumerated()), id: \.element.id) { index, profile in
                    NavigationLink {
                        StudioTrafficProfileEditor(profile: profile, edit: draft.first { $0.id == profile.id }, displayTitle: cleanName) { edit in
                            draft.removeAll { $0.id == profile.id }
                            if let edit { draft.append(edit) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.members.count == 1 ? "Условия" : "Условия \(index + 1)")
                            Text(profile.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button("Сохранить") { onSave(cleanName, draft); dismiss() }.disabled(cleanName.isEmpty || cleanName.count > 80)
                Button("Отмена", role: .cancel) { dismiss() }
            }
        }
        .navigationTitle(cleanName.isEmpty ? group.defaultTitle : cleanName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct StudioTrafficProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    let profile: LXStudioTrafficProfile
    let displayTitle: String
    let onSave: (LXStudioEdit?) -> Void
    @State private var values: [String: [String]]
    @State private var error: String?
    init(profile: LXStudioTrafficProfile, edit: LXStudioEdit?, displayTitle: String, onSave: @escaping (LXStudioEdit?) -> Void) {
        self.profile = profile
        self.displayTitle = displayTitle
        self.onSave = onSave
        let existing = try? profile.currentFields(edit: edit)
        _values = State(initialValue: Dictionary(uniqueKeysWithValues: (existing ?? profile.fields).map { ($0.id, $0.values) }))
        _error = State(initialValue: existing == nil ? "Условия изменились в источнике. Сбросьте конфликтующее изменение." : nil)
    }
    private func current(_ field: LXStudioTrafficField) -> [String] { values[field.id] ?? field.values }
    private func binding(_ field: LXStudioTrafficField, index: Int) -> Binding<String> {
        Binding(get: {
            let list = current(field)
            return list.indices.contains(index) ? list[index] : ""
        }, set: { value in
            var list = current(field)
            guard list.indices.contains(index) else { return }
            list[index] = value
            values[field.id] = list
        })
    }
    var body: some View {
        Form {
            Section {
                Text(profile.detail).font(.footnote).foregroundStyle(.secondary)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            ForEach(profile.fields) { field in
                Section {
                    if field.kind == "logic" && !field.isArray {
                        Picker("Совпадение", selection: binding(field, index: 0)) {
                            Text("Все (И)").tag("and")
                            Text("Любое (ИЛИ)").tag("or")
                        }
                    } else if field.kind == "bool" && !field.isArray {
                        Toggle(field.title, isOn: Binding(
                            get: { current(field).first == "true" },
                            set: { values[field.id] = [$0 ? "true" : "false"] }))
                    } else {
                        ForEach(Array(current(field).indices), id: \.self) { index in
                            HStack {
                                TextField(field.title, text: binding(field, index: index))
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                if field.isArray && current(field).count > 1 {
                                    Button(role: .destructive) {
                                        var list = current(field)
                                        list.remove(at: index)
                                        values[field.id] = list
                                    } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                                }
                            }
                        }
                        if field.isArray {
                            Button("Добавить значение") { values[field.id] = current(field) + [""] }
                        }
                    }
                } header: {
                    Text(field.path.isEmpty ? field.title : field.path.map { String($0 + 1) }.joined(separator: ".") + " · " + field.title)
                }
            }
            Section {
                Button("Как в источнике") {
                    values = Dictionary(uniqueKeysWithValues: profile.fields.map { ($0.id, $0.values) })
                    error = nil
                }
                Button("Сохранить") {
                    do { onSave(try profile.edit(values: values)); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
                Button("Отмена", role: .cancel) { dismiss() }
            }
        }
        .navigationTitle(displayTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct StudioProfileSectionView: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let fields: [LXStudioField]
    let onSave: ([LXStudioEdit]) -> Void
    @State private var draft: [LXStudioEdit]

    init(title: String, fields: [LXStudioField], edits: [LXStudioEdit], onSave: @escaping ([LXStudioEdit]) -> Void) {
        self.title = title; self.fields = fields; self.onSave = onSave
        _draft = State(initialValue: edits)
    }
    private func current(_ field: LXStudioField) -> [String] {
        guard let edit = draft.first(where: { $0.id == field.id }) else { return field.value }
        return (try? field.resolvedValue(for: edit)) ?? edit.value
    }
    private func summary(_ field: LXStudioField) -> String {
        let value = current(field)
        let description = value.isEmpty ? field.emptyLabel :
            field.multiple ? "\(value.count) · " + value.prefix(2).joined(separator: ", ") :
            (value.first ?? field.emptyLabel)
        return draft.contains(where: { $0.id == field.id }) ? description + " · изменено" : description
    }
    var body: some View {
        Form {
            Section {
                ForEach(fields) { field in
                    NavigationLink {
                        StudioFieldEditor(field: field, value: current(field)) { value in
                            draft.removeAll { $0.id == field.id }
                            if let edit = field.edit(value: value) { draft.append(edit) }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.title)
                            if !field.detail.isEmpty {
                                Text(field.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Text(summary(field)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
            Section {
                Button("Сохранить") { onSave(draft); dismiss() }
                Button("Отмена", role: .cancel) { dismiss() }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct StudioFieldEditor: View {
    @Environment(\.dismiss) private var dismiss
    let field: LXStudioField
    let onSave: ([String]) -> Void
    @State private var value: [String]
    @State private var addition = ""

    init(field: LXStudioField, value: [String], onSave: @escaping ([String]) -> Void) {
        self.field = field
        self.onSave = onSave
        _value = State(initialValue: value)
    }

    private var valid: Bool {
        (field.allowsEmpty || !value.isEmpty) &&
            (field.multiple || value.count <= 1) &&
            Set(value).count == value.count &&
            value.allSatisfy { field.choices.contains($0) }
    }
    private var selection: Binding<String> {
        Binding(get: { value.first ?? "" }, set: { value = $0.isEmpty ? [] : [$0] })
    }
    var body: some View {
        Form {
            if !field.detail.isEmpty {
                Section { Text(field.detail).font(.footnote).foregroundStyle(.secondary) }
            }
            if field.multiple {
                Section("Состав и порядок") {
                    ForEach(Array(value.indices), id: \.self) { i in
                        HStack {
                            Text(value[i])
                            Spacer()
                            Button {
                                if i > 0 { value.swapAt(i, i - 1) }
                            } label: { Image(systemName: "chevron.up") }
                            .disabled(i == 0).buttonStyle(.borderless)
                            Button {
                                if i + 1 < value.count { value.swapAt(i, i + 1) }
                            } label: { Image(systemName: "chevron.down") }
                            .disabled(i + 1 == value.count).buttonStyle(.borderless)
                            Button(role: .destructive) {
                                value.remove(at: i)
                            } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Section("Добавить") {
                    Picker("Узел или группа", selection: $addition) {
                        Text("Выберите").tag("")
                        ForEach(field.choices.filter { !value.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Добавить") {
                        if !addition.isEmpty && !value.contains(addition) {
                            value.append(addition); addition = ""
                        }
                    }.disabled(addition.isEmpty || value.contains(addition))
                }
            } else {
                Section {
                    Picker("Назначение", selection: selection) {
                        if field.allowsEmpty { Text(field.emptyLabel).tag("") }
                        ForEach(field.choices.sorted { $0.localizedStandardCompare($1) == .orderedAscending }, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            Section {
                Button("Как в источнике") { value = field.value; addition = "" }
                Button("Сохранить") { onSave(value); dismiss() }.disabled(!valid)
                Button("Отмена", role: .cancel) { dismiss() }
            }
        }
        .navigationTitle(field.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct StudioTechnicalConfigView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @State private var profileName = ""
    @State private var source: StudioDocument?
    @State private var effective: StudioDocument?
    @State private var running: StudioDocument?
    @State private var layer: StudioLayer = .effective
    @State private var errorMessage: String?
    @State private var isLoading = false

    public init() {}

    private var document: StudioDocument? {
        switch layer {
        case .source: source
        case .effective: effective
        case .running: running
        }
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                introduction
                if isLoading {
                    ProgressView("Читаем конфигурацию…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                } else if let document {
                    summary(document)
                    layerSelector
                    if layer == .effective {
                        hint("Расчётный JSON: исходный профиль + текущие LX-переопределения. Он может отличаться от уже запущенного туннеля.")
                    } else if layer == .source {
                        hint("Исходный профиль без локальных изменений LX. Он не обязательно совпадает с работающим VPN.")
                    } else {
                        hint("Получен из ядра запущенного туннеля через GetRunningConfig. Это не реконструкция по подписке.")
                        NavigationLink {
                            StudioRuleInspectorView()
                        } label: {
                            studioRow(icon: "chart.bar.xaxis", title: "Активность правил",
                                      subtitle: "Срабатывания маршрутизации и DNS в работающем ядре", count: nil)
                        }
                        .buttonStyle(.plain)
                    }
                    StudioSemanticHomeView(document: document)
                } else if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(24)
                } else {
                    Label("Выберите профиль и повторите загрузку", systemImage: "doc.questionmark")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(24)
                }
                Text("Технический просмотр исполняемой конфигурации. Изменения входных ресурсов выполняются в Config Studio.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 24)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Технический просмотр")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
                .accessibilityLabel("Обновить конфигурацию")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if let document {
                    Menu {
                        NavigationLink {
                            StudioJSONView(title: "Технический JSON", content: document.raw)
                        } label: {
                            Label("Технический JSON", systemImage: "curlybraces")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
        }
        .task { await reload() }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.title2)
                    .foregroundStyle(.tint)
                Spacer()
                Text("READ ONLY")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.thinMaterial, in: Capsule())
            }
            Text("Конфигурация")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text(profileName.isEmpty ? "Выбранный профиль" : profileName)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }

    private func summary(_ data: StudioDocument) -> some View {
        let outbounds = data.array("outbounds")
        let groups = outbounds.filter { ["selector", "urltest"].contains($0["type"] as? String ?? "") }
        let endpoints = data.array("endpoints")
        let route = data.root["route"] as? [String: Any] ?? [:]
        let ruleSets = route["rule_set"] as? [Any] ?? []
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                metric("Узлы", count: outbounds.filter { !["selector", "urltest", "chain", "direct", "block", "dns"].contains($0["type"] as? String ?? "") }.count, icon: "server.rack")
                metric("Группы", count: groups.count, icon: "rectangle.3.group")
                metric("Туннели", count: endpoints.count, icon: "shield.lefthalf.filled")
            }
            HStack(spacing: 10) {
                metric("Правила", count: (route["rules"] as? [Any] ?? []).count, icon: "arrow.triangle.branch")
                metric("Rule Sets", count: ruleSets.count, icon: "list.bullet.rectangle")
                metric("DNS-правила", count: ((data.root["dns"] as? [String: Any])?["rules"] as? [Any] ?? []).count, icon: "globe")
            }
        }
    }

    private func metric(_ title: String, count: Int, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(count.formatted())
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var layerSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ИСТОЧНИК ДАННЫХ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Picker("Источник данных", selection: $layer) {
                Text("Исходный").tag(StudioLayer.source)
                Text("С LX").tag(StudioLayer.effective)
                if running != nil {
                    Text("Работает").tag(StudioLayer.running)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private func hint(_ value: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func categories(_ document: StudioDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("СОСТАВ ПРОФИЛЯ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            ForEach(document.categories) { category in
                NavigationLink {
                    StudioCategoryView(category: category)
                } label: {
                    studioRow(icon: category.icon, title: category.title,
                              subtitle: category.subtitle, count: category.items.count)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func studioRow(icon: String, title: String, subtitle: String, count: Int?) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 19))
                .foregroundStyle(.tint)
                .frame(width: 34, height: 34)
                .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if let count {
                Text(count.formatted())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

    private func reload() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil
        running = nil
        do {
            let id = await SharedPreferences.selectedProfileID.get()
            guard let profile = try await ProfileManager.get(id) else {
                source = nil
                effective = nil
                errorMessage = "Нет выбранного профиля"
                return
            }
            let profileJSON = try await profile.readAsync()
            let overrideJSON = await SharedPreferences.lxOverridesJSON.get()
            let effectiveJSON = try LXProfileOverrides.apply(profileJSON, profileID: id, storedJSON: overrideJSON)
            let original = try StudioDocument(content: profileJSON)
            let transformed = try StudioDocument(content: effectiveJSON)
            profileName = profile.name
            source = original
            effective = transformed

            // Do not claim that a calculated config is what the tunnel runs.
            if environments.extensionProfile?.status.isConnectedStrict == true,
               let client = try? await CommandTarget.standaloneClient(),
               let runtimeConfig = try? await client.getRunningConfig() {
                running = try? StudioDocument(content: runtimeConfig.content())
            }
            layer = running == nil ? .effective : .running
        } catch {
            source = nil
            effective = nil
            errorMessage = error.localizedDescription
        }
    }
}

private enum StudioLayer: Hashable {
    case source, effective, running
}

/// Lossless snapshot; all unknown keys survive in raw JSON and in sections.
struct StudioDocument {
    let raw: String
    let root: [String: Any]

    init(content: String) throws {
        guard let dictionary = try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any] else {
            throw NSError(domain: "ConfigStudio", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Корень конфигурации не является JSON-объектом."])
        }
        self.raw = content
        self.root = dictionary
    }

    func array(_ key: String) -> [[String: Any]] {
        root[key] as? [[String: Any]] ?? []
    }

    var categories: [StudioCategory] {
        var categories: [StudioCategory] = []
        var covered: Set<String> = []
        func add(_ key: String, _ title: String, _ detail: String, _ icon: String) {
            guard let value = root[key] else { return }
            covered.insert(key)
            categories.append(StudioCategory(path: key, title: title, subtitle: detail, icon: icon, raw: value))
        }
        add("outbounds", "Все выходы", "Полный список outbounds без исключений", "server.rack")
        if let outbounds = root["outbounds"] as? [[String: Any]] {
            func list(_ path: String, _ name: String, _ subtitle: String, _ icon: String,
                      _ filter: ([String: Any]) -> Bool) {
                let items = outbounds.filter(filter)
                if !items.isEmpty {
                    categories.append(StudioCategory(path: path, title: name,
                                                     subtitle: subtitle, icon: icon, raw: items))
                }
            }
            list("groups", "Группы и селекторы", "Включая технические A–F, если есть", "rectangle.3.group") {
                ["selector", "urltest"].contains($0["type"] as? String ?? "")
            }
            list("chains", "Цепочки", "Native LX chain и связанные хопы", "point.3.connected.trianglepath.dotted") {
                ($0["type"] as? String) == "chain"
            }
            list("nodes", "Прокси-узлы", "VLESS и другие конечные выходы", "server.rack") {
                !["selector", "urltest", "chain", "direct", "block", "dns"].contains($0["type"] as? String ?? "")
            }
        }
        add("endpoints", "Корпоративные туннели", "OpenConnect, WireGuard и другие endpoints", "building.2.crop.circle")
        if let route = root["route"] as? [String: Any] {
            if let rules = route["rules"] {
                categories.append(StudioCategory(path: "route.rules", title: "Правила маршрутизации",
                                                 subtitle: "В точном порядке исполнения", icon: "arrow.triangle.branch", raw: rules))
            }
            if let sets = route["rule_set"] {
                categories.append(StudioCategory(path: "route.rule_set", title: "Списки адресов",
                                                 subtitle: "Локальные и удалённые SRS", icon: "list.bullet.rectangle", raw: sets))
            }
        }
        add("route", "Параметры маршрутизации", "Final, интерфейсы и исходный route JSON", "map")
        if let dns = root["dns"] as? [String: Any] {
            if let servers = dns["servers"] {
                categories.append(StudioCategory(path: "dns.servers", title: "DNS-серверы",
                                                 subtitle: "Адреса, группы, detour, cache", icon: "globe", raw: servers))
            }
            if let rules = dns["rules"] {
                categories.append(StudioCategory(path: "dns.rules", title: "DNS-правила",
                                                 subtitle: "DNS Race, evaluate, respond и маршруты", icon: "list.number", raw: rules))
            }
        }
        add("dns", "DNS · все параметры", "Полная политика DNS и кеширования", "globe")
        add("http_clients", "HTTP-клиенты", "Загрузка SRS и сетевые подключения", "network")
        add("inbounds", "Входящие подключения", "TUN и остальные входящие интерфейсы", "arrow.down.to.line")
        add("experimental", "API и экспериментальные функции", "Clash API, cache_file и другие параметры", "wrench.and.screwdriver")
        add("lx", "LX · расширения ядра", "Специфические параметры sing-box-lx", "bolt.horizontal.circle")
        add("log", "Логирование", "Уровень и направления вывода", "text.alignleft")
        // Unknown future/extension keys are never discarded.
        for key in root.keys.sorted() where !covered.contains(key) {
            categories.append(StudioCategory(path: key, title: key, subtitle: "Дополнительные параметры", icon: "curlybraces", raw: root[key]!))
        }
        return categories
    }
}

struct StudioCategory: Identifiable {
    let path: String
    let title: String
    let subtitle: String
    let icon: String
    let raw: Any
    var id: String { path }

    var items: [StudioItem] {
        if let list = raw as? [Any] {
            return list.enumerated().map { offset, value in
                let dictionary = value as? [String: Any] ?? [:]
                let name = dictionary["tag"] as? String ?? dictionary["name"] as? String
                let type = dictionary["type"] as? String ?? dictionary["action"] as? String ?? ""
                let isRule = path == "route.rules" || path == "dns.rules"
                let destination = dictionary["outbound"] as? String ?? dictionary["server"] as? String
                let ruleTitle: String = {
                    guard isRule else { return "" }
                    if let destination {
                        return "№\(offset + 1) · \(destination)"
                    }
                    return "Правило №\(offset + 1)"
                }()
                let conditionKeys = dictionary.keys.filter {
                    !StudioHumanFields.destinationFields.contains($0) && $0 != "type" && $0 != "mode"
                }.sorted()
                let ruleDescription = conditionKeys.prefix(3).map {
                    StudioHumanFields.label($0)
                }.joined(separator: " · ")
                return StudioItem(
                    id: "\(path)[\(offset)]",
                    title: name ?? (isRule ? ruleTitle : (type.isEmpty ? "Запись \(offset + 1)" : "№\(offset + 1) · \(StudioHumanFields.kind(type))")),
                    subtitle: isRule ? (ruleDescription.isEmpty ? StudioHumanFields.action(type) : ruleDescription)
                        : (name == nil ? StudioDocumentFormatter.summary(value) : StudioHumanFields.kind(type)),
                    raw: value
                )
            }
        }
        if let object = raw as? [String: Any] {
            return object.keys.sorted().map { key in
                let value = object[key]!
                return StudioItem(id: "\(path).\(key)", title: key,
                                  subtitle: StudioDocumentFormatter.summary(value, key: key), raw: value)
            }
        }
        return [StudioItem(id: path, title: title, subtitle: "", raw: raw)]
    }
}

struct StudioItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let raw: Any
}

enum StudioDocumentFormatter {
    static func summary(_ value: Any, key: String = "") -> String {
        if let array = value as? [Any] { return "\(array.count) элементов" }
        if let object = value as? [String: Any] {
            return (object["type"] as? String) ?? (object["action"] as? String) ?? "\(object.count) полей"
        }
        if let text = value as? String {
            let safe = sanitized(text, key: key) as? String ?? "•••"
            return safe.count > 70 ? String(safe.prefix(70)) + "…" : safe
        }
        return String(describing: value)
    }

    static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = key.lowercased().replacingOccurrences(of: "-", with: "_")
        let protected = ["password", "passwd", "token", "secret", "private_key", "uuid", "credential",
                         "authorization", "cookie", "client_secret", "api_key", "short_id"]
        return protected.contains(where: { normalized.contains($0) }) ||
            normalized == "key" || normalized.hasSuffix("_key")
    }

    static func sanitized(_ value: Any, key: String = "") -> Any {
        if isSensitiveKey(key) {
            return "••••••"
        }
        if let dictionary = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (field, fieldValue) in dictionary {
                result[field] = sanitized(fieldValue, key: field)
            }
            return result
        }
        if let array = value as? [Any] {
            return array.map { sanitized($0) }
        }
        if let string = value as? String {
            if var url = URLComponents(string: string), url.scheme != nil, url.host != nil {
                if url.user != nil { url.user = "•••" }
                if url.password != nil { url.password = "•••" }
                if let items = url.queryItems {
                    url.queryItems = items.map { item in
                        let lower = item.name.lowercased()
                        let sensitive = ["token", "key", "password", "secret", "auth"].contains { lower.contains($0) }
                        return URLQueryItem(name: item.name, value: sensitive ? "•••" : item.value)
                    }
                }
                return url.string ?? string
            }
            return string
        }
        return value
    }

    static func pretty(_ value: Any, key: String = "") -> String {
        let redacted = sanitized(value, key: key)
        guard JSONSerialization.isValidJSONObject(redacted),
              let data = try? JSONSerialization.data(withJSONObject: redacted, options: [.prettyPrinted, .sortedKeys]),
              let string = String(data: data, encoding: .utf8) else {
            return String(describing: redacted)
        }
        return string
    }
}

struct StudioCategoryView: View {
    let category: StudioCategory
    @State private var query = ""

    private var filtered: [StudioItem] {
        guard !query.isEmpty else { return category.items }
        return category.items.filter { item in
            item.title.localizedCaseInsensitiveContains(query) ||
            item.subtitle.localizedCaseInsensitiveContains(query) ||
            StudioDocumentFormatter.pretty(item.raw).localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
            Section {
                Text(category.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Элементы · \(category.items.count)") {
                ForEach(filtered) { item in
                    NavigationLink {
                        StudioNativeDetailView(title: item.title, path: item.id, value: item.raw)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.subheadline.weight(.medium))
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Найти в разделе")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    NavigationLink {
                        StudioJSONView(title: category.title,
                                       content: StudioDocumentFormatter.pretty(category.raw),
                                       isSanitized: true)
                    } label: {
                        Label("Технический JSON", systemImage: "curlybraces")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }
}

struct StudioJSONView: View {
    let title: String
    let content: String
    var isSanitized = false

    private var safeContent: String {
        if isSanitized { return content }
        guard let object = try? JSONSerialization.jsonObject(with: Data(content.utf8)) else {
            return "Не удалось прочитать JSON."
        }
        return StudioDocumentFormatter.pretty(object)
    }

    var body: some View {
        VStack(spacing: 8) {
            Label("Секретные поля и токены скрыты", systemImage: "lock.shield")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView([.vertical, .horizontal]) {
                Text(safeContent)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14))
        }
        .padding(12)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct StudioRuntimeRule: Identifiable, Sendable {
    let index: Int
    let isDNS: Bool
    let action: String
    let payload: String
    let count: Int64

    var id: String { "\(isDNS ? "dns" : "route"):\(index)" }
}

@MainActor
private struct StudioRuleInspectorView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @State private var rules: [StudioRuntimeRule] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var refreshedAt: Date?
    @State private var showDNS = false
    @State private var showOnlyMatched = false

    private var isConnected: Bool {
        environments.extensionProfile?.status.isConnectedStrict == true && !CommandTarget.isRemote
    }
    private var visibleRules: [StudioRuntimeRule] {
        rules.filter { $0.isDNS == showDNS && (!showOnlyMatched || $0.count > 0) }
    }

    var body: some View {
        List {
            Section {
                Text("Счётчики относятся к текущему экземпляру ядра и сбрасываются при его перезапуске. Одно соединение или DNS-запрос может пройти несколько правил. Нулевое значение не означает ошибку.")
                    .font(.footnote).foregroundStyle(.secondary)
                Picker("Правила", selection: $showDNS) {
                    Text("Маршрутизация").tag(false)
                    Text("DNS").tag(true)
                }
                .pickerStyle(.segmented)
                Toggle("Только сработавшие", isOn: $showOnlyMatched)
                if let refreshedAt {
                    Text("Снимок: \(refreshedAt.formatted(date: .omitted, time: .standard))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !isConnected {
                Section { Text("Подключите локальный VPN для получения данных.").foregroundStyle(.secondary) }
            } else if isLoading {
                Section { ProgressView("Читаем ядро…") }
            } else if let errorMessage {
                Section { Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
            } else {
                Section(showDNS ? "DNS-правила" : "Правила маршрутизации") {
                    if visibleRules.isEmpty {
                        Text("Нет правил для выбранного фильтра.").foregroundStyle(.secondary)
                    }
                    ForEach(visibleRules) { rule in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text("№\(rule.index + 1) · \(rule.action)")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(rule.count.formatted())
                                    .monospacedDigit()
                                    .foregroundStyle(rule.count == 0 ? Color.secondary : Color.primary)
                            }
                            Text(rule.payload).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .navigationTitle("Активность правил")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await reload() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || !isConnected)
                .accessibilityLabel("Обновить счётчики")
            }
        }
        .task(id: isConnected) {
            rules = []
            refreshedAt = nil
            if isConnected { await reload() }
        }
        .refreshable { await reload() }
    }

    private func reload() async {
        guard isConnected, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let snapshot: [StudioRuntimeRule] = try await BlockingIO.run {
                let client = try CommandTarget.ownedStandaloneClient()
                defer { try? client.disconnect() }
                var before: Int64 = 0
                var after: Int64 = 0
                try client.getStartedAt(&before)
                let iterator = try client.getRules()
                var rows: [StudioRuntimeRule] = []
                while iterator.hasNext() {
                    guard let rule = iterator.next() else { break }
                    rows.append(StudioRuntimeRule(index: Int(rule.index), isDNS: rule.isDNS,
                                                  action: rule.action, payload: rule.payload,
                                                  count: rule.matchCount))
                }
                try client.getStartedAt(&after)
                guard before == after else {
                    throw NSError(domain: "RuleInspector", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "Ядро перезапустилось. Обновите снимок."])
                }
                return rows
            }
            guard !Task.isCancelled, isConnected else { return }
            rules = snapshot
            refreshedAt = Date()
        } catch {
            guard !Task.isCancelled, isConnected else { return }
            rules = []
            refreshedAt = nil
            errorMessage = error.localizedDescription
        }
    }
}

#endif
