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
    @State private var resultGraphSignature: String?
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
                Text("Локальный генератор v2.0.0-alpha.66. JSON формируется на iPhone. Яндекс Функция не вызывается; облачные профили остаются без изменений.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if page != .generation {
                routingSection
                poolsSection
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
            Text("Критерии W, R, G и C, исключения и ручные назначения находятся в настройках подписки. Переключатели выше определяют использование соответствующих пулов.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var poolsSection: some View {
        Section("Фильтры пулов Gemini и Claude") {
            variableField("GEMINI_NODES", "Gemini+ · узлы Gemini", hint: "Фрагменты имён через |")
            variableField("CLAUDE_NODES", "Claude+ · узлы Claude", hint: "Фрагменты имён через |")
            Text("Gemini+ задаёт узлы пула Gemini (G), Claude+ — пула Claude (C: прямой, через Россию и через Стратегию). Пустое поле — значение по умолчанию. Значение сохраняется и переживает обновление подписки.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var transportSection: some View {
        Section("Транспорт и устойчивость") {
            flag("ip_race", "IP Race")
            flag("direct_frag", "Direct Fragment")
            flag("hybrid_check", "Hybrid Check")
            flag("sniff_guard", "Sniff Guard")
            flag("dedup", "Дедупликация")
            flag("fallback", "Резервирование провайдера")
            flag("no_xhttp", "Исключить XHTTP")
            flag("int", "Прерывать соединения при переключении")
            Picker("FinalMask", selection: queryBinding("finalmask", fallback: "false")) {
                Text("Выключен").tag("false")
                Text("Включён").tag("true")
                Text("Extended").tag("extended")
            }
            Text("URLTest LX.40: удержание рабочего узла; числовой tolerance не применяется.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
        resultGraphSignature = nil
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
            let appliedSignature: String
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
                appliedSignature = try CS01GraphEvidence.applicationSignature(raw: raw, env: env, query: options, policy: store.policy)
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
            resultGraphSignature = appliedSignature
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
                try await replaceWithRefreshRecipe(existing, json: json, start: start)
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
            try refreshRecipe.save(for: profile)
            if start {
                try await Self.activate(profile, environments: environments)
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

    // A profile owns its source UUID and generation parameters. The editor's
    // currently selected source must never silently become another profile's source.
    struct RefreshRecipe: Codable, Equatable {
        let sourceID: UUID
        let query: [String:String]
        let variables: [String:String]
        // Optional for lossless decoding of B83/B84 recipes. Missing means unknown, not applied.
        var appliedSignature: String? = nil

        func needsApply(_ signature: String) -> Bool { appliedSignature != signature }

        @MainActor static func file(for profile: Profile) throws -> URL {
            guard LocalGeneratorView.isGeneratorOwnedProfile(profile) else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Профиль не создан локальным генератором.")
            }
            return try LocalGeneratorEngine.privateStorageURL("recipe-" + URL(fileURLWithPath: profile.path).lastPathComponent)
        }
        @MainActor static func load(for profile: Profile) throws -> Self? {
            let url = try file(for: profile)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        }
        @MainActor func save(for profile: Profile) throws {
            try JSONEncoder().encode(self).write(to: Self.file(for: profile), options: [.atomic, .completeFileProtection])
        }
        func source(in settings: CS01Settings) throws -> CS01SourceDescriptor {
            guard let source = ([settings.active] + settings.otherSources).first(where: { $0.id == sourceID }),
                  source.aggregateSources != nil || (source.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !source.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("У профиля нет доступного URL подписки. Выберите источник в Config Studio и пересохраните профиль.")
            }
            return source
        }
        func environment(for source: CS01SourceDescriptor) -> [String:String] {
            variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }.merging(source.fetch) { _, new in new }
        }
        static func canonicalJSON(_ content: String) throws -> Data {
            let value = try JSONSerialization.jsonObject(with: Data(content.utf8))
            return try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        }
    }

    private var refreshRecipe: RefreshRecipe {
        RefreshRecipe(sourceID: sourceID, query: query, variables: variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }, appliedSignature: resultGraphSignature)
    }

    private func replaceWithRefreshRecipe(_ profile: Profile, json: String, start: Bool) async throws {
        let file = try RefreshRecipe.file(for: profile)
        let old = try Self.savedBytes(file)
        try refreshRecipe.save(for: profile)
        do {
            try await Self.replaceGeneratedProfile(profile, json: json, start: start, environments: environments)
        } catch {
            try Self.restoreBytes(old, to: file)
            throw error
        }
    }

    private static func savedBytes(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }

    private static func restoreBytes(_ bytes: Data?, to url: URL) throws {
        if let bytes {
            try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        } else if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    private static var dashboardRefreshInProgress = false

    static func refreshGeneratedProfile(_ profile: Profile) async throws {
        guard isGeneratorOwnedProfile(profile), !dashboardRefreshInProgress else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Обновление локального профиля уже выполняется или недоступно.")
        }
        dashboardRefreshInProgress = true
        defer { dashboardRefreshInProgress = false }
        let settings = try CS01Settings.load()
        let selectedAtStart = await SharedPreferences.selectedProfileID.get()
        let previousJSON = try await profile.readAsync()
        let oldUpdated = profile.lastUpdated
        let engine = LocalGeneratorEngine()
        var recipe: RefreshRecipe
        if let saved = try RefreshRecipe.load(for: profile) {
            recipe = saved
        } else {
            // Legacy B81/B82 profiles have no source linkage. Only migrate
            // when the current stored subscription reproduces the exact JSON.
            guard settings.otherSources.isEmpty,
                  settings.profileName.trimmingCharacters(in: .whitespacesAndNewlines) == profile.name else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Пересохраните этот профиль в Config Studio один раз, чтобы привязать его к источнику.")
            }
            let candidate = RefreshRecipe(sourceID: settings.sourceID, query: settings.query, variables: settings.variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") })
            let source = try candidate.source(in: settings)
            let env = candidate.environment(for: source)
            let key = source.id.uuidString
            guard CS01Store.exists(key),
                  try savedBytes(LocalGeneratorEngine.privateStorageURL("snapshot-\(key).json")) != nil else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Нет исходного снимка. Пересохраните профиль в Config Studio.")
            }
            let accepted = try await engine.loadSource(source.url.trimmingCharacters(in: .whitespacesAndNewlines), variables: env, query: candidate.query, preview: true, storedOnly: true, sourceID: source.id)
            let oldStore = try CS01Store.load(key)
            let generated = try await engine.execute(variables: env, subscription: accepted.sourceBody, query: candidate.query, policy: oldStore.policy)
            guard !accepted.stale, let json = generated.json,
                  try RefreshRecipe.canonicalJSON(json) == RefreshRecipe.canonicalJSON(previousJSON) else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Нельзя однозначно определить источник прежнего профиля. Пересохраните его в Config Studio.")
            }
            recipe = candidate
        }
        let source = try recipe.source(in: settings)
        let env = recipe.environment(for: source)
        let url = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = source.id.uuidString
        guard recipe.query["platform"] != "windows", CS01Store.exists(key) else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог источника отсутствует или профиль не предназначен для iOS.")
        }
        let storeURL = try LocalGeneratorEngine.privateStorageURL("cs01-\(key).json")
        let snapshotURL = try LocalGeneratorEngine.privateStorageURL("snapshot-\(key).json")
        let graphURL = try LocalGeneratorEngine.privateStorageURL("graph-\(key).json")
        let recipeURL = try RefreshRecipe.file(for: profile)
        let backupURLs = [storeURL, snapshotURL, graphURL, recipeURL]
        let backups = try backupURLs.map { try savedBytes($0) }
        var store = try CS01Store.load(key)
        // No cache fallback or persistent snapshot changes on a failed download.
        let loaded: LocalGeneratorEngine.GeneratedSubscription
        if let members = source.aggregateSources {
            let raw = try await engine.aggregateInput(members,settings:settings,variables:env,query:recipe.query,fresh:true)
            let result = try await engine.execute(variables:env,subscription:raw,query:recipe.query,preview:true,captureDocuments:true)
            loaded = .init(result:result,origin:"Объединённая подписка",sourceBody:raw,savedAt:Date(),stale:false)
        } else {
            loaded = try await engine.loadSource(url, variables: env, query: recipe.query, preview: true, freshOnly: true)
        }
        guard !loaded.stale, let rows = loaded.result.catalog else {
            throw LocalGeneratorEngine.GeneratorError.generation("CS01_CATALOG_MISSING")
        }
        _ = store.reconcile(rows, profiles: loaded.result.profiles ?? [], snapshotDigest: CS01Store.snapshotDigest(loaded.sourceBody), documents: loaded.result.privateDocuments, at: loaded.savedAt)
        let generated = try await engine.execute(variables: env, subscription: loaded.sourceBody, query: recipe.query, policy: store.policy)
        guard let json = generated.json, let graph = generated.catalog,
              try await LocalGeneratorEngine.validateGraph(json, query: recipe.query) == true else {
            throw LocalGeneratorEngine.GeneratorError.generation("CORE_CONFIG_VALIDATION_FAILED")
        }
        try await Self.validateProfileSettings(json, profileID: profile.mustID)
        store.updatePassports(graph)
        let evidence = try CS01GraphEvidence(signature: CS01GraphEvidence.signature(raw: loaded.sourceBody, env: env, query: recipe.query, policy: store.policy), generatedAt: Date(), coreValidated: true, rows: graph)
        recipe.appliedSignature = try CS01GraphEvidence.applicationSignature(raw: loaded.sourceBody, env: env, query: recipe.query, policy: store.policy)
        let snapshot = try source.aggregateSources != nil ? LocalGeneratorEngine.aggregateSnapshotData(loaded) : LocalGeneratorEngine.freshSnapshotData(loaded, url: url, variables: env)
        let latest = try CS01Settings.load()
        let currentJSON = try await profile.readAsync()
        try Task.checkCancellation()
        guard try recipe.source(in: latest) == source,
              (source.aggregateSources == nil || ([settings.active] + settings.otherSources).filter { source.aggregateSources?.contains($0.id) == true } == ([latest.active] + latest.otherSources).filter { source.aggregateSources?.contains($0.id) == true }),
              try backupURLs.map({ try savedBytes($0) }) == backups,
              currentJSON == previousJSON,
              await SharedPreferences.selectedProfileID.get() == selectedAtStart else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Источник, профиль или выбор VPN изменились. Повторите обновление.")
        }
        var jsonWritten = false
        do {
            try store.save(key)
            try snapshot.write(to: snapshotURL, options: [.atomic, .completeFileProtection])
            try evidence.save(sourceID: source.id)
            try recipe.save(for: profile)
            if json != previousJSON {
                try await profile.writeAsync(json)
                jsonWritten = true
                try await profile.onProfileUpdated()
            }
            profile.lastUpdated = Date()
            try await ProfileManager.update(profile)
        } catch {
            let original = error
            var rollbackFailed = false
            for (file, bytes) in zip(backupURLs, backups) {
                do { try restoreBytes(bytes, to: file) }
                catch { rollbackFailed = true }
            }
            if jsonWritten {
                do {
                    try await profile.writeAsync(previousJSON)
                    try await profile.onProfileUpdated()
                } catch { rollbackFailed = true }
            }
            profile.lastUpdated = oldUpdated
            do { try await ProfileManager.update(profile) }
            catch { rollbackFailed = true }
            if rollbackFailed { throw LocalGeneratorEngine.GeneratorError.generation("PROFILE_UPDATE_ROLLBACK_FAILED") }
            throw original
        }
    }

    // Apply the exact accepted catalog, without downloading a newer subscription
    // or substituting the current global generator options for a profile's recipe.
    static func applyCatalogPolicy(profileID: Int64, sourceID: UUID, raw: String, expectedSignature: String, environments: ExtensionEnvironments) async throws {
        guard !dashboardRefreshInProgress, environments.remoteServer == nil else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Обновление профиля уже выполняется или недоступно.")
        }
        dashboardRefreshInProgress = true
        defer { dashboardRefreshInProgress = false }
        let settings = try CS01Settings.load()
        guard settings.sourceID == sourceID,
              let profile = try await ProfileManager.get(profileID), isGeneratorOwnedProfile(profile),
              var recipe = try RefreshRecipe.load(for: profile), recipe.sourceID == sourceID,
              recipe.query["platform"] != "windows", CS01Store.exists(sourceID.uuidString) else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Выбранный профиль не привязан к этой подписке.")
        }
        let source = settings.active
        let env = recipe.environment(for: source)
        let storeURL = try LocalGeneratorEngine.privateStorageURL("cs01-\(sourceID.uuidString).json")
        let snapshotURL = try LocalGeneratorEngine.privateStorageURL("snapshot-\(sourceID.uuidString).json")
        let recipeURL = try RefreshRecipe.file(for: profile)
        let watched = [storeURL, snapshotURL, recipeURL]
        let before = try watched.map { try savedBytes($0) }
        let store = try CS01Store.load(sourceID.uuidString)
        let signature = try CS01GraphEvidence.applicationSignature(raw: raw, env: env, query: recipe.query, policy: store.policy)
        guard store.lastSnapshotDigest == CS01Store.snapshotDigest(raw), signature == expectedSignature else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Настройки изменились. Повторите применение.")
        }
        let previousJSON = try await profile.readAsync()
        let previousSelection = await SharedPreferences.selectedProfileID.get()
        let generated = try await LocalGeneratorEngine().execute(variables: env, subscription: raw, query: recipe.query, policy: store.policy)
        guard let json = generated.json,
              try await LocalGeneratorEngine.validateGraph(json, query: recipe.query) == true else {
            throw LocalGeneratorEngine.GeneratorError.generation("CORE_CONFIG_VALIDATION_FAILED")
        }
        try Task.checkCancellation()
        let latest = try CS01Settings.load()
        let currentJSON = try await profile.readAsync()
        guard latest.active == source,
              try watched.map({ try savedBytes($0) }) == before,
              currentJSON == previousJSON,
              await SharedPreferences.selectedProfileID.get() == previousSelection,
              let currentProfile = try await ProfileManager.get(profileID),
              currentProfile.path == profile.path, currentProfile.type == profile.type else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Источник, профиль или выбор VPN изменились. Повторите применение.")
        }
        recipe.appliedSignature = signature
        try recipe.save(for: currentProfile)
        do {
            // Existing atomic write, validation and rollback path. Never start or
            // select another VPN: only reload the selected, connected profile.
            try await replaceGeneratedProfile(currentProfile, json: json, start: false, environments: environments)
        } catch {
            do { try restoreBytes(before[2], to: recipeURL) }
            catch { throw LocalGeneratorEngine.GeneratorError.generation("PROFILE_UPDATE_ROLLBACK_FAILED") }
            throw error
        }
        environments.profileUpdate.send()
    }

    private static func validateProfileSettings(_ json: String, profileID: Int64) async throws {
        let overrides = await SharedPreferences.lxOverridesJSON.get()
        let effective = try LXProfileOverrides.apply(json, profileID: profileID, storedJSON: overrides)
        try await BlockingIO.run {
            var error: NSError?
            LibboxCheckConfig(effective, &error)
            if let error { throw error }
        }
    }

    private static func replaceGeneratedProfile(_ profile: Profile, json: String, start: Bool, environments: ExtensionEnvironments) async throws {
        try await validateProfileSettings(json, profileID: profile.mustID)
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
                try await activate(profile, environments: environments, restoreConfigOnFailure: restore, startIfDisconnected: start)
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
    private static func activate(_ profile: Profile, environments: ExtensionEnvironments, restoreConfigOnFailure: (() async throws -> Void)? = nil, startIfDisconnected: Bool = true) async throws {
        guard let id = profile.id, environments.remoteServer == nil else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Локальный запуск недоступен в режиме удалённого управления.")
        }
        if !startIfDisconnected {
            guard await SharedPreferences.selectedProfileID.get() == id else {
                throw LocalGeneratorEngine.GeneratorError.generation("PROFILE_SELECTION_CHANGED")
            }
            if environments.extensionProfile?.status == .disconnected { return }
            guard environments.extensionProfile?.status == .connected else {
                throw LocalGeneratorEngine.GeneratorError.generation("VPN_STATE_CHANGED")
            }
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
            } else if startIfDisconnected {
                try await tunnel.start()
            } else {
                throw LocalGeneratorEngine.GeneratorError.generation("VPN_STATE_CHANGED")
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

    // MARK: - Corp dashboard toggle (CORP-001)

    /// One-press Corp toggle for the Dashboard card: reproduces the manual
    /// scenario "flip the CorpVPN checkbox in settings, regenerate, start".
    /// The flipped checkbox is persisted first (exactly like the settings
    /// screen does), then the configuration is regenerated from the stored
    /// subscription and the VPN is (re)started on the generator-owned
    /// profile named in the settings (profileName). On any failure the
    /// checkbox is rolled back so the Dashboard state stays truthful.
    /// Returns the new corp state.
    @MainActor static func runCorpToggle(environments: ExtensionEnvironments) async throws -> Bool {
        guard environments.remoteServer == nil else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Corp-переключение недоступно в режиме удалённого управления.")
        }
        guard !dashboardRefreshInProgress else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Обновление локального профиля уже выполняется.")
        }
        dashboardRefreshInProgress = true
        defer { dashboardRefreshInProgress = false }
        let original = try CS01Settings.load()
        let name = original.profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Укажите название локального профиля в параметрах генератора.")
        }
        guard original.query["platform"] != "windows" else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Платформа генератора — Windows (экспорт). Верните вариант iOS в параметрах.")
        }
        guard !original.subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !(original.pastedSubscription ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Источник подписки не настроен. Обновите его в Config Studio.")
        }
        guard CS01Store.exists(original.sourceID.uuidString) else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог источника отсутствует. Обновите источник в Config Studio.")
        }
        let newCorp = !original.corpEnabled
        let flipped = flippedSettings(from: original, corp: newCorp)
        try flipped.save()
        do {
            let generated = try await generateCorpJSON(from: flipped)
            try await applyCorpJSON(generated.json, appliedSignature: generated.appliedSignature,
                                    settings: flipped,
                                    environments: environments)
            environments.profileUpdate.send()
            return newCorp
        } catch {
            // Restore the checkbox value without clobbering concurrent
            // settings edits: reload, then revert only the corp key.
            if let latest = try? CS01Settings.load() {
                var restored = latest
                restored.query["corp"] = original.query["corp"]
                try? restored.save()
            } else {
                try? original.save()
            }
            throw error
        }
    }

    /// Apply the same checkbox semantics as the settings screen: on is
    /// "true", off is "false" (never absent), so the settings UI and the
    /// card always agree.
    private static func flippedSettings(from settings: CS01Settings, corp: Bool) -> CS01Settings {
        settings.withCorp(corp)
    }

    /// Headless equivalent of the settings screen's "Сформировать": reuse
    /// the reviewed catalog (no fresh download), reconcile the store and
    /// compile the JSON with the flipped corp option.
    @MainActor private static func generateCorpJSON(from settings: CS01Settings) async throws -> (json: String, appliedSignature: String) {
        let engine = LocalGeneratorEngine()
        let env = settings.variables
        let options = settings.query
        let pasted = (settings.pastedSubscription ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceKey = settings.sourceID.uuidString
        guard CS01Store.exists(sourceKey) else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог источника отсутствует. Обновите источник в Config Studio.")
        }
        let loaded: LocalGeneratorEngine.GeneratedSubscription
        if !pasted.isEmpty {
            loaded = try await engine.loadPasted(pasted, sourceID: settings.sourceID, variables: env, query: options, refresh: false)
        } else {
            loaded = try await engine.loadSource(settings.subscriptionURL.trimmingCharacters(in: .whitespacesAndNewlines), variables: env, query: options, preview: true, storedOnly: true, sourceID: settings.sourceID)
        }
        guard let rows = loaded.result.catalog else {
            throw LocalGeneratorEngine.GeneratorError.generation("CS01_CATALOG_MISSING")
        }
        var store = try CS01Store.load(sourceKey)
        _ = store.reconcile(rows, profiles: loaded.result.profiles ?? [], snapshotDigest: CS01Store.snapshotDigest(loaded.sourceBody), documents: loaded.result.privateDocuments, at: loaded.savedAt)
        try store.save(sourceKey)
        let appliedSignature = try CS01GraphEvidence.applicationSignature(raw: loaded.sourceBody, env: env, query: options, policy: store.policy)
        let evidenceSignature = try CS01GraphEvidence.signature(raw: loaded.sourceBody, env: env, query: options, policy: store.policy)
        let generated = try await engine.execute(variables: env, subscription: loaded.sourceBody, query: options, policy: store.policy)
        guard let json = generated.json, let data = json.data(using: .utf8),
            (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT")
        }
        let validated = try await LocalGeneratorEngine.validateGraph(json, query: options)
        if let graph = generated.catalog {
            var updated = try CS01Store.load(sourceKey)
            updated.updatePassports(graph)
            try updated.save(sourceKey)
            try CS01GraphEvidence(signature: evidenceSignature, generatedAt: Date(), coreValidated: validated, rows: graph).save(sourceID: settings.sourceID)
        }
        return (json, appliedSignature)
    }

    /// Headless equivalent of "Сформировать и запустить": validate the JSON,
    /// update (or create) the generator-owned profile named in the settings
    /// together with its refresh recipe, and start the VPN on it.
    @MainActor private static func applyCorpJSON(_ json: String, appliedSignature: String, settings: CS01Settings, environments: ExtensionEnvironments) async throws {
        try await BlockingIO.run {
            var error: NSError?
            LibboxCheckConfig(try LXProfileOverrides.normalizeWireGuardIdleForLX36(json), &error)
            if let error { throw error }
        }
        let name = settings.profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipe = RefreshRecipe(sourceID: settings.sourceID, query: settings.query, variables: settings.variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }, appliedSignature: appliedSignature)
        if let existing = try await ProfileManager.get(by: name) {
            guard isGeneratorOwnedProfile(existing) else {
                throw LocalGeneratorEngine.GeneratorError.invalidInput("Профиль «\(name)» уже существует и не создан локальным генератором. Выберите другое имя.")
            }
            let file = try RefreshRecipe.file(for: existing)
            let old = try savedBytes(file)
            try recipe.save(for: existing)
            do {
                try await replaceGeneratedProfile(existing, json: json, start: true, environments: environments)
            } catch {
                try restoreBytes(old, to: file)
                throw error
            }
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
        try recipe.save(for: profile)
        try await activate(profile, environments: environments)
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
