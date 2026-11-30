import Foundation
import SwiftUI

#if os(iOS)
import Libbox
import Library
import NetworkExtension

/// Isolated reserve for the current Yandex profile compiler.
/// No Config Studio editor or remote subscription is mutated.
@MainActor
public struct LocalGeneratorView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @State private var sourceID = UUID()
    @State private var subscriptionURL = ""
    @State private var pastedSubscription = ""
    @State private var query: [String: String] = ["white": "true"]
    @State private var variables: [String: String] = [
        "EXCLUDED_NODE_NAME_PARTS": "Россия",
        "WHITELIST_NODE_NAME_PARTS": "белый",
        "RUSSIA_CHAIN_NODE_NAME_PARTS": "Россия",
    ]
    @State private var profileName = "Локальный VPN"
    @State private var settingsLoaded = false
    @State private var isGenerating = false
    @State private var isCreating = false
    @State private var resultJSON = ""
    @State private var resultSignature: Data?
    @State private var exportURL: URL?
    @State private var resultOrigin = ""
    @State private var resultNodes = 0
    @State private var policyRevision = 0
    @State private var alert: AlertState?

    private let engine = LocalGeneratorEngine()

    enum Page { case settings, generation, both }
    private let page: Page
    public init() { page = .both }
    init(page: Page) { self.page = page }

    private var windows: Bool { query["platform"] == "windows" }
    private var busy: Bool { isGenerating || isCreating }

    public var body: some View {
        FormView {
            Section {
                Text("Локальный генератор v2.0.0-alpha.64. JSON формируется на iPhone. Яндекс Функция не вызывается; облачные профили остаются без изменений.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if page != .generation {
                routingSection
                transportSection
                advancedSection
                if page == .settings {
                    Section {
                        Button("Сохранить параметры") {
                            do { try saveSettings(); alert = AlertState(title:"Параметры",message:"Сохранено.") }
                            catch { alert = AlertState(title:"Параметры",message:"Не удалось сохранить параметры.") }
                        }.disabled(!settingsLoaded)
                    }
                }
            }
            if page != .settings { actionsSection; resultSection }
        }
        .navigationTitle(page == .settings ? "Параметры генератора" : "Формирование конфигурации")
        .navigationBarTitleDisplayMode(.inline)
        .alert($alert)
        .onAppear { restoreSettings() }
        .onChange(of: query) { _ in if settingsLoaded && page != .generation { try? saveSettings() } }
        .onChange(of: variables) { _ in if settingsLoaded && page != .generation { try? saveSettings() } }
        .onChange(of: profileName) { _ in if settingsLoaded && page != .generation { try? saveSettings() } }
        .onDisappear { if settingsLoaded { try? saveSettings() } }
    }

    private var routingSection: some View {
        Section("Маршрутизация и сети") {
            flag("white", "Белые списки")
            flag("ruchain", "Цепочки через Россию")
            flag("gmode", "Google / Gemini")
            flag("gemini_dns", "Отдельный DNS Gemini")
                .disabled(query["gmode"] != "true")
            flag("corp", "Корпоративный VPN")
            flag("corp_demo", "Demo VPN")
            Toggle("Динамический корпоративный DNS", isOn: Binding(
                get: { variables["CORP_DNS_DYNAMIC"] == "true" },
                set: { variables["CORP_DNS_DYNAMIC"] = String($0) }
            ))
            Picker("Tailscale", selection: Binding<String>(
                get: {
                    guard query["tail"] == "true" else { return "off" }
                    return query["tail_vpn"] == "true" ? "vpn" : "direct"
                },
                set: { mode in
                    var next = query
                    next["tail"] = String(mode != "off")
                    next["tail_vpn"] = mode == "vpn" ? "true" : nil
                    query = next
                }
            )) {
                Text("Выключен").tag("off")
                Text("Tailscale напрямую").tag("direct")
                Text("Tailscale VPN").tag("vpn")
            }
            flag("localdev", "LocalDevVPN (iOS)")
                .disabled(windows)
            Toggle("Торренты напрямую", isOn: Binding(
                get: { query["torrent"] == "direct" },
                set: { query["torrent"] = $0 ? "direct" : nil }
            ))
            Text("Критерии W, R и G, исключения и ручные назначения находятся в настройках подписки. Переключатели выше определяют использование соответствующих пулов.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var transportSection: some View {
        Section("Транспорт и устойчивость") {
            flag("ip_race", "IP Race")
            flag("direct_frag", "Direct Fragment")
            flag("hybrid_check", "Hybrid Check")
            flag("sniff_guard", "Sniff Guard")
            flag("lx40", "Политики URLTest LX.40")
            flag("dedup", "Дедупликация")
            flag("fallback", "Резервирование провайдера")
            flag("no_xhttp", "Исключить XHTTP")
            flag("int", "Прерывать соединения при переключении")
            Picker("FinalMask", selection: queryBinding("finalmask", fallback: "false")) {
                Text("Выключен").tag("false")
                Text("Включён").tag("true")
                Text("Extended").tag("extended")
            }
            labeledField("Tolerance, мс") {
                TextField("По умолчанию ядра", text: queryBinding("tol", fallback: ""))
                    .keyboardType(.numberPad)
            }
        }
    }

    private var advancedSection: some View {
        Section("Дополнительно") {
            Picker("Платформа", selection: Binding(
                get: { query["platform"] ?? "" },
                set: { value in
                    query["platform"] = value.isEmpty ? nil : value
                    if value == "windows" { query["localdev"] = nil }
                }
            )) {
                Text("iOS").tag("")
                Text("Windows · экспорт").tag("windows")
            }
            Text("Ядро: sing-box LX")
                .foregroundStyle(.secondary)
            Picker("Диагностический таймаут", selection: queryBinding("diag_timeout", fallback: "2")) {
                Text("2 с").tag("2")
                Text("6 с").tag("6")
            }
            flag("diag_log", "Диагностические логи")
            flag("diag_uk_ips", "Тест IP Великобритании")
            labeledField("Название локального профиля") {
                TextField("Локальный VPN", text: $profileName)
            }
        }
    }

    private var actionsSection: some View {
        Section("Генерация") {
            Button {
                Task {
                    if await generate() { await createProfile(start: true) }
                }
            } label: {
                HStack {
                    Label("Сформировать и запустить", systemImage: "play.fill")
                    Spacer()
                    if busy { ProgressView() }
                }
            }
            .disabled(busy || windows || environments.remoteServer != nil)
            Button {
                Task { _ = await generate() }
            } label: {
                Label("Только сформировать JSON", systemImage: "doc.badge.plus")
            }
            .disabled(busy)
            Button("Сохранить параметры") {
                do {
                    try saveSettings()
                    alert = AlertState(title: "Локальный генератор", message: "Параметры сохранены на устройстве.")
                } catch {
                    alert = AlertState(title: "Локальный генератор", message: "Не удалось сохранить локальные параметры.")
                }
            }
            .disabled(busy)
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        if !resultJSON.isEmpty {
            Section("Результат") {
                Text("Источник: \(resultOrigin) · узлов VLESS: \(resultNodes)")
                    .font(.caption).foregroundStyle(.secondary)
                if !isCurrentResult {
                    Text("Параметры изменились. Сформируйте JSON заново.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                NavigationLink {
                    StudioGeneratedPreviewView(content: resultJSON)
                } label: {
                    Label("Посмотреть состав профиля", systemImage: "rectangle.3.group")
                }
                if #available(iOS 16.0, *), let exportURL {
                    ShareLink(item: exportURL) {
                        Label("Экспортировать JSON", systemImage: "square.and.arrow.up")
                    }
                    .disabled(!isCurrentResult)
                }
                Button {
                    Task { await createProfile(start: false) }
                } label: {
                    Label("Создать / обновить профиль", systemImage: "plus.rectangle.on.folder")
                }
                .disabled(!isCurrentResult || busy || windows)
            }
        }
    }

    private func queryBinding(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { query[key] ?? fallback }, set: {
            query[key] = $0.isEmpty ? nil : $0
            if key == "gmode" && $0 != "true" { query["gemini_dns"] = nil }
        })
    }

    private func environmentBinding(_ key: String, fallback: String = "") -> Binding<String> {
        Binding(get: { variables[key] ?? fallback }, set: { variables[key] = $0 })
    }

    private func labeledField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            content()
                .accessibilityLabel(Text(title))
        }
        .padding(.vertical, 4)
    }

    private func variableField(_ key: String, _ title: String, hint: String = "Не задано") -> some View {
        labeledField(title) {
            TextField(hint, text: environmentBinding(key))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private func flag(_ key: String, _ label: String) -> some View {
        Toggle(label, isOn: Binding(
            get: { query[key] == "true" },
            set: {
                query[key] = String($0)
                if key == "gmode" && !$0 { query["gemini_dns"] = nil }
            }
        ))
    }

    private func restoreSettings() {
        guard !settingsLoaded else { return }
        do {
            let saved = try CS01Settings.load()
            sourceID = saved.sourceID
            subscriptionURL = saved.subscriptionURL
            pastedSubscription = saved.pastedSubscription ?? ""
            query = saved.query
            variables = saved.variables
            profileName = saved.profileName
            settingsLoaded = true
        } catch {
            alert = AlertState(title: "Настройки", message: "Не удалось прочитать сохранённые параметры.")
        }
    }

    private func saveSettings() throws {
        var saved = try CS01Settings.load()
        guard saved.sourceID == sourceID else { throw LocalGeneratorEngine.GeneratorError.generation("SOURCE_CHANGED") }
        saved.query = query
        saved.variables = variables
        saved.profileName = profileName
        try saved.save()
    }

    private var signature: Data {
        let policy = (try? CS01Store.load(sourceID.uuidString).policySignature) ?? ""
        return (try? JSONSerialization.data(withJSONObject: [
            "sourceID": sourceID.uuidString, "url": subscriptionURL, "pasted": pastedSubscription,
            "query": query, "variables": variables, "policy": policy, "revision": policyRevision,
        ], options: [.sortedKeys])) ?? Data()
    }

    private var isCurrentResult: Bool {
        !resultJSON.isEmpty && resultSignature == signature
    }

    private func generate() async -> Bool {
        guard !busy, settingsLoaded else { return false }
        isGenerating = true
        resultJSON = ""
        resultSignature = nil
        if let exportURL { try? FileManager.default.removeItem(at: exportURL) }
        exportURL = nil
        defer { isGenerating = false }
        do {
            let inputSignature = signature
            let env = variables
            let options = query
            let source = pastedSubscription.trimmingCharacters(in: .whitespacesAndNewlines)
            let generated: LocalGeneratorEngine.Result
            let origin: String
            let evidenceSignature: String
            let sourceKey = sourceID.uuidString
            if CS01Store.exists(sourceKey) {
                var store = try CS01Store.load(sourceKey)
                let raw: String, baseline: LocalGeneratorEngine.Result, date: Date
                if !source.isEmpty {
                    let loaded = try await engine.loadPasted(source, sourceID: sourceID, variables: env, query: options, refresh: false)
                    raw = loaded.sourceBody; baseline = loaded.result; date = loaded.savedAt
                    origin = loaded.origin
                } else {
                    // Reuse the catalog the user reviewed. Explicit refresh is
                    // performed in the subscription editor, not during generation.
                    let loaded = try await engine.loadSource(subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines), variables: env, query: options, preview: true, storedOnly: true, sourceID: sourceID)
                    raw = loaded.sourceBody; baseline = loaded.result; date = loaded.savedAt
                    origin = "\(loaded.origin) · \(date.formatted(date: .abbreviated, time: .shortened))"
                }
                guard let rows = baseline.catalog else { throw LocalGeneratorEngine.GeneratorError.generation("CS01_CATALOG_MISSING") }
                _ = store.reconcile(rows, profiles: baseline.profiles ?? [], snapshotDigest: CS01Store.snapshotDigest(raw), documents: baseline.privateDocuments, at: date)
                try store.save(sourceKey)
                evidenceSignature = try CS01GraphEvidence.signature(raw: raw, env: env, query: options, policy: store.policy)
                generated = try await engine.execute(variables: env, subscription: raw, query: options, policy: store.policy)
            } else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Сначала обновите источник в Config Studio.")
            }
            guard let json = generated.json, let data = json.data(using: .utf8),
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT")
            }
            let validated = try await LocalGeneratorEngine.validateGraph(json, query: options)
            guard inputSignature == signature else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Настройки изменились во время генерации. Повторите генерацию.")
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("sing-box-local-\(UUID().uuidString).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            if let graph = generated.catalog {
                var store = try CS01Store.load(sourceKey)
                store.updatePassports(graph)
                try store.save(sourceKey)
                try CS01GraphEvidence(signature: evidenceSignature, generatedAt: Date(), coreValidated: validated, rows: graph).save(sourceID: sourceID)
            }
            resultJSON = json
            resultSignature = inputSignature
            resultOrigin = origin
            resultNodes = generated.nodeCount ?? 0
            exportURL = url
            try? saveSettings()
            return true
        } catch {
            alert = AlertState(title: "Локальный генератор", message: error.localizedDescription)
            return false
        }
    }

    private func createProfile(start: Bool) async {
        guard !busy, isCurrentResult, !windows else { return }
        let name = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            alert = AlertState(title: "Создать профиль", message: "Укажите название профиля.")
            return
        }
        isCreating = true
        defer { isCreating = false }
        do {
            let json = resultJSON
            let inputSignature = signature
            try await BlockingIO.run {
                var error: NSError?
                LibboxCheckConfig(try LXProfileOverrides.normalizeWireGuardIdleForLX36(json), &error)
                if let error { throw error }
            }
            guard inputSignature == signature else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Параметры изменились во время проверки.")
            }
            let existing = try await ProfileManager.get(by: name)
            if let existing {
                guard Self.isGeneratorOwnedProfile(existing) else {
                    throw LocalGeneratorEngine.GeneratorError.invalidInput("Профиль с таким именем уже существует и не создан локальным генератором. Выберите другое имя.")
                }
                try await replaceGeneratedProfile(existing, json: json, start: start)
                environments.profileUpdate.send()
                alert = AlertState(title: "Профиль обновлён", message: "«\(name)» обновлён без создания копии.")
                return
            }
            let filename = "config_local_\(UUID().uuidString).json"
            let relativePath = "configs/\(filename)"
            let directory = FilePath.sharedDirectory.appendingPathComponent("configs", isDirectory: true)
            let configFile = directory.appendingPathComponent(filename)
            try await BlockingIO.run {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try json.write(to: configFile, atomically: true, encoding: .utf8)
            }
            let profile = Profile(name: name, type: .local, path: relativePath, autoUpdate: false, lastUpdated: Date())
            do {
                try await ProfileManager.create(profile)
            } catch {
                try? FileManager.default.removeItem(at: configFile)
                throw error
            }
            defer { environments.profileUpdate.send() }
            if start {
                try await activate(profile)
                alert = AlertState(title: "VPN запущен", message: "«\(name)» — локальный профиль. Яндекс Функция не использовалась.")
            } else {
                alert = AlertState(title: "Профиль создан", message: "«\(name)» добавлен в список. Текущий VPN не изменён.")
            }
        } catch {
            alert = AlertState(title: start ? "Запуск локального VPN" : "Создать профиль", message: error.localizedDescription)
        }
    }

    /// Recognise existing b55 profiles by the dedicated generator path, never
    /// overwrite an imported local, iCloud or remote profile by name alone.
    static func isGeneratorOwnedProfile(_ profile: Profile) -> Bool {
        guard profile.type == .local, profile.id != nil,
              profile.path.hasPrefix("configs/config_local_"),
              profile.path.hasSuffix(".json") else { return false }
        let identifier = profile.path.dropFirst("configs/config_local_".count).dropLast(".json".count)
        return UUID(uuidString: String(identifier)) != nil
    }

    private func replaceGeneratedProfile(_ profile: Profile, json: String, start: Bool) async throws {
        let configFile = FilePath.sharedDirectory.appendingPathComponent(profile.path)
        let oldData = try await BlockingIO.run { try Data(contentsOf: configFile) }
        let selected = await SharedPreferences.selectedProfileID.get() == profile.mustID
        let connected = environments.extensionProfile?.status == .connected
        if selected && environments.extensionProfile?.isTransitioning == true {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Дождитесь завершения переключения VPN.")
        }
        let oldUpdated = profile.lastUpdated
        let restore: () async throws -> Void = {
            try await BlockingIO.run { try oldData.write(to: configFile, options: .atomic) }
        }
        do {
            try await BlockingIO.run { try Data(json.utf8).write(to: configFile, options: .atomic) }
            profile.lastUpdated = Date()
            try await ProfileManager.update(profile)
            if start || (selected && connected) {
                try await activate(profile, restoreConfigOnFailure: restore)
            }
        } catch {
            let originalError = error
            do {
                try await restore()
                profile.lastUpdated = oldUpdated
                try await ProfileManager.update(profile)
            } catch {
                throw LocalGeneratorEngine.GeneratorError.generation("PROFILE_UPDATE_ROLLBACK_FAILED")
            }
            throw originalError
        }
    }

    /// Reuse the established transactional selection/reload behavior. The
    /// previous profile stays in the database and is restored on failure.
    private func activate(_ profile: Profile, restoreConfigOnFailure: (() async throws -> Void)? = nil) async throws {
        guard let id = profile.id, environments.remoteServer == nil else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Локальный запуск недоступен в режиме удалённого управления.")
        }
        if environments.extensionProfile == nil || environments.extensionProfile?.status == .invalid {
            try await ExtensionProfile.install()
            await environments.reload()
        }
        guard let tunnel = environments.extensionProfile, !tunnel.isTransitioning,
              tunnel.status == .connected || tunnel.status == .disconnected else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Дождитесь завершения переключения VPN. Локальный профиль сохранён.")
        }
        let previous = await SharedPreferences.selectedProfileID.get()
        let wasConnected = tunnel.status == .connected
        await SharedPreferences.selectedProfileID.set(id)
        do {
            guard await SharedPreferences.selectedProfileID.get() == id else {
                throw LocalGeneratorEngine.GeneratorError.generation("PROFILE_SELECTION_FAILED")
            }
            if wasConnected {
                try await tunnel.reloadService()
            } else {
                try await tunnel.start()
            }
            guard tunnel.status.isConnectedStrict else {
                throw LocalGeneratorEngine.GeneratorError.generation("VPN_NOT_CONNECTED")
            }
            environments.connect()
            environments.selectedProfileUpdate.send()
        } catch {
            let originalActivationError = error
            await SharedPreferences.selectedProfileID.set(previous)
            // Restore bytes before reloading the previously selected profile,
            // including when previous == id (in-place refresh).
            if let restoreConfigOnFailure {
                do { try await restoreConfigOnFailure() }
                catch {
                    environments.selectedProfileUpdate.send()
                    throw LocalGeneratorEngine.GeneratorError.generation("PROFILE_UPDATE_ROLLBACK_FAILED")
                }
            }
            if previous >= 0 {
                do {
                    if tunnel.status == .connected {
                        try await tunnel.reloadService()
                    } else if tunnel.status == .disconnected {
                        try await tunnel.refreshDesiredStartOptions(allowDeferredWhenIsolated: true)
                        if wasConnected { try await tunnel.start() }
                    }
                } catch {
                    environments.selectedProfileUpdate.send()
                    throw NSError(domain: "LocalGenerator.VPNActivation", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: "Не удалось применить конфигурацию и подтвердить восстановление предыдущей: \(originalActivationError.localizedDescription); откат: \(error.localizedDescription)"
                    ])
                }
            }
            environments.selectedProfileUpdate.send()
            throw error
        }
    }
}
#else
public struct LocalGeneratorView: View {
    public init() {}
    public var body: some View {
        Text("Локальный генератор доступен в iOS-приложении.")
    }
}
#endif
