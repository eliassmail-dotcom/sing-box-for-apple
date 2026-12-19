#if os(iOS)
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import Library

@MainActor
final class CS01Session: ObservableObject {
    @Published private(set) var store = CS01Store()
    private var rowsByFingerprint: [String:[CS01Row]] = [:]
    @Published private(set) var rows: [CS01Row] = [] {
        didSet { rowsByFingerprint = Dictionary(grouping: rows, by: \.fingerprint) }
    }
    @Published private(set) var profiles: [CS01ProviderProfile] = []
    var technicalProfiles: [CS01ProviderProfile] { profiles.filter(\.technical) }
    // The archive and policy still use occurrence IDs. The catalog projects
    // them to unique connections without changing any generator input.
    var uniqueRows: [CS01Row] {
        var seen = Set<String>()
        let ordinary = rows.filter { $0.profileTechnical != true }
        let technical = rows.filter { $0.profileTechnical == true }
        return (ordinary + technical).compactMap { row in
            guard seen.insert(row.fingerprint).inserted else { return nil }
            let group = occurrences(row)
            // Keep an ordinary provider name if available.
            return group.first { $0.profileTechnical != true && $0.available }
                ?? group.first { $0.profileTechnical != true && $0.allowed }
                ?? group.first { $0.profileTechnical != true }
                ?? group.first { $0.available } ?? group.first { $0.allowed } ?? row
        }
    }
    func occurrences(_ row: CS01Row) -> [CS01Row] { rowsByFingerprint[row.fingerprint] ?? [] }
    func connectionAvailability(_ row: CS01Row) -> CS01ConnectionAvailability { .init(occurrences(row)) }
    func connectionAllowed(_ row: CS01Row) -> Bool { !connectionAvailability(row).excluded }
    func technicalOnly(_ row: CS01Row) -> Bool { occurrences(row).allSatisfy { $0.profileTechnical == true } }
    func connectionEligible(_ row: CS01Row) -> Bool { occurrences(row).contains { $0.allowed && $0.eligible } }
    func connectionSupported(_ row: CS01Row) -> Bool { occurrences(row).contains(where: \.technicallySupported) }
    func uniqueCount(where matches: (CS01Row) -> Bool) -> Int {
        Set(rows.filter(matches).map(\.fingerprint)).count
    }
    @Published private(set) var applicationInputRevision = 0
    @Published private(set) var busy = false
    @Published var message: String?
    @Published private(set) var changes: CS01ChangeSummary?
    @Published private(set) var ready = false
    @Published private(set) var generationError: String?
    @Published private(set) var coreValidated: Bool?
    @Published private(set) var graphDate: Date?
    private let engine = LocalGeneratorEngine()
    private var raw = ""
    private var key = ""
    private(set) var sourceID = UUID()
    private var env: [String: String] = [:]
    private var query: [String: String] = [:]

    /// SVC-001 UX: raw generator error codes are a machine contract; users
    /// get an actionable description instead of the code alone.
    static func friendlyGenerationError(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let messages: [String: String] = [
            "NO_CLAUDE_NODES_MATCHED": "Claude: среди узлов подписки нет совпадений с фильтром «Claude+» (CLAUDE_NODES). Откройте «Параметры генератора», задайте фрагменты имён нужных узлов (например: Чехия) или включите узлы в категории Claude, затем сохраните настройки снова.",
            "CLAUDE_NODES_NOT_CONFIGURED": "Claude: не задан фильтр узлов «Claude+» (CLAUDE_NODES). Откройте «Параметры генератора» и укажите фрагменты имён узлов для пула Claude.",
            "CLAUDE_RESERVED_TAG_COLLISION": "Claude: имя одного из узлов подписки конфликтует с зарезервированным тегом группы Claude. Переименуйте или исключите этот узел.",
        ]
        for (code, message) in messages where raw.hasSuffix(code) { return message }
        return raw
    }

    func clearDeletedSource() {
        guard !busy else { return }
        store = CS01Store(); rows = []; profiles = []; raw = ""; key = ""
        ready = false; changes = nil; coreValidated = nil; graphDate = nil
        generationError = nil; message = nil
    }

    func load(sourceID: UUID, url: String, pasted: String, variables: [String: String], query: [String: String], refresh: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let sourceKey = sourceID.uuidString
            self.sourceID = sourceID
            if sourceKey != key {
                rows = []; profiles = []; raw = ""; ready = false; changes = nil; coreValidated = nil; graphDate = nil; generationError = nil
                store = try CS01Store.load(sourceKey)
                key = sourceKey
            }
            self.env = variables
            self.query = query
            let source: String, base: LocalGeneratorEngine.Result, date: Date, stale: Bool
            if !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let loaded = try await engine.loadPasted(pasted, sourceID: sourceID, variables: variables, query: query, refresh: refresh)
                source = loaded.sourceBody; base = loaded.result; date = loaded.savedAt; stale = loaded.stale
            } else {
                guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                let loaded = try await engine.loadSource(url.trimmingCharacters(in: .whitespacesAndNewlines), variables: variables, query: query, preview: true, storedOnly: !refresh, sourceID: sourceID)
                source = loaded.sourceBody; base = loaded.result; date = loaded.savedAt; stale = loaded.stale
            }
            guard !Task.isCancelled, let catalog = base.catalog else { return }
            var candidate = store
            let diff = candidate.reconcile(catalog, profiles: base.profiles ?? [], snapshotDigest: CS01Store.snapshotDigest(source), documents: base.privateDocuments, at: date)
            let result = candidate.policy.isEmpty ? base : try await engine.execute(variables: variables, subscription: source, query: query, policy: candidate.policy, preview: true)
            guard !Task.isCancelled, let processed = result.catalog else { return }
            candidate.updatePassports(processed)
            // Do not change retention on a read, stale fallback or failed
            // generation. Commit maintenance with the accepted fresh snapshot.
            if refresh && !stale { candidate.compactArchivedDetails(at: Date()) }
            try candidate.save(key)
            store = candidate; raw = source; profiles = result.profiles ?? base.profiles ?? []; ready = true; generationError = nil
            restoreGraph(processed)
            applicationInputRevision += 1
            if refresh { changes = diff }
            message = stale ? "Показана последняя принятая копия. Новые настройки ещё не подтверждены успешным обновлением." : nil
        } catch {
            guard !Task.isCancelled else { return }
            message = error.localizedDescription
        }
    }

    func apply(_ candidate: CS01Store) async -> Bool {
        guard !busy, ready else { return false }
        busy = true
        defer { busy = false }
        do {
            let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: candidate.policy, preview: true)
            guard !Task.isCancelled, let processed = result.catalog else { return false }
            var next = candidate; next.updatePassports(processed)
            try next.save(key)
            store = next; profiles = result.profiles ?? profiles; message = nil; generationError = nil
            restoreGraph(processed)
            applicationInputRevision += 1
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    // The fingerprint is scoped to the target profile's own generator recipe,
    // not to whichever profile or generator options happen to be selected.
    func applicationSignature(for recipe: LocalGeneratorView.RefreshRecipe) throws -> String {
        guard ready, recipe.sourceID == sourceID else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог ещё не загружен.")
        }
        let effectiveEnv = recipe.variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }
            .merging(env.filter { $0.key.hasPrefix("SUBSCRIPTION_") }) { _, new in new }
        return try CS01GraphEvidence.applicationSignature(raw: raw, env: effectiveEnv, query: recipe.query, policy: store.policy)
    }

    func applyToProfile(_ profileID: Int64, expectedSignature: String, environments: ExtensionEnvironments) async throws {
        guard !busy, ready else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог занят или ещё не загружен.")
        }
        busy = true
        defer { busy = false }
        try await LocalGeneratorView.applyCatalogPolicy(profileID: profileID, sourceID: sourceID, raw: raw, expectedSignature: expectedSignature, environments: environments)
    }

    func preview(_ candidate: CS01Store, inspectGraph: Bool = false) async throws -> [CS01Row] {
        // A cancelled SwiftUI task may still be unwinding its WebKit call.
        // Wait cooperatively for it rather than start a competing evaluation.
        while busy {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try Task.checkCancellation()
        busy = true
        defer { busy = false }
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: candidate.policy, preview: !inspectGraph, inspect: inspectGraph)
        if inspectGraph, let error = result.generationError { throw LocalGeneratorEngine.GeneratorError.generation(error) }
        return result.catalog ?? []
    }

    private func restoreGraph(_ processed: [CS01Row]) {
        rows = processed; coreValidated = nil; graphDate = nil
        if let signature = try? CS01GraphEvidence.signature(raw:raw,env:env,query:query,policy:store.policy),
           let evidence = CS01GraphEvidence.load(sourceID:sourceID,signature:signature) {
            if evidence.rows.allSatisfy({ $0.profileTechnical != nil && $0.displayName != nil }) {
                rows = evidence.rows; coreValidated = evidence.coreValidated; graphDate = evidence.generatedAt
            }
        }
    }
    func inspect() async {
        guard !busy, ready else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: store.policy, inspect: true)
            generationError = result.generationError
            if let graph = result.catalog { rows = graph }
            profiles = result.profiles ?? profiles
            coreValidated = nil; graphDate = nil
            guard let graph = result.catalog, let json = result.json, generationError == nil else { return }
            let validated = try await LocalGeneratorEngine.validateGraph(json,query:query)
            let signature = try CS01GraphEvidence.signature(raw:raw,env:env,query:query,policy:store.policy)
            let evidence = CS01GraphEvidence(signature:signature,generatedAt:Date(),coreValidated:validated,rows:graph)
            var next = store; next.updatePassports(graph)
            try next.save(key)
            try evidence.save(sourceID:sourceID)
            store = next
            coreValidated = validated; graphDate = evidence.generatedAt
        } catch {
            generationError = "CORE_OR_GRAPH_VALIDATION_FAILED"
            message = error.localizedDescription
        }
    }
    // CS2 policy edits are staged and validated as a complete graph before
    // any durable write. They never mutate the running tunnel by themselves.
    func servicePolicyTargets() async throws -> (outbounds: [String], dns: [String]) {
        guard ready, !busy else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог занят или ещё не загружен.") }
        busy = true
        defer { busy = false }
        var policy = store.policy
        policy.services = nil
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        guard let json = result.json, let data = json.data(using: .utf8),
              let graph = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT")
        }
        func tags(_ items: Any?) -> [String] {
            (items as? [[String: Any]] ?? []).compactMap { $0["tag"] as? String }
        }
        let targets = tags(graph["outbounds"]) + tags(graph["endpoints"])
        return (Array(Set(targets)).sorted(), Array(Set(tags((graph["dns"] as? [String: Any])?["servers"]))).sorted())
    }

    func topologyTargets() async throws -> (builtins: [String], dns: [String]) {
        guard ready, !busy else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог занят или ещё не загружен.") }
        busy = true
        defer { busy = false }
        var policy = store.policy
        policy.services = nil
        policy.topology = nil
        policy.identityRefs = nil
        policy.resources = nil
        policy.addressGroups = nil
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        guard let json = result.json, let data = json.data(using: .utf8),
              let graph = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT")
        }
        let builtins = ((graph["outbounds"] as? [[String: Any]] ?? []) + (graph["endpoints"] as? [[String: Any]] ?? []))
            .filter { ($0["type"] as? String) != "vless" }
            .compactMap { $0["tag"] as? String }
        let dns = ((graph["dns"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []).compactMap { $0["tag"] as? String }
        return (Array(Set(builtins)).sorted(), Array(Set(dns + (store.resources?.dnsServers.map(\.tag) ?? []))).sorted())
    }

    // Load both revisions from the accepted subscription snapshot. No network
    // request and no synthetic defaults on opening the editor.
    func effectiveGraph() async throws -> (baseline: String, current: String, revision: Int, source: UUID) {
        guard ready, !busy else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог занят или ещё не загружен.") }
        busy = true
        defer { busy = false }
        let revision = applicationInputRevision, source = sourceID
        var policy = store.policy
        policy.graphEdits = nil
        let baseline = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        guard let base = baseline.json else { throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT") }
        let current: String
        if (store.graphEdits ?? []).isEmpty { current = base }
        else {
            let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: store.policy)
            guard let json = result.json else { throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT") }
            current = json
        }
        try Task.checkCancellation()
        return (base,current,revision,source)
    }

    func saveEffectiveGraph(baseline: String, draft: String, revision: Int, source: UUID) async throws {
        guard revision == applicationInputRevision, source == sourceID, ready, !busy else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Источник изменился. Перечитайте конфигурацию.")
        }
        var candidate = store
        let edits = try LXEffectiveGraph.edits(from: baseline,to:draft)
        candidate.graphEdits = edits.isEmpty ? nil : edits
        try await commitConfiguration(candidate,source:source,expectedJSON:draft)
    }

    private func commitConfiguration(_ candidate: CS01Store, source: UUID, expectedJSON: String? = nil) async throws {
        guard ready, !busy, source == sourceID else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Источник изменился или каталог занят.") }
        busy = true
        defer { busy = false }
        var next = candidate
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: next.policy)
        guard let json = result.json, let graph = result.catalog else {
            throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT")
        }
        if let expectedJSON, try !LXEffectiveGraph.edits(from: json,to:expectedJSON).isEmpty {
            throw LocalGeneratorEngine.GeneratorError.generation("CS2_EFFECTIVE_GRAPH_ROUNDTRIP_MISMATCH")
        }
        guard try await LocalGeneratorEngine.validateGraph(json, query: query) == true else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Для сохранения необходима проверка конфигурации ядром iOS.")
        }
        try Task.checkCancellation()
        let signature = try CS01GraphEvidence.signature(raw: raw, env: env, query: query, policy: next.policy)
        next.updatePassports(graph)
        try next.save(key)
        store = next
        rows = graph
        profiles = result.profiles ?? profiles
        coreValidated = true
        graphDate = Date()
        generationError = nil
        message = nil
        try? CS01GraphEvidence(signature: signature, generatedAt: Date(), coreValidated: true, rows: graph).save(sourceID: source)
        applicationInputRevision += 1
    }

    func applyTemplate(_ template: CS2Template, replace: Bool, source: UUID) async throws {
        let candidate = try template.merged(into: store, replace: replace)
        try await commitConfiguration(candidate, source: source)
    }

    func saveTopology(_ topology: CS2Topology, source: UUID) async throws {
        var next = store
        next.topology = topology.isEmpty ? nil : topology
        try await commitConfiguration(next, source: source)
    }

    func resourceTargets() async throws -> (outbounds: [String], dns: [String]) {
        guard ready, !busy else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Каталог занят или ещё не загружен.") }
        busy = true
        defer { busy = false }
        var policy = store.policy
        policy.services = nil; policy.topology = nil; policy.identityRefs = nil
        policy.resources = nil; policy.addressGroups = nil
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: policy)
        guard let json = result.json, let data = json.data(using: .utf8),
              let graph = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LocalGeneratorEngine.GeneratorError.generation("INVALID_JSON_OUTPUT")
        }
        let targets = ((graph["outbounds"] as? [[String: Any]] ?? []) + (graph["endpoints"] as? [[String: Any]] ?? [])).compactMap { $0["tag"] as? String }
        let dns = ((graph["dns"] as? [String: Any])?["servers"] as? [[String: Any]] ?? []).compactMap { $0["tag"] as? String }
        let topology = store.topology ?? CS2Topology()
        let custom = topology.strategies.map { "cs2-strategy-" + $0.id.uuidString } + topology.chains.map { "cs2-chain-" + $0.id.uuidString }
        return (Array(Set(targets + custom)).sorted(), Array(Set(dns)).sorted())
    }

    func saveResources(_ resources: CS2Resources, source: UUID) async throws {
        var next = store
        next.resources = resources.isEmpty ? nil : resources
        try await commitConfiguration(next, source: source)
    }

    func saveAddressGroups(_ groups: [CS2AddressGroup], source: UUID) async throws {
        var next = store
        next.addressGroups = groups.isEmpty ? nil : groups
        try await commitConfiguration(next, source: source)
    }

    var googlePresetSelection: CS2PresetSelection {
        store.presetSelections?.first(where: { $0.id == "google-gemini" })
            ?? CS2PresetSelection(id: "google-gemini", enabled: query["gmode"] == "true", dnsEnabled: query["gemini_dns"] == "true")
    }

    var claudePresetSelection: CS2PresetSelection {
        store.presetSelections?.first(where: { $0.id == "anthropic-claude" })
            ?? CS2PresetSelection(id: "anthropic-claude", enabled: query["cmode"] == "true")
    }

    func saveServicePolicies(_ policies: [CS2ServicePolicy], selections: [CS2PresetSelection]?, source: UUID) async throws {
        guard policies.count <= 128, policies.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw LocalGeneratorEngine.GeneratorError.invalidInput("Укажите название каждой политики.")
        }
        var next = store
        next.services = policies.isEmpty ? nil : policies
        next.presetSelections = selections
        try await commitConfiguration(next, source: source)
    }

    func setName(_ name: String) {
        guard !key.isEmpty, !busy else { return }
        var candidate = store
        candidate.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.name.isEmpty { candidate.name = "Основная" }
        do { try candidate.save(key); store = candidate }
        catch { message = "Не удалось сохранить название подписки." }
    }
}

enum CS01Category: String, CaseIterable, Identifiable {
    case white, russia, gemini, claude, exclude
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: "Белые списки"
        case .russia: "Российский транспорт"
        case .gemini: "Gemini"
        case .claude: "Claude"
        case .exclude: "Встроенные исключения"
        }
    }
    var letter: String {
        switch self { case .white: "W"; case .russia: "R"; case .gemini: "G"; case .claude: "C"; case .exclude: "−" }
    }
    var color: Color {
        switch self {
        case .white: Color(red: 98/255, green: 150/255, blue: 123/255)
        case .russia: Color(red: 100/255, green: 139/255, blue: 165/255)
        case .gemini: Color(red: 151/255, green: 128/255, blue: 181/255)
        case .claude: Color(red: 217/255, green: 119/255, blue: 87/255)
        case .exclude: .secondary
        }
    }
    func matches(_ row: CS01Row) -> Bool {
        switch self { case .white: row.white; case .russia: row.russia; case .gemini: row.gemini; case .claude: row.claude ?? false; case .exclude: !row.allowed }
    }
    func automatic(_ row: CS01Row) -> Bool {
        switch self { case .white: row.autoWhite; case .russia: row.autoRussia; case .gemini: row.autoGemini; case .claude: row.autoClaude ?? false; case .exclude: false }
    }
    func manual(_ value: CS01Override) -> Bool? {
        switch self { case .white: value.white; case .russia: value.russia; case .gemini: value.gemini; case .claude: value.claude; case .exclude: value.enabled }
    }
    func set(_ value: Bool?, in override: inout CS01Override) {
        switch self { case .white: override.white = value; case .russia: override.russia = value; case .gemini: override.gemini = value; case .claude: override.claude = value; case .exclude: override.enabled = value }
    }
    static var system: [Self] { [.white, .russia, .gemini, .claude] }
}

struct CS01Badge: View {
    let category: CS01Category
    var manual = false
    var body: some View {
        Text(category.letter)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(manual ? Color.white : category.color)
            .frame(width: 23, height: 23)
            .background(manual ? category.color : category.color.opacity(0.12), in: Circle())
            .overlay(Circle().strokeBorder(category.color, lineWidth: 1))
            .accessibilityLabel(category.title + (manual ? ", вручную" : ", автоматически"))
    }
}

@MainActor
struct CS01WorkspaceView: View {
    @State private var settings: CS01Settings?
    @StateObject private var session = CS01Session()
    private var isFixture = false
    init() {}
    #if DEBUG
    init(fixtureSettings: CS01Settings, fixtureSession: CS01Session) {
        _settings = State(initialValue: fixtureSettings)
        _session = StateObject(wrappedValue: fixtureSession)
        isFixture = true
    }
    #endif
    @State private var editing = false
    @State private var creatingAggregate = false
    @State private var deletingSource: CS01SourceDescriptor?
    @State private var confirmDelete = false
    @State private var showCatalog = false
    @State private var openingSource = false
    @State private var error: String?
    private var configured: Bool {
        guard let settings else { return false }
        return !settings.subscriptionURL.isEmpty || !(settings.pastedSubscription ?? "").isEmpty
    }
    private func sourceCount(_ store: CS01Store?) -> Int? {
        guard let store else { return nil }
        let current = store.records.filter { $0.missingSince == nil }.compactMap(\.lastSnapshot)
        guard store.lastSuccessfulUpdate != nil || !current.isEmpty else { return nil }
        return CS01CatalogSummary(rows: current).total
    }
    private func sourceRow(_ name: String, count: Int?) -> some View {
        HStack(spacing: 10) {
            Text(name)
                .foregroundStyle(.primary)
            Spacer()
            if let count {
                Text(count.formatted())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(count) уникальных подключений")
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
    var body: some View {
        List {
            if let settings {
                Section("Подписки") {
                    if configured || !session.store.records.isEmpty {
                        Button {
                            openSource(settings.active)
                        } label: {
                            sourceRow(session.store.name, count: session.ready ? CS01CatalogSummary(rows: session.rows).total : sourceCount(session.store))
                        }
                        .buttonStyle(.plain)
                        .disabled(session.busy || openingSource)
                        .accessibilityIdentifier("cs01.source.active")
                    } else {
                        Button("Настроить источник") { editing = true }
                            .disabled(session.busy || openingSource)
                    }
                    ForEach(settings.otherSources) { other in
                        Button {
                            openSource(other)
                        } label: {
                            let saved = try? CS01Store.load(other.id.uuidString)
                            sourceRow(saved?.name ?? "Подписка", count: sourceCount(saved))
                        }
                        .buttonStyle(.plain)
                        .disabled(session.busy || openingSource)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                requestDeletion(other)
                            } label: { Label("Удалить подписку", systemImage: "trash") }
                            .disabled(session.busy || openingSource)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                requestDeletion(other)
                            } label: { Label("Удалить подписку", systemImage: "trash") }
                            .disabled(session.busy || openingSource)
                        }
                    }
                    if configured || !session.store.records.isEmpty {
                        Button {
                            var next = settings
                            next.newSource()
                            guard save(next) else { return }
                            Task { await reload(refresh: false); editing = true }
                        } label: {
                            Label("Добавить подписку", systemImage: "plus")
                        }
                        .disabled(session.busy || openingSource)
                    }
                    if ([settings.active] + settings.otherSources).filter({ $0.aggregateSources == nil && (!$0.url.isEmpty || !$0.pasted.isEmpty) }).count >= 2 {
                        Button { creatingAggregate = true } label: { Label("Объединить подписки", systemImage: "square.stack.3d.up") }
                            .disabled(session.busy || openingSource)
                    }
                    if openingSource { ProgressView("Открываем подписку…") }
                    if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
                }
                Section("Конфигурация") {
                    NavigationLink { StudioEffectiveSourceView(session:session) } label: { Label("Все настройки конфигурации",systemImage:"slider.horizontal.3") }
                        .disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { StudioEffectiveSourceView(session:session,focus:["route","rule_set"]) } label: { Label("Наборы правил",systemImage:"list.bullet.rectangle") }
                        .disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { StudioEffectiveSourceView(session:session,focus:["route","rules"]) } label: { Label("Маршрутизация",systemImage:"arrow.triangle.branch") }
                        .disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { StudioEffectiveSourceView(session:session,focus:["dns","servers"]) } label: { Label("DNS-серверы",systemImage:"network") }
                        .disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { StudioEffectiveSourceView(session:session,focus:["dns","rules"]) } label: { Label("DNS-правила",systemImage:"globe") }
                        .disabled(!session.ready || session.busy || openingSource)
                }
                Section("Исходные политики генератора") {
                    Text("Дополнительные политики и шаблоны прежних версий. Они сохраняются при миграции; для редактирования фактических значений используйте конфигурацию выше.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Дополнительные политики") {
                    NavigationLink {
                        CS2ServicePoliciesView(session: session)
                    } label: {
                        HStack {
                            Label("Дополнительная маршрутизация", systemImage: "arrow.triangle.branch")
                            Spacer()
                            Text("\(session.store.services?.count ?? 0)").foregroundStyle(.secondary)
                        }
                    }.disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { CS2AddressGroupsView(session: session) } label: { Label("Профили трафика источника", systemImage: "list.bullet.rectangle") }
                        .disabled(!session.ready || session.busy || openingSource)
                }
                Section {
                    ForEach(CS2TopologyPage.allCases) { page in
                        NavigationLink {
                            CS2TopologyView(session: session, page: page)
                        } label: {
                            HStack {
                                Label(page.title, systemImage: page.icon)
                                Spacer()
                                Text("\(page.count(session.store.topology ?? CS2Topology()))").foregroundStyle(.secondary)
                            }
                        }.disabled(!session.ready || session.busy || openingSource)
                    }
                }
                Section {
                    NavigationLink { CS2ResourcesView(session: session, page: .dns) } label: { Label("Дополнительные DNS", systemImage: "network") }
                        .disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { CS2ResourcesView(session: session, page: .rules) } label: { Label("Дополнительные наборы", systemImage: "list.bullet") }
                        .disabled(!session.ready || session.busy || openingSource)
                    NavigationLink { CS2ResourcesView(session: session, page: .defaults) } label: { Label("Дополнительные значения по умолчанию", systemImage: "arrow.turn.down.right") }
                        .disabled(!session.ready || session.busy || openingSource)
                }
                Section {
                    NavigationLink { CS2TemplatesView(session: session) } label: { Label("Шаблоны", systemImage: "square.stack") }
                }
                Section("Генератор") {
                    NavigationLink { LocalGeneratorView(page: .settings) } label: { Label("Параметры генератора", systemImage: "slider.horizontal.3") }
                    NavigationLink { LocalGeneratorView(page: .generation) } label: { Label("Формирование конфигурации", systemImage: "doc.badge.plus") }.disabled(!session.ready || openingSource)
                    NavigationLink { StudioTechnicalConfigView() } label: { Label("Технический просмотр JSON", systemImage: "curlybraces") }
                }
            } else {
                if let error { Text(error).foregroundStyle(.secondary) } else { ProgressView() }
            }
        }
        .navigationTitle("Config Studio")
        .navigationBarTitleDisplayMode(.inline)
        .background {
            NavigationLink(isActive: $showCatalog) {
                if let settings {
                    CS01CatalogView(
                        session: session, onChange: {},
                        onRefresh: { await reload(refresh: true) },
                        onEdit: { if settings.aggregateSources == nil { editing = true } else { creatingAggregate = true } },
                        variables: settings.variables,
                        onDelete: {
                            if deleteSource(settings.sourceID) { showCatalog = false }
                        }
                    )
                }
            } label: { EmptyView() }.hidden().frame(width: 0, height: 0).accessibilityHidden(true)
        }
        .task { await restore() }
        .onAppear { Task { await restore() } }
        .sheet(isPresented: $editing) {
            if let settings {
                NavigationView {
                    CS01SourceEditor(settings: settings, name: session.store.name) { draft, name in
                        guard save(draft) else { return }
                        editing = false
                        Task { await reload(refresh: true); session.setName(name) }
                    }
                }.navigationViewStyle(.stack)
            }
        }
        .sheet(isPresented: $creatingAggregate) {
            if let settings {
                NavigationView {
                    CS2AggregateEditor(settings:settings) { name, ids in
                        creatingAggregate = false
                        openingSource = true
                        Task {
                            defer { openingSource = false }
                            do {
                                var next = settings
                                let raw = try await LocalGeneratorEngine().aggregateInput(ids,settings:settings,variables:settings.variables,query:settings.query,fresh:true)
                                let id = settings.aggregateSources == nil ? UUID() : settings.sourceID
                                let descriptor = CS01SourceDescriptor(id:id,url:"",pasted:raw,fetch:[:],aggregateSources:ids)
                                if id == settings.sourceID { next.pastedSubscription = raw; next.aggregateSources = ids }
                                else { next.select(descriptor) }
                                guard save(next) else { return }
                                await reload(refresh:true, preparedAggregate:raw)
                                if session.ready { session.setName(name); showCatalog = true }
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }.navigationViewStyle(.stack)
            }
        }
        .alert("Удалить подписку?", isPresented: $confirmDelete, presenting: deletingSource) { source in
            Button("Удалить", role: .destructive) { deleteSource(source.id) }
            Button("Отмена", role: .cancel) { deletingSource = nil }
        } message: { source in
            Text("«\((try? CS01Store.load(source.id.uuidString).name) ?? "Подписка")»: локальные настройки, архив и сохранённая копия подписки будут удалены. Созданные VPN-профили останутся.")
        }
    }
    private func openSource(_ source: CS01SourceDescriptor) {
        guard !session.busy, !openingSource, var next = settings else { return }
        if next.sourceID == source.id && session.sourceID == source.id {
            showCatalog = true
            return
        }
        next.select(source)
        guard save(next) else { return }
        openingSource = true
        Task {
            defer { openingSource = false }
            await reload(refresh: false)
            if session.sourceID == source.id {
                showCatalog = true
            } else {
                error = "Не удалось открыть выбранную подписку."
            }
        }
    }
    private func requestDeletion(_ source: CS01SourceDescriptor) {
        guard !session.busy, !openingSource else { return }
        deletingSource = source
        confirmDelete = true
    }
    @discardableResult private func deleteSource(_ id: UUID) -> Bool {
        deletingSource = nil
        guard !session.busy, !openingSource, var next = settings else { return false }
        let wasActive = next.sourceID == id
        guard let removed = next.removeSource(id) else { error = "Источник используется в объединённой подписке. Сначала исключите его из объединения."; return false }
        do {
            try next.save()
            settings = next
            error = nil
        } catch {
            self.error = "Не удалось удалить подписку. Настройки не изменены."
            return false
        }
        do { try next.purgeRemovedSource(removed) }
        catch { self.error = "Подписка удалена из списка, но не удалось очистить часть локальных данных." }
        if wasActive {
            session.clearDeletedSource()
            Task { await reload(refresh: false) }
        }
        return true
    }
    private func restore() async {
        guard !isFixture, !session.busy, !openingSource, !showCatalog else { return }
        do { settings = try CS01Settings.load(); await reload(refresh: false) }
        catch { self.error = "Не удалось прочитать сохранённые настройки." }
    }
    @discardableResult private func save(_ next: CS01Settings) -> Bool {
        do { try next.save(); settings = next; error = nil; return true }
        catch { self.error = "Не удалось сохранить настройки источника."; return false }
    }
    private func reload(refresh: Bool, preparedAggregate: String? = nil) async {
        guard var settings else { return }
        if let members = settings.aggregateSources, refresh {
            do {
                let raw: String
                if let preparedAggregate { raw = preparedAggregate }
                else { raw = try await LocalGeneratorEngine().aggregateInput(members,settings:settings,variables:settings.variables,query:settings.query,fresh:true) }
                settings.pastedSubscription = raw
                guard save(settings) else { return }
            } catch { self.error = error.localizedDescription; return }
        }
        await session.load(sourceID: settings.sourceID, url: settings.subscriptionURL, pasted: settings.pastedSubscription ?? "", variables: settings.variables, query: settings.query, refresh: refresh)
    }
}


@MainActor
private struct CS2AggregateEditor: View {
    let settings: CS01Settings
    let onSave: (String,[UUID])->Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Объединённая подписка"
    @State private var selected: [UUID] = []
    private var sources: [CS01SourceDescriptor] { ([settings.active]+settings.otherSources).filter{ $0.aggregateSources == nil && (!$0.url.isEmpty || !$0.pasted.isEmpty) } }
    var body: some View {
        Form {
            Section("Название") { TextField("Название",text:$name) }
            Section("Источники по порядку") {
                ForEach(sources) { source in
                    let title = (try? CS01Store.load(source.id.uuidString).name) ?? "Подписка"
                    Toggle(title,isOn:Binding(get:{ selected.contains(source.id) },set:{ value in
                        if value { if !selected.contains(source.id) && selected.count < 8 { selected.append(source.id) } }
                        else { selected.removeAll{ $0 == source.id } }
                    }))
                }
            }
            Section("Порядок") {
                ForEach(selected,id:\.self) { id in Text((try? CS01Store.load(id.uuidString).name) ?? "Подписка") }.onMove{ selected.move(fromOffsets:$0,toOffset:$1) }
            }
        }.navigationTitle("Объединение")
        .toolbar {
            ToolbarItem(placement:.cancellationAction){ Button("Отмена"){dismiss()} }
            ToolbarItem(placement:.confirmationAction){ Button("Сохранить"){onSave(name.trimmingCharacters(in:.whitespacesAndNewlines),selected)}.disabled(!(2...8).contains(selected.count)||name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty) }
            ToolbarItem(placement:.primaryAction){ EditButton() }
        }.onAppear{
            selected = settings.aggregateSources ?? []
            if settings.aggregateSources != nil { name = (try? CS01Store.load(settings.sourceID.uuidString).name) ?? name }
        }
    }
}

@MainActor
private struct CS01SourceEditor: View {
    @State var settings: CS01Settings
    @State var name: String
    let onSave: (CS01Settings, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showURL = false
    var body: some View {
        Form {
            Section("Источник") {
                TextField("Название", text: $name)
                HStack {
                    if showURL { TextField("HTTPS URL", text: $settings.subscriptionURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    else { SecureField("HTTPS URL", text: $settings.subscriptionURL).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    Button { showURL.toggle() } label: { Image(systemName: showURL ? "eye.slash" : "eye") }.buttonStyle(.borderless)
                }
                DisclosureGroup("Вставленный текст вместо URL") {
                    TextEditor(text: Binding(get: { settings.pastedSubscription ?? "" }, set: { settings.pastedSubscription = $0 })).frame(minHeight: 80)
                        .font(.system(.footnote, design: .monospaced))
                }
            }
            Section("Получение") {
                Picker("Формат запроса", selection: field("SUBSCRIPTION_CLIENT", default: "happ")) {
                    Text("Happ → sing-box-LX").tag("happ"); Text("sing-box-LX").tag("legacy")
                }
                TextField("User-Agent", text: field("SUBSCRIPTION_HAPP_USER_AGENT"))
                TextField("Locale", text: field("SUBSCRIPTION_HAPP_LOCALE"))
                SecureField("HWID", text: field("SUBSCRIPTION_HAPP_HWID"))
                TextField("Версия ОС", text: field("SUBSCRIPTION_HAPP_OS_VERSION"))
                TextField("Модель устройства", text: field("SUBSCRIPTION_HAPP_DEVICE_MODEL"))
            }
            Section {
                LabeledContentBackport("Source ID", value: settings.sourceID.uuidString)
                Text("Изменение параметров не меняет идентификатор и политику источника. Для независимого списка создайте новый источник.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Настройки источника")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Обновить") { onSave(settings, name) } }
        }
    }
    private func field(_ key: String, default fallback: String = "") -> Binding<String> {
        Binding(get: { settings.variables[key] ?? fallback }, set: { settings.variables[key] = $0 })
    }
}

// Works on the iOS 15 deployment target without LabeledContent.
private struct LabeledContentBackport: View {
    let title: String
    let value: String
    init(_ title: String, value: String) { self.title = title; self.value = value }
    var body: some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }.font(.footnote)
    }
}

private struct CS01Counts: View {
    let summary: CS01CatalogSummary
    let onFilter: (String) -> Void
    var body: some View {
        HStack(spacing:8) {
            metric("Получено",summary.total,"resources")
            Spacer(minLength:0)
            metric("Разрешено",summary.allowed,"available")
            Spacer(minLength:0)
            metric("Частично",summary.partial,"partial")
            Spacer(minLength:0)
            metric("Исключено",summary.excluded,"excluded")
        }.padding(.vertical,5)
    }
    private func metric(_ label: String, _ value: Int, _ filter: String) -> some View {
        Button { onFilter(filter) } label: {
            VStack(alignment:.leading,spacing:4) {
                Text("\(value)").font(.title2.weight(.semibold)).monospacedDigit()
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
        }.buttonStyle(.plain).accessibilityLabel("\(label): \(value)")
    }
}

@MainActor
struct CS01CatalogView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @ObservedObject var session: CS01Session
    var initialFilter = "all"
    let onChange: () -> Void
    var onRefresh: (() async -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var variables: [String: String] = [:]
    var onDelete: (() -> Void)? = nil
    private enum CatalogAction: Hashable { case rules, classification, archive }
    @State private var action: CatalogAction?
    @State private var filter = "all"
    @State private var search = ""
    @AppStorage("cs01.catalog.grouping") private var grouping = "source"
    @AppStorage("cs01.catalog.collapsed") private var collapsed = ""
    @AppStorage("cs01.catalog.expanded") private var expanded = ""
    @State private var sortNewest = false
    @State private var showSourceDetails = false
    @State private var applicationTargets: [ApplicationTarget] = []
    @State private var applicationProfileID: Int64?
    @State private var applicationTargetsLoaded = false
    @State private var applicationLoading = false
    @State private var applicationError: String?
    @State private var applyingProfile = false
    private struct ApplicationTarget: Identifiable {
        let id: Int64
        let name: String
        let signature: String
        let previouslyApplied: Bool
        let needsApply: Bool
    }
    @State private var confirmReset = false
    @State private var confirmDelete = false
    @State private var auditExporting = false
    @State private var auditDocument = CS01AuditDocument()
    @State private var auditError: String?

    private var buckets: [(key: UUID, rows: [CS01Row])] {
        // Filter connections before grouping so counters and visible rows
        // use the same unit. A T-only resource is hidden only in the default
        // unfiltered list; it remains discoverable through search/status.
        let items = session.uniqueRows.filter { row in
            let state = session.connectionAvailability(row)
            let status = filter == "resources" || (filter == "all" && (!session.technicalOnly(row) || !search.isEmpty)) ||
                (filter == "available" && state.fullyAllowed) || (filter == "partial" && state.partial) ||
                (filter == "excluded" && state.excluded) || (filter == "unsupported" && !session.connectionSupported(row)) ||
                (filter == "unused" && !state.excluded && session.connectionSupported(row) && !session.connectionEligible(row))
            let searchable = session.occurrences(row).map { peer in
                let categories = CS01Category.system.filter { $0.matches(peer) }.map(\.title).joined(separator: " ")
                let classification = [categories, peer.isBase ? "Основные Base" : "", peer.profileTechnical == true ? "Technical T" : ""].joined(separator: " ")
                return [peer.userFacingName,peer.connectionName ?? "",peer.providerProfileName ?? "",peer.server,String(peer.port),peer.sni,peer.transport,peer.security,peer.protocolName,(peer.features ?? []).joined(separator:" "),(peer.labels ?? []).joined(separator:" "),classification].joined(separator:" ")
            }.joined(separator:" ")
            return status && (search.isEmpty || searchable.localizedCaseInsensitiveContains(search))
        }
        let matched = logicalGroups(items)
        return sortNewest ? matched.sorted { a,b in
            (a.rows.compactMap { session.store.logicalFirstSeen($0) }.min() ?? .distantPast) > (b.rows.compactMap { session.store.logicalFirstSeen($0) }.min() ?? .distantPast)
        } : matched
    }
    private var groups: [(String, [(key: UUID, rows: [CS01Row])])] {
        func key(_ row: CS01Row) -> String {
            switch grouping {
            case "protocol": return row.protocolName.uppercased()
            case "transport": return row.transport.uppercased()
            case "security": return row.security.uppercased()
            case "country": return row.country ?? "Не определено"
            case "category":
                let peers = session.occurrences(row)
                var tags = CS01Category.system.filter { category in peers.contains { $0.allowed && category.matches($0) && $0.profileTechnical != true } }.map(\.letter)
                if peers.contains(where: \.isBase) { tags.insert("Основные", at: 0) }
                tags += Array(Set(peers.flatMap { $0.labels ?? [] })).sorted()
                return tags.isEmpty ? "Без категории" : tags.joined(separator: " · ")
            default: return session.store.name
            }
        }
        var order: [String] = [], grouped: [String: [(key: UUID, rows: [CS01Row])]] = [:]
        for bucket in buckets {
            let values = Set(bucket.rows.map(key)).sorted()
            let k = values.joined(separator: " / ")
            if grouped[k] == nil { order.append(k) }
            grouped[k, default: []].append(bucket)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }
    private func ids(_ storage: String) -> Set<String> { Set(storage.split(separator: "|").map(String.init)) }
    private func sectionID(_ name: String) -> String { session.sourceID.uuidString + ":" + grouping + ":" + (grouping == "source" ? "source" : Data(name.utf8).base64EncodedString()) }
    private func sectionBinding(_ name: String) -> Binding<Bool> {
        let id = sectionID(name)
        return Binding(get: { !ids(collapsed).contains(id) }, set: { value in
            var set = ids(collapsed); if value { set.remove(id) } else { set.insert(id) }; collapsed = set.sorted().joined(separator: "|")
        })
    }
    private func nodeBinding(_ id: UUID) -> Binding<Bool> {
        let key = id.uuidString
        return Binding(get: { ids(expanded).contains(key) || !search.isEmpty }, set: { value in
            var set = ids(expanded); if value { set.insert(key) } else { set.remove(key) }; expanded = set.sorted().joined(separator: "|")
        })
    }
    var body: some View {
        List {
            if onRefresh != nil { sourceSummary }
            Section {
                Picker("Состав", selection: $filter) {
                    Text("Все узлы").tag("all"); Text("Все подключения (включая T)").tag("resources")
                    Text("Разрешённые").tag("available"); Text("Частично").tag("partial"); Text("Исключённые").tag("excluded")
                    Text("Не поддерживаются").tag("unsupported"); Text("Не используются").tag("unused")
                    Text("Технические записи (\(session.technicalProfiles.count))").tag("technical")
                }
                Picker("Группировка", selection: $grouping) {
                    Text("Источник").tag("source"); Text("Страна").tag("country"); Text("Категории").tag("category")
                    Text("Протокол").tag("protocol"); Text("Транспорт").tag("transport"); Text("Защита").tag("security")
                }
                Button { action = .classification } label: {
                    HStack {
                        Label("Правила классификации", systemImage: "slider.horizontal.3")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }.disabled(!session.ready || session.busy)
                .accessibilityIdentifier("cs01.classification.open")
            }
            if filter == "technical" {
                Section("Технические профили провайдера") {
                    ForEach(session.technicalProfiles.filter { profile in search.isEmpty || profile.title.localizedCaseInsensitiveContains(search) || session.rows.contains { profile.memberIDs.contains($0.id) && [ $0.name, $0.server, $0.sni ].joined(separator: " ").localizedCaseInsensitiveContains(search) } }) { profile in
                        DisclosureGroup {
                            Text(profile.purpose).font(.caption).foregroundStyle(.secondary)
                            ForEach(profile.memberIDs, id: \.self) { id in
                                if let row = session.rows.first(where: { $0.id == id }) { nodeLink(row, variant: false, occurrence: true) }
                            }
                        } label: {
                            HStack {
                                Text(profile.title).font(.subheadline)
                                Spacer()
                                Text("\(profile.memberIDs.count)").font(.caption).foregroundStyle(.secondary)
                                Text("T").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(5).background(Color.secondary.opacity(0.12), in: Circle())
                            }
                        }
                    }
                    if session.technicalProfiles.isEmpty { Text("Нет технических профилей").foregroundStyle(.secondary) }
                }
            } else {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Section {
                    if sectionBinding(group.0).wrappedValue {
                        ForEach(group.1, id: \.key) { bucket in
                            if bucket.rows.count > 1 {
                                DisclosureGroup(isExpanded: nodeBinding(bucket.key)) {
                                    NavigationLink {
                                        CS01LogicalView(session: session, logicalID: bucket.key, ids: bucket.rows.map(\.id), onChange: onChange)
                                    } label: { Label("Настройки логического узла", systemImage: "slider.horizontal.3").font(.caption) }
                                    ForEach(bucket.rows) { row in nodeLink(row, variant: true) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(bucket.rows.first(where: { $0.visibleFallbackRole == "primary" })?.logicalName ?? bucket.rows[0].logicalName).font(.subheadline.weight(.medium))
                                            Spacer()
                                            HStack(spacing: 6) {
                                                ForEach(CS01Category.system) { c in
                                                    if bucket.rows.contains(where: { row in session.occurrences(row).contains { c.matches($0) } }) {
                                                        CS01Badge(category: c)
                                                    } else { Color.clear.frame(width: 23, height: 23).accessibilityHidden(true) }
                                                }
                                                Color.clear.frame(width: 23, height: 23).accessibilityHidden(true)
                                            }
                                        }
                                        Text("×\(bucket.rows.count) · \(bucket.rows.filter { session.connectionAvailability($0).fullyAllowed }.count)/\(bucket.rows.count) полностью разрешено · " + (bucket.rows.contains { $0.logicalRelation == "provider" } ? "Fallback провайдера" : "Предполагаемая группа")).font(.caption).foregroundStyle(.secondary)
                                        if let row = bucket.rows.first, session.store.isNewLogical(row) {
                                            Text("Новый узел").font(.caption2).foregroundStyle(CS01Category.russia.color)
                                        }
                                    }
                                }
                            } else if let row = bucket.rows.first { nodeLink(row, variant: false) }
                        }
                    }
                } header: {
                    HStack {
                        Button { sectionBinding(group.0).wrappedValue.toggle() } label: {
                            HStack { Image(systemName: sectionBinding(group.0).wrappedValue ? "chevron.down" : "chevron.right"); Text(group.0); Text("\(group.1.flatMap(\.rows).filter { session.connectionAvailability($0).fullyAllowed }.count)/\(group.1.flatMap(\.rows).count)") }
                        }.buttonStyle(.plain)
                        Spacer()
                    }.textCase(nil)
                }
            }
            if buckets.isEmpty { Text("Нет совпадений").foregroundStyle(.secondary) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if onRefresh != nil && session.ready { applicationPanel }
        }
        .disabled(applyingProfile)
        .searchable(text: $search, prompt: "Название, сервер, порт, SNI, транспорт")
        .navigationTitle(onRefresh == nil ? "Узлы подписки" : session.store.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let onRefresh {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { Task { await onRefresh() } } label: {
                        if session.busy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(session.busy)
                    .accessibilityLabel("Обновить подписку")
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu { catalogActions } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Действия подписки")
            }
        }
        .background { actionLinks }
        .fileExporter(isPresented: $auditExporting, document: auditDocument, contentType: .zip, defaultFilename: "node-catalog-audit") { result in
            if case .failure(let error) = result { auditError = error.localizedDescription }
        }
        .alert("Экспорт базы узлов", isPresented: Binding(get: { auditError != nil }, set: { if !$0 { auditError = nil } })) {
            Button("OK") { auditError = nil }
        } message: { Text(auditError ?? "") }
        .onAppear { if filter == "all" { filter = initialFilter }; if grouping == "logical" || grouping == "flat" { grouping = "source" } }
        .task(id: applicationRevision) { await refreshApplicationTargets() }
        .confirmationDialog("Восстановить встроенную политику?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Восстановить", role: .destructive) {
                var candidate = session.store
                candidate.reset()
                Task { if await session.apply(candidate) { onChange() } }
            }
        }
        .alert("Удалить подписку?", isPresented: $confirmDelete) {
            Button("Удалить", role: .destructive) { onDelete?() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("«\(session.store.name)»: локальные настройки, архив и сохранённая копия подписки будут удалены. Созданные VPN-профили останутся.")
        }
    }

    private var applicationRevision: String {
        "\(session.sourceID.uuidString)|\(session.ready)|\(session.applicationInputRevision)"
    }

    private func refreshApplicationTargets() async {
        guard onRefresh != nil, session.ready, !applyingProfile else { return }
        let revision = applicationRevision
        applicationLoading = true
        defer { applicationLoading = false }
        do {
            let profiles = try await ProfileManager.list()
            let selected = await SharedPreferences.selectedProfileID.get()
            guard !Task.isCancelled, revision == applicationRevision else { return }
            var targets: [ApplicationTarget] = []
            for profile in profiles where LocalGeneratorView.isGeneratorOwnedProfile(profile) {
                guard let recipe = try? LocalGeneratorView.RefreshRecipe.load(for: profile),
                      recipe.sourceID == session.sourceID, recipe.query["platform"] != "windows" else { continue }
                let signature = try session.applicationSignature(for: recipe)
                targets.append(ApplicationTarget(id: profile.mustID, name: profile.name, signature: signature,
                                                 previouslyApplied: recipe.appliedSignature != nil, needsApply: recipe.needsApply(signature)))
            }
            applicationTargets = targets
            applicationTargetsLoaded = true
            applicationError = nil
            if !targets.contains(where: { $0.id == applicationProfileID }) {
                applicationProfileID = targets.first(where: { $0.id == selected })?.id
                    ?? (targets.count == 1 ? targets.first?.id : nil)
            }
        } catch {
            guard !Task.isCancelled else { return }
            applicationTargets = []
            applicationTargetsLoaded = false
            applicationError = error.localizedDescription
        }
    }

    @ViewBuilder private var applicationPanel: some View {
        let target = applicationTargets.first { $0.id == applicationProfileID }
        if applicationError != nil || applicationLoading ||
            (applicationTargetsLoaded && (applicationTargets.isEmpty || applicationTargets.contains(where: \.needsApply))) {
            VStack(alignment: .leading, spacing: 9) {
                if let applicationError {
                    Text(applicationError).font(.caption).foregroundStyle(.secondary)
                }
                if applicationLoading {
                    ProgressView("Проверяем профиль…").font(.caption)
                } else if applicationTargetsLoaded && applicationTargets.isEmpty {
                    Text("Нет локального профиля, привязанного к этой подписке.")
                        .font(.caption).foregroundStyle(.secondary)
                    NavigationLink { LocalGeneratorView(page: .generation) } label: {
                        Label("Создать / привязать профиль", systemImage: "plus.rectangle.on.folder")
                            .font(.subheadline)
                    }
                } else if !applicationTargets.isEmpty {
                    if applicationTargets.count > 1 {
                        Picker("Применить к профилю", selection: $applicationProfileID) {
                            Text("Выберите профиль").tag(Optional<Int64>.none)
                            ForEach(applicationTargets) { item in
                                Text(item.name).tag(Optional(item.id))
                            }
                        }
                    } else if let target {
                        Text(target.name).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    }
                    if let target, target.needsApply {
                        Label(target.previouslyApplied ? "Есть неприменённые изменения" : "Требуется проверить актуальность профиля",
                              systemImage: "exclamationmark.circle")
                            .font(.caption).foregroundStyle(.secondary)
                        Button {
                            Task {
                                applyingProfile = true
                                applicationError = nil
                                do {
                                    try await session.applyToProfile(target.id, expectedSignature: target.signature, environments: environments)
                                    applyingProfile = false
                                    await refreshApplicationTargets()
                                } catch {
                                    applyingProfile = false
                                    applicationError = error.localizedDescription
                                }
                            }
                        } label: {
                            HStack {
                                Spacer()
                                if applyingProfile { ProgressView() }
                                Text(applyingProfile ? "Применяем…" : "Применить изменения")
                                Spacer()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(session.busy || applyingProfile || environments.remoteServer != nil)
                        .accessibilityIdentifier("cs01.catalog.apply")
                    } else if target != nil {
                        Label("Изменения применены", systemImage: "checkmark.circle")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial)
        }
    }

    private var sourceSummary: some View {
        let summary = CS01CatalogSummary(rows: session.rows)
        return Section {
            DisclosureGroup(isExpanded: $showSourceDetails) {
                CS01Counts(summary: summary, onFilter: { filter = $0 })
                Text("\(session.profiles.count) профилей · \(summary.occurrences) вхождений · \(session.technicalProfiles.count) T")
                    .font(.caption).foregroundStyle(.secondary)
                if let diagnostics = session.store.identityDiagnostics, !diagnostics.isEmpty {
                    DisclosureGroup("Сопоставление: \(diagnostics.count) замечаний") {
                        ForEach(Array(diagnostics.enumerated()), id: \.offset) { _, message in
                            Text(message).font(.caption).foregroundStyle(.secondary)
                        }
                    }.font(.caption)
                }
                if let changes = session.changes {
                    Text("Новых \(changes.added) · изменённых \(changes.changed) · вернулись \(changes.returned) · исчезли \(changes.missing)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.ready ? "\(summary.allowed) из \(summary.total) разрешено" : "Каталог не загружен")
                        .font(.subheadline.weight(.medium))
                    if let date = session.store.lastSuccessfulUpdate {
                        Text("Обновлено: \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let message = session.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            if !session.ready, let onRefresh {
                Button("Загрузить каталог") { Task { await onRefresh() } }
                    .disabled(session.busy)
            }
        }
    }

    // Display filters stay in the list. These actions edit the source policy.
    @ViewBuilder private var catalogActions: some View {
        if let onRefresh {
            Button { Task { await onRefresh() } } label: {
                Label("Обновить подписку", systemImage: "arrow.clockwise")
            }.disabled(session.busy)
        }
        if let onEdit {
            Button(action: onEdit) { Label("Настройки источника", systemImage: "gearshape") }
                .disabled(session.busy)
        }
        Divider()
        Button { action = .rules } label: {
            Label("Фильтрация подписки", systemImage: "line.3.horizontal.decrease.circle")
        }.disabled(!session.ready || session.busy)
        Button { action = .classification } label: {
            Label("Правила классификации", systemImage: "tag")
        }.disabled(!session.ready || session.busy)
        Divider()
        Button { collapseAll(true) } label: { Label("Свернуть все", systemImage: "chevron.up") }
        Button { collapseAll(false) } label: { Label("Развернуть все", systemImage: "chevron.down") }
        Toggle("Сначала новые", isOn: $sortNewest)
        Button { action = .archive } label: {
            Label("Архив узлов (\(session.store.records.filter { $0.missingSince != nil }.count))", systemImage: "archivebox")
        }
        Button { exportNodeAudit() } label: {
            Label("Экспорт базы узлов", systemImage: "square.and.arrow.up")
        }.disabled(session.busy || !session.ready)
        if onDelete != nil {
            Divider()
            Button("Восстановить встроенную политику", role: .destructive) { confirmReset = true }
                .disabled(!session.ready || session.busy)
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Удалить подписку", systemImage: "trash")
            }.disabled(session.busy)
        }
    }

    private func exportNodeAudit() {
        do {
            let settings = try CS01Settings.load()
            let ids = Set(([settings.active] + settings.otherSources).map(\.id)).union([session.sourceID])
            let descriptors = [settings.active] + settings.otherSources
            let sources = try ids.sorted { $0.uuidString < $1.uuidString }.compactMap { id -> [String: Any]? in
                let store: CS01Store
                if id == session.sourceID { store = session.store }
                else {
                    guard CS01Store.exists(id.uuidString) else { return nil }
                    store = try CS01Store.load(id.uuidString)
                }
                var item = store.auditObject(sourceID: id)
                item["aggregateSources"] = (descriptors.first { $0.id == id }?.aggregateSources ?? []).map(\.uuidString)
                return item
            }
            let data = try JSONSerialization.data(withJSONObject: ["schema": 1, "exportedAt": Date().timeIntervalSince1970,
                "selectedSourceID": session.sourceID.uuidString, "sources": sources], options: [.sortedKeys])
            auditDocument = CS01AuditDocument(data: try CS01Store.auditZIP(data))
            auditExporting = true
        } catch { auditError = error.localizedDescription }
    }

    // A Menu button activates a link in the existing NavigationView.
    // Direct NavigationLinks inside a Menu can fail to push on older iOS.
    private var actionLinks: some View {
        VStack(spacing: 0) {
            NavigationLink(tag: CatalogAction.rules, selection: $action) {
                CS01RulesView(session: session, category: nil, variables: variables, onChange: onChange)
            } label: { EmptyView() }
            NavigationLink(tag: CatalogAction.classification, selection: $action) {
                CS01ClassificationView(session: session, variables: variables, onChange: onChange)
            } label: { EmptyView() }
            NavigationLink(tag: CatalogAction.archive, selection: $action) {
                CS01ArchiveView(session: session)
            } label: { EmptyView() }
        }.hidden().frame(width: 0, height: 0).accessibilityHidden(true)
    }

    private func collapseAll(_ value: Bool) {
        for group in groups { sectionBinding(group.0).wrappedValue = !value }
        var set = ids(expanded)
        for bucket in buckets { if value { set.remove(bucket.key.uuidString) } else { set.insert(bucket.key.uuidString) } }
        expanded = set.sorted().joined(separator: "|")
    }

    private func logicalGroups(_ items: [CS01Row]) -> [(key: UUID, rows: [CS01Row])] {
        var order: [UUID] = [], groups: [UUID: [CS01Row]] = [:]
        for row in items {
            guard let record = session.store.record(row) else { continue }
            let id = record.logicalID
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(row)
        }
        return order.map { id in
            let rows = groups[id] ?? []
            // Keep the provider's primary first and its spare variants under it.
            // Preserve original source order within each role.
            let sorted = rows.filter { $0.visibleFallbackRole == "primary" }
                + rows.filter { $0.visibleFallbackRole.isEmpty }
                + rows.filter { !$0.visibleFallbackRole.isEmpty && $0.visibleFallbackRole != "primary" }
            return (id, sorted)
        }
    }

    private func nodeLink(_ row: CS01Row, variant: Bool, occurrence: Bool = false) -> some View {
        let peers = occurrence ? [row] : session.occurrences(row)
        let labels = Array(Set(peers.flatMap { $0.labels ?? [] })).sorted()
        let role = row.visibleFallbackRole
        let variantName = [role.isEmpty ? nil : (role == "primary" ? "Основной" : "Резервный"),
                           row.security.uppercased(), row.transport.uppercased()].compactMap { $0 }.joined(separator: " · ")
        return NavigationLink {
            CS01NodeView(session: session, rowID: row.id, onChange: onChange, occurrenceOnly: occurrence)
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(variant ? variantName : (!occurrence && session.technicalOnly(row) ? "\(row.protocolName.uppercased()) · \(row.server)" : (occurrence ? row.userFacingName : row.connectionName ?? row.userFacingName)))
                        .font(.subheadline.weight(.medium))
                    Text(variant ? "\(row.server):\(row.port)" : "\(row.protocolName.uppercased()) · \(row.security.uppercased()) · \(row.transport.uppercased())")
                        .font(.caption).foregroundStyle(.secondary)
                    if variant {
                        let features = row.features ?? []
                        if !features.isEmpty { Text(features.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary) }
                        if !row.sni.isEmpty { Text("SNI: \(row.sni)").font(.caption2).foregroundStyle(.secondary) }
                    }
                    if !labels.isEmpty { Text(labels.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary) }
                    if !occurrence && session.technicalOnly(row) { Text("Только в T-профилях").font(.caption2).foregroundStyle(.secondary) }
                    if !occurrence && session.connectionAvailability(row).partial { Text(session.connectionAvailability(row).title).font(.caption2).foregroundStyle(.secondary) }
                    else if !row.allowed || !row.eligible || !row.technicallySupported { Text(row.statusText).font(.caption2).foregroundStyle(.secondary) }
                    else if let label = session.store.noveltyLabel(row, variant: variant, occurrence: occurrence) { Text(label).font(.caption2).foregroundStyle(CS01Category.russia.color) }
                }
                Spacer(minLength: 2)
                HStack(spacing: 6) {
                    ForEach(CS01Category.system) { c in
                        if peers.contains(where: { c.matches($0) }) {
                            CS01Badge(category: c, manual: peers.filter { c.matches($0) }.allSatisfy { peer in
                                c.manual(session.store.record(peer).map { session.store.effectiveManual($0) } ?? .init()) == true
                            })
                        } else { Color.clear.frame(width: 23, height: 23).accessibilityHidden(true) }
                    }
                    if occurrence ? row.profileTechnical == true : session.technicalOnly(row) {
                        Text("T").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .frame(width: 23, height: 23).background(Color.secondary.opacity(0.12), in: Circle())
                            .accessibilityLabel("Технический профиль")
                    } else { Color.clear.frame(width: 23, height: 23).accessibilityHidden(true) }
                }
            }.opacity((occurrence ? row.allowed : session.connectionAllowed(row)) ? 1 : 0.55)
        }
    }
}

// UI names are independent of stable executable outbound tags.
private enum CS01GeneratorPool: String, CaseIterable, Identifiable {
    case base, white, russia, gemini, claude
    var id: String { rawValue }
    var title: String {
        switch self {
        case .base: "Авто · Основные"
        case .white: "Авто · Белые"
        case .russia: "Авто · Россия"
        case .gemini: "Gemini"
        case .claude: "Claude"
        }
    }
    var defaults: String {
        switch self {
        case .base: "Разрешённые и совместимые основные выходы"
        case .white: "Разрешённые W при включённых белых списках"
        case .russia: "Разрешённый российский транспорт для цепочек и Gemini"
        case .gemini: "Совместимые G при включённом Gemini"
        case .claude: "Совместимые C при включённом Claude"
        }
    }
    var help: String {
        switch self {
        case .base: "Дополнительные условия допуска к основному пулу. Отбор также меняет список ручного выбора и выходы цепочки через Россию: они по контракту генератора используют этот же пул."
        case .white: "Дополнительные условия допуска к белому пулу и его ручному выбору. Не включают отключённый White и не переносят узлы из других категорий."
        case .russia: "Дополнительные условия допуска к российскому транспорту, включая ручной первый хоп и независимый мост Gemini. Не обходят запрет подключения."
        case .gemini: "Дополнительные условия допуска G-выходов в Gemini. Остальные пулы и ручной выбор Стратегии не меняются."
        case .claude: "Дополнительные условия допуска C-выходов в Claude (прямой, через Россию и через Стратегию). Остальные пулы и ручной выбор Стратегии не меняются."
        }
    }
}

@MainActor
struct CS01ClassificationView: View {
    @ObservedObject var session: CS01Session
    let variables: [String: String]
    let onChange: () -> Void
    @State private var newLabel = ""
    var body: some View {
        List {
            Section("Категории") {
                NavigationLink {
                    CS01RulesView(session: session, category: nil, variables: variables, onChange: onChange,
                                  scopeKey: "base", scopeTitle: "Основные",
                                  scopeHelp: "По умолчанию: разрешённые подключения без W, R и T. G совместима с Основными. Дополнительные условия уточняют эту категорию и допуск к основному пулу; не переносят узлы из W/R.")
                } label: {
                    HStack {
                        Image(systemName: "square.stack").foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Основные")
                            Text("Разрешённые без W, R и T").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(session.uniqueCount(where: { $0.isBase }))").foregroundStyle(.secondary)
                    }
                }
                ForEach(CS01Category.system) { c in
                    NavigationLink {
                        CS01RulesView(session: session, category: c, variables: variables, onChange: onChange)
                    } label: {
                        HStack {
                            CS01Badge(category: c)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.title)
                                Text((session.store.criteria[c.rawValue] ?? CS01Store.defaults(c.rawValue, variables: variables)).map(\.value).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Text("\(session.uniqueCount(where: { $0.allowed && $0.profileTechnical != true && c.matches($0) }))").foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink {
                    CS01RulesView(session: session, category: nil, variables: variables, onChange: onChange,
                                  scopeKey: "technical", scopeTitle: "Технические профили",
                                  scopeHelp: "Встроенное распознавание: служебные, информационные и автоматические профили провайдера по структуре подписки. Дополнительные условия по имени профиля отмечают или снимают T в каталоге. Это не включает и не отключает VPN-подключения.")
                } label: {
                    HStack {
                        Text("T").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        VStack(alignment: .leading) {
                            Text("Технические профили")
                            Text("Структура провайдера и правила имени").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(session.technicalProfiles.count)").foregroundStyle(.secondary)
                    }
                }
                NavigationLink {
                    CS01RulesView(session: session, category: .exclude, variables: variables, onChange: onChange)
                } label: { Label("Встроенные исключения", systemImage: "minus.circle") }
                NavigationLink {
                    CS01RulesView(session: session, category: nil, variables: variables, onChange: onChange)
                } label: { Label("Фильтрация подписки", systemImage: "line.3.horizontal.decrease.circle") }
            }
            Section("Группы генератора") {
                ForEach(CS01GeneratorPool.allCases) { pool in
                    NavigationLink {
                        CS01RulesView(session: session, category: nil, variables: variables, onChange: onChange,
                                      scopeKey: "pool:" + pool.rawValue, scopeTitle: pool.title, scopeHelp: pool.help + " По умолчанию: " + pool.defaults + ".")
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pool.title)
                                Text(pool.defaults).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(session.uniqueCount(where: { ($0.generatorPools ?? []).contains(pool.rawValue) }))")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Text("Состав рассчитывается для текущих параметров генератора. Откройте группу для предпросмотра точного графа. Сохранённые условия применяются к привязанному профилю кнопкой «Применить изменения».").font(.caption).foregroundStyle(.secondary)
            }
            Section("Пользовательские метки") {
                ForEach(session.store.criteria.keys.filter { $0.hasPrefix("label:") }.sorted(), id: \.self) { key in
                    let label = String(key.dropFirst(6))
                    NavigationLink {
                        CS01RulesView(session: session, category: nil, variables: variables, onChange: onChange, labelName: label)
                    } label: {
                        HStack { Label(label, systemImage: "tag"); Spacer(); Text("\(session.uniqueCount(where: { ($0.labels ?? []).contains(label) }))").foregroundStyle(.secondary) }
                    }
                }
                HStack {
                    TextField("Новая метка", text: $newLabel)
                    Button { let name = newLabel.trimmingCharacters(in: .whitespacesAndNewlines); var copy = session.store; copy.criteria["label:" + name] = []; Task { if await session.apply(copy) { newLabel = ""; onChange() } } } label: { Image(systemName: "plus.circle") }.buttonStyle(.borderless)
                        .disabled(newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || newLabel.count > 64 || session.busy || session.store.criteria["label:" + newLabel.trimmingCharacters(in: .whitespacesAndNewlines)] != nil)
                }
                Text("Метки не изменяют маршрутизацию или назначение W/R/G.").font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("Правила классификации").navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct CS01RulesView: View {
    @ObservedObject var session: CS01Session
    let category: CS01Category?
    let variables: [String: String]
    let onChange: () -> Void
    var labelName: String? = nil
    var scopeKey: String? = nil
    var scopeTitle: String? = nil
    var scopeHelp: String? = nil
    private var isPool: Bool { scopeKey?.hasPrefix("pool:") == true }
    private var isTechnicalScope: Bool { scopeKey == "technical" }
    private var editableActions: Bool { scopeKey != nil || (category == nil && labelName == nil) }
    @State private var draft: [CS01Rule] = []
    @State private var initialized = false
    @State private var previewRows: [CS01Row] = []
    @State private var error: String?
    @State private var checking = false
    @State private var saving = false

    private var selectedRows: [CS01Row] {
        let matching = previewRows.filter { row in
            if scopeKey == "base" { return row.isBase }
            if scopeKey == "technical" { return row.profileTechnical == true }
            if let scopeKey, isPool { return (row.generatorPools ?? []).contains(String(scopeKey.dropFirst(5))) }
            if let labelName { return (row.labels ?? []).contains(labelName) }
            if category == .exclude { return row.exclusionMatched ?? ["built_in_name","service_marker","exclude_filter"].contains(row.userReason ?? row.reason) }
            if let category { return category.matches(row) && row.profileTechnical != true }
            return !row.allowed
        }
        var seen = Set<String>()
        return (matching.filter { $0.allowed } + matching.filter { !$0.allowed }).filter { seen.insert($0.fingerprint).inserted }
    }
    private var previewCounts: some View {
        let fingerprints = Set(selectedRows.map(\.fingerprint))
        let scoped = category != nil || labelName != nil || scopeKey != nil ? previewRows.filter { fingerprints.contains($0.fingerprint) } : previewRows
        let summary = CS01CatalogSummary(rows:scoped)
        return HStack(spacing:8) {
            metric(category == .exclude ? "Совпало" : category != nil || labelName != nil || scopeKey != nil ? "Назначено" : "Получено",summary.total)
            Spacer(minLength:0)
            metric("Разрешено",summary.allowed)
            Spacer(minLength:0)
            metric("Частично",summary.partial)
            Spacer(minLength:0)
            metric("Исключено",summary.excluded)
        }.padding(.vertical,5)
    }
    private func metric(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)").font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
    private var candidate: CS01Store {
        var copy = session.store
        if let scopeKey { copy.criteria[scopeKey] = draft }
        else if let labelName { copy.criteria["label:" + labelName] = draft }
        else if let category { copy.criteria[category.rawValue] = draft }
        else { copy.filters = draft }
        return copy
    }
    var body: some View {
        List {
            if let scopeHelp {
                Section("Встроенная логика") { Text(scopeHelp).font(.subheadline) }
            }
            Section {
                ForEach($draft) { $rule in
                    VStack(alignment: .leading, spacing: 8) {
                        if editableActions {
                            Picker("Действие", selection: $rule.action) {
                                Text(isTechnicalScope ? "Отметить T" : "Включить").tag("include")
                                Text(isTechnicalScope ? "Снять T" : "Исключить").tag("exclude")
                            }
                        }
                        Group {
                            Picker("Параметр", selection: $rule.field) {
                                ForEach(isTechnicalScope ? [("profileName","Имя профиля")] : [("connectionName","Название подключения"),("profileName","Имя профиля"),("name","Тег вхождения (прежнее правило)"),("protocol","Протокол"),("transport","Транспорт"),("security","Защита"),("server","Сервер"),("sni","SNI"),("port","Порт")], id: \.0) { item in Text(item.1).tag(item.0) }
                            }.onChange(of: rule.field) { field in rule.match = field == "port" ? "range" : "contains" }
                        }
                        Picker("Совпадение", selection: $rule.match) {
                            Text("Содержит").tag("contains"); Text("Точно").tag("exact")
                            Text("Начинается с").tag("prefix"); Text("Заканчивается на").tag("suffix")
                            Text("Регулярное выражение").tag("regex")
                            if rule.field == "port" { Text("Диапазон портов").tag("range") }
                        }
                        TextField("Значение", text: $rule.value).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if category == .exclude {
                            Picker("Применять", selection: Binding(get: { rule.exclusionScope ?? "all" }, set: { rule.exclusionScope = $0 })) {
                                Text("Ко всем").tag("all")
                                Text("Кроме White").tag("nonWhite")
                                Text("Кроме R").tag("nonRussia")
                            }
                        }
                    }.padding(.vertical, 4)
                }.onDelete { draft.remove(atOffsets: $0) }
                Button { draft.append(CS01Rule(field: isTechnicalScope ? "profileName" : "connectionName", action: scopeKey == nil ? "exclude" : "include")) } label: { Label("Добавить условие", systemImage: "plus.circle") }
                if !draft.isEmpty { Button("Удалить все условия", role: .destructive) { draft.removeAll() } }
            } footer: {
                Text(scopeKey != nil ? (isTechnicalScope ? "Совпадение условия «Отметить T» присваивает T, «Снять T» имеет приоритет. Без условий действует встроенное распознавание." : "Без дополнительных условий допускаются все подходящие подключения. Условия включения объединяются через ИЛИ, исключение имеет приоритет. Не обходят общие запреты.") : category == .exclude ? "Все встроенные исключения можно изменить или удалить. Пустой список отключает эти правила. Ручные назначения и технические ограничения остаются в силе." : category == nil && labelName == nil ? "Включающие условия одного поля объединяются через ИЛИ, разные поля — через И. Исключение по любому условию убирает узел." : "Достаточно совпадения с одним критерием. Ручное назначение имеет приоритет.")
            }
            Section(isPool ? "Предпросмотр фактического состава" : "Предпросмотр") {
                if isPool { Text("Текущие параметры генератора; выключенная группа отсутствует.").font(.caption).foregroundStyle(.secondary) }
                if checking { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                previewCounts
                ForEach(selectedRows) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.userFacingName).font(.subheadline)
                        Text(CS01ConnectionAvailability(previewRows.filter { $0.fingerprint == row.fingerprint }).title + " · \(row.server):\(row.port)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button("Восстановить встроенные настройки") {
                    draft = category.map { CS01Store.defaults($0.rawValue, variables: variables) } ?? []
                    var copy = session.store
                    if let scopeKey { copy.criteria.removeValue(forKey: scopeKey) }
                    else if let labelName { copy.criteria["label:" + labelName] = [] }
                    else if let category { copy.criteria.removeValue(forKey: category.rawValue) } else { copy.filters = [] }
                    Task { if await session.apply(copy) { onChange() } }
                }.disabled(saving || session.busy)
            }
        }
        .navigationTitle(scopeTitle ?? labelName ?? category?.title ?? "Фильтрация")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сохранить") {
                    saving = true
                    let snapshot = candidate
                    Task {
                        if await session.apply(snapshot) { onChange() }
                        else { error = session.message }
                        saving = false
                    }
                }
                .font(.body.weight(.semibold))
                .disabled(checking || error != nil || saving || session.busy || !initialized || draft.contains { $0.value.trimmingCharacters(in: .whitespaces).isEmpty })
                .accessibilityIdentifier("cs01.rules.save")
            }
        }
        .onAppear {
            guard !initialized else { return }
            draft = scopeKey.map { session.store.criteria[$0] ?? [] } ?? labelName.map { session.store.criteria["label:" + $0] ?? [] } ?? (category.map { session.store.criteria[$0.rawValue] ?? CS01Store.defaults($0.rawValue, variables: variables) } ?? session.store.filters)
            previewRows = session.rows; initialized = true
        }
        .task(id: draft) {
            guard initialized else { return }
            checking = true
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                let rows = try await session.preview(candidate, inspectGraph: isPool)
                guard !Task.isCancelled else { return }
                previewRows = rows; error = nil; checking = false
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                checking = false
            }
        }
    }
}

@MainActor
struct CS01NodeView: View {
    @ObservedObject var session: CS01Session
    let rowID: String
    let onChange: () -> Void
    var occurrenceOnly = false
    @State private var clearLegacy = false
    @State private var manual = CS01Override()
    @State private var loaded = false
    @State private var detailLayer = "source"
    @State private var newLabel = ""
    @State private var pendingLabels: Set<String> = []
    private var labelNames: [String] {
        Set(session.store.criteria.keys.filter { $0.hasPrefix("label:") }.map { String($0.dropFirst(6)) }).union(pendingLabels).sorted()
    }

    private var row: CS01Row? { session.rows.first { $0.id == rowID } }
    private func passport(_ row: CS01Row) -> String {
        switch detailLayer { case "normalized": row.normalizedJSON; case "effective": row.effectiveJSON ?? "Нет результата генерации"; default: row.sourceJSON }
    }
    var body: some View {
        List {
            if let row {
                Section("Доступность") {
                    Picker("Использовать узел", selection: mode(\.enabled)) { Text("Авто").tag("auto"); Text("Да").tag("yes"); Text("Нет").tag("no") }
                        .pickerStyle(.segmented)
                    if let record = session.store.record(row), session.store.groupManual(record.logicalID).enabled == false {
                        Text("Логический узел отключён целиком.").font(.caption).foregroundStyle(.secondary)
                    }
                    if occurrenceOnly, session.store.connection(row)?.manual.enabled == false {
                        Text("Подключение отключено целиком.").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(occurrenceOnly ? "Настройка действует только на это вхождение. Запрет родительского объекта имеет приоритет." : "Настройка действует на все текущие и будущие однозначно сопоставленные вхождения. Запрет логического узла имеет приоритет.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Классификация") {
                    ForEach(CS01Category.system) { c in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { CS01Badge(category: c, manual: c.manual(manual) == true); Text(c.title) }
                            Picker(c.title, selection: categoryMode(c)) { Text("Авто").tag("auto"); Text("Да").tag("yes"); Text("Нет").tag("no") }
                                .pickerStyle(.segmented)
                            Text(c.automatic(row) ? "Автоматически: да" : "Автоматически: нет").font(.caption).foregroundStyle(.secondary)
                            if let record = session.store.record(row), let inherited = c.manual(session.store.groupManual(record.logicalID)) {
                                Text("Логический узел: " + (inherited ? "да" : "нет")).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if row.isBase { Text("Основные").font(.caption).foregroundStyle(.secondary) }
                    Button("Сбросить ручные назначения") { manual = CS01Override() }
                }
                Section("Пользовательские метки") {
                    ForEach(labelNames, id: \.self) { label in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(label).font(.subheadline.weight(.medium))
                            Picker(label, selection: labelMode(label)) {
                                Text("Авто").tag("auto"); Text("Да").tag("yes"); Text("Нет").tag("no")
                            }.pickerStyle(.segmented)
                            if !pendingLabels.contains(label) {
                                Text((row.labels ?? []).contains(label) ? "Сейчас назначена" : "Сейчас не назначена")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    HStack {
                        TextField("Новая метка", text: $newLabel)
                        Button {
                            let name = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty, name.utf16.count <= 64, labelNames.count < 64, !labelNames.contains(name) else { return }
                            pendingLabels.insert(name)
                            manual.labels.append(name)
                            newLabel = ""
                        } label: { Image(systemName: "plus.circle") }
                            .buttonStyle(.borderless)
                            .disabled(newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                      newLabel.utf16.count > 64 || labelNames.count >= 64 || labelNames.contains(newLabel.trimmingCharacters(in: .whitespacesAndNewlines)))
                    }
                }
                if !occurrenceOnly {
                    Section("Вхождения в профилях") {
                        ForEach(session.occurrences(row)) { occurrence in
                            let profile = session.profiles.first { $0.id == occurrence.profileID }
                            NavigationLink {
                                CS01NodeView(session:session,rowID:occurrence.id,onChange:onChange,occurrenceOnly:true)
                            } label: {
                                HStack {
                                    VStack(alignment:.leading) {
                                        Text(profile?.title ?? occurrence.providerProfileName ?? occurrence.userFacingName)
                                        Text("\(occurrence.sourceIdentifier) · \(occurrence.statusText)").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if profile?.technical == true { Text("T").font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        Text("Точечные назначения редактируются внутри конкретного вхождения; обычная карточка управляет всем подключением.").font(.caption).foregroundStyle(.secondary)
                    }
                } else if let record = session.store.record(row), record.legacyInherited != nil {
                    Section("Миграция политики") {
                        Text("Сохранено наследование прежней группы.").font(.caption).foregroundStyle(.secondary)
                        Toggle("Сбросить прежнее наследование",isOn:$clearLegacy)
                    }
                }
                Section {
                    Text(occurrenceOnly ? row.userFacingName : row.connectionName ?? row.userFacingName).font(.headline)
                    if occurrenceOnly { LabeledContentBackport("Исходный профиль",value:row.providerProfileName ?? row.userFacingName) }
                    LabeledContentBackport("Подключение", value: "\(row.security.uppercased()) · \(row.transport.uppercased())")
                    LabeledContentBackport("Сервер", value: "\(row.server):\(row.port)")
                    if let record = session.store.record(row) {
                        LabeledContentBackport("В подписке с", value: record.firstSeenAt.formatted(date: .abbreviated, time: .omitted))
                    }
                    LabeledContentBackport("В подписке", value: "Да")
                    LabeledContentBackport("Политика", value: occurrenceOnly ? (row.allowed ? "Разрешён" : CS01Row.describe(row.userReason ?? row.reason)) : session.connectionAvailability(row).title)
                    LabeledContentBackport("Поддержка парсером", value: row.technicallySupported ? "Поддерживается" : "Не поддерживается")
                    LabeledContentBackport("Текущий профиль", value: row.eligible ? "Пригоден" : CS01Row.describe(row.profileReason ?? row.reason))
                    LabeledContentBackport("В итоговом JSON", value: row.included.map { $0 ? "Да" : "Нет" } ?? "Не рассчитано")
                    LabeledContentBackport("Проверка ядром", value: row.included == true && session.coreValidated == true ? "Граф принят Libbox" : "Не подтверждена")
                    if let date = session.graphDate { LabeledContentBackport("JSON сформирован", value: date.formatted()) }
                }
                Section("Технический паспорт") {
                    LabeledContentBackport("Протокол", value: row.protocolName.uppercased())
                    LabeledContentBackport("SNI", value: row.sni.isEmpty ? "—" : row.sni)
                    LabeledContentBackport("Исходный ID", value: row.sourceIdentifier)
                    if !row.visibleFallbackRole.isEmpty {
                        LabeledContentBackport("Fallback", value: row.visibleFallbackRole == "primary" ? "Основной" : "Резервный")
                    }
                    Picker("Представление", selection: $detailLayer) { Text("Исходные").tag("source"); Text("Норм.").tag("normalized"); Text("Итоговые").tag("effective") }.pickerStyle(.segmented)
                    if detailLayer == "effective" {
                        Button("Рассчитать итоговый граф") { Task { await session.inspect() } }.disabled(session.busy)
                        if let error = CS01Session.friendlyGenerationError(session.generationError) { Text(error).font(.caption).foregroundStyle(.secondary) }
                    }
                    CS01TechnicalSections(json: passport(row))
                    NavigationLink {
                        ScrollView { Text(passport(row)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding() }
                            .navigationTitle("JSON · секреты скрыты")
                    } label: { Label("Полный JSON", systemImage: "curlybraces") }
                }
                if let record = session.store.record(row) {
                    Section("История") {
                        if let id = record.connectionID { LabeledContentBackport("Connection ID",value:id.uuidString) }
                        LabeledContentBackport("Occurrence ID", value: record.id.uuidString)
                        if let id = record.providerProfileID { LabeledContentBackport("ProviderProfile ID",value:id.uuidString) }
                        LabeledContentBackport("Logical Node ID", value: record.logicalID.uuidString)
                        LabeledContentBackport("Fingerprint", value: row.fingerprint)
                        LabeledContentBackport("Первое обнаружение", value: record.firstSeenAt.formatted())
                        LabeledContentBackport("Последнее обнаружение", value: record.lastSeenAt.formatted())
                        if let date = record.lastModifiedAt { LabeledContentBackport("Изменение параметров", value: date.formatted()) }
                        if let date = record.lastReappearedAt { LabeledContentBackport("Возвращение", value: date.formatted()) }
                    }
                }
                if let message = session.message {
                    Section { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle(occurrenceOnly ? "Вхождение" : "Подключение").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сохранить") {
                    guard let row else { return }
                    var copy = session.store
                    for label in pendingLabels where copy.criteria["label:" + label] == nil { copy.criteria["label:" + label] = [] }
                    if occurrenceOnly {
                        copy.setManual(manual,for:row)
                        if clearLegacy { copy.clearLegacyInheritance(for:row) }
                    } else { copy.setConnectionManual(manual,for:row) }
                    Task { if await session.apply(copy) { pendingLabels.removeAll(); onChange() } }
                }
                .font(.body.weight(.semibold))
                .disabled(session.busy || !loaded || row == nil)
                .accessibilityIdentifier("cs01.node.save")
            }
        }
        .onAppear {
            if !loaded, let row {
                manual = (occurrenceOnly ? session.store.record(row)?.manual : session.store.connection(row)?.manual) ?? .init()
                loaded = true
            }
        }
    }
    private func mode(_ key: WritableKeyPath<CS01Override, Bool?>) -> Binding<String> {
        Binding(get: { manual[keyPath: key].map { $0 ? "yes" : "no" } ?? "auto" }, set: { manual[keyPath: key] = $0 == "auto" ? nil : $0 == "yes" })
    }
    private func labelMode(_ label: String) -> Binding<String> {
        Binding(get: { manual.labels.contains(label) ? "yes" : (manual.excludedLabels ?? []).contains(label) ? "no" : "auto" }, set: { value in
            manual.labels.removeAll { $0 == label }
            var excluded = manual.excludedLabels ?? []; excluded.removeAll { $0 == label }
            if value == "yes" { manual.labels.append(label) } else if value == "no" { excluded.append(label) }
            manual.excludedLabels = excluded
        })
    }
    private func categoryMode(_ category: CS01Category) -> Binding<String> {
        Binding(get: { category.manual(manual).map { $0 ? "yes" : "no" } ?? "auto" }, set: { category.set($0 == "auto" ? nil : $0 == "yes", in: &manual) })
    }
}

private struct CS01TechnicalSections: View {
    let json: String
    private var sections: [(String, String)] {
        guard let decoded = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return [] }
        func pretty(_ value: Any) -> String {
            if let d = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]), let s = String(data: d, encoding: .utf8) { return s }
            return String(describing: value)
        }
        if let leaves = decoded as? [[String: Any]] { return leaves.enumerated().map { ("\($0.element["tag"] as? String ?? "Outbound") · \($0.offset + 1)", pretty($0.element)) } }
        guard let object = decoded as? [String: Any] else { return [] }
        let stream = object["streamSettings"] as? [String: Any] ?? [:]
        let groups: [(String, [String: Any])] = [
            ("Основные параметры", object.filter { ["type","protocol","tag","server","server_port","uuid","flow","encryption","settings","packet_encoding"].contains($0.key) }),
            ("TLS / REALITY", object.filter { $0.key == "tls" }.merging(stream.filter { ["security","tlsSettings","realitySettings"].contains($0.key) }) { _, r in r }),
            ("Транспорт / XMUX", object.filter { ["transport","multiplex"].contains($0.key) }.merging(stream.filter { ["network","wsSettings","grpcSettings","xhttpSettings","splithttpSettings","tcpSettings","sockopt"].contains($0.key) }) { _, r in r }),
            ("FinalMask / QUIC", object.filter { $0.key.lowercased().contains("finalmask") }.merging(stream.filter { $0.key.lowercased().contains("finalmask") || $0.key.lowercased().contains("quic") }) { _, r in r }),
            ("Fallback", object.filter { ["routing","fallback","fallbacks","balancers"].contains($0.key) }),
            ("Дополнительные параметры", object)
        ]
        return groups.filter { !$0.1.isEmpty }.map { ($0.0, pretty($0.1)) }
    }
    var body: some View {
        ForEach(sections, id: \.0) { section in
            DisclosureGroup(section.0) {
                Text(section.1).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
    }
}

@MainActor
private struct CS01LogicalView: View {
    @ObservedObject var session: CS01Session
    let logicalID: UUID
    let ids: [String]
    let onChange: () -> Void
    @State private var manual = CS01Override()
    @State private var loaded = false
    var body: some View {
        List {
            Section("Варианты") {
                ForEach(session.rows.filter { ids.contains($0.id) }) { row in
                    Text("\(row.security.uppercased()) · \(row.transport.uppercased()) · \(row.server):\(row.port)")
                }
            }
            Section("Применить ко всем вариантам") {
                Picker("Доступность", selection: Binding(get: { manual.enabled.map { $0 ? "yes" : "no" } ?? "auto" }, set: { manual.enabled = $0 == "auto" ? nil : $0 == "yes" })) {
                    Text("Авто").tag("auto"); Text("Да").tag("yes"); Text("Нет").tag("no")
                }.pickerStyle(.segmented)
                ForEach(CS01Category.system) { c in
                    Picker(c.title, selection: Binding(get: { c.manual(manual).map { $0 ? "yes" : "no" } ?? "auto" }, set: { c.set($0 == "auto" ? nil : $0 == "yes", in: &manual) })) {
                        Text("Авто").tag("auto"); Text("Да").tag("yes"); Text("Нет").tag("no")
                    }
                }
            }
        }.navigationTitle("Логический узел").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Сохранить") {
                        var copy = session.store
                        copy.setGroupManual(manual, for: logicalID)
                        Task { if await session.apply(copy) { onChange() } }
                    }
                    .font(.body.weight(.semibold))
                    .disabled(session.busy || !loaded)
                    .accessibilityIdentifier("cs01.logical.save")
                }
            }
            .onAppear { if !loaded { manual = session.store.groupManual(logicalID); loaded = true } }
    }
}

@MainActor
private struct CS01ArchiveView: View {
    @ObservedObject var session: CS01Session
    @State private var byteCount: Int?
    var body: some View {
        List {
            Section {
                LabeledContentBackport("Архивных записей", value: String(session.store.records.filter { $0.missingSince != nil }.count))
                LabeledContentBackport("Всего записей", value: String(session.store.records.count))
                LabeledContentBackport("Компактных записей", value: String(session.store.records.filter { $0.missingSince != nil && $0.archivedDetailsCompactedAt != nil }.count))
                Text("Подробные паспорта: до 90 дней или 20 МБ. Идентификаторы, даты и назначения сохраняются.").font(.caption).foregroundStyle(.secondary)
                if let byteCount { LabeledContentBackport("Размер базы", value: ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)) }
            }
            ForEach(session.store.records.filter { $0.missingSince != nil }) { record in
            NavigationLink {
                List {
                    LabeledContentBackport("Node ID", value: record.id.uuidString)
                    LabeledContentBackport("Первое обнаружение", value: record.firstSeenAt.formatted())
                    LabeledContentBackport("Последнее обнаружение", value: record.lastSeenAt.formatted())
                    if record.archivedDetailsCompactedAt != nil {
                        Text("Подробный паспорт компактирован. Идентичность и история сохранены.").foregroundStyle(.secondary)
                    } else if let snapshot = record.lastSnapshot {
                        Section("Исходные") { CS01TechnicalSections(json: snapshot.sourceJSON) }
                        Section("Нормализованные") { CS01TechnicalSections(json: snapshot.normalizedJSON) }
                        if let effective = snapshot.effectiveJSON { Section("Последние итоговые") { CS01TechnicalSections(json: effective) } }
                    }
                }.navigationTitle(record.name)
            } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.lastSnapshot?.userFacingName ?? record.name)
                Text("Первое обнаружение: \(record.firstSeenAt.formatted(date: .abbreviated, time: .omitted))").font(.caption)
                if let date = record.missingSince { Text("Исчез: \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption) }
                if !record.manual.isEmpty { Text("Ручные настройки сохранены").font(.caption) }
            }.foregroundStyle(.secondary)
            }
            }
        }.navigationTitle("Архив").navigationBarTitleDisplayMode(.inline)
        .task(id: session.sourceID) {
            if let url = try? LocalGeneratorEngine.privateStorageURL("cs01-\(session.sourceID.uuidString).json"),
               let values = try? url.resourceValues(forKeys: [.fileSizeKey]) { byteCount = values.fileSize }
        }
    }
}

// User policies use the same persisted UUID and generator path as refresh.
// This screen edits a draft, validates on save and offers a non-mutating cancel.
@MainActor
private struct CS2ServicePoliciesView: View {
    @ObservedObject var session: CS01Session
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [CS2ServicePolicy] = []
    @State private var selections: [CS2PresetSelection]? = nil
    @State private var googlePreset = CS2PresetSelection(id: "google-gemini")
    @State private var claudePreset = CS2PresetSelection(id: "anthropic-claude")
    @State private var presetEdited = false
    @State private var source: UUID?
    @State private var editing: CS2ServicePolicy?
    @State private var outbounds: [String] = []
    @State private var dns: [String] = []
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        List {
            Section("Встроенные политики") {
                Toggle("Google / Gemini", isOn: Binding(get: { googlePreset.enabled == true }, set: { googlePreset.enabled = $0; presetEdited = true }))
                if googlePreset.enabled == true {
                    Toggle("Отдельная DNS-схема", isOn: Binding(get: { googlePreset.dnsEnabled == true }, set: { googlePreset.dnsEnabled = $0; presetEdited = true }))
                }
                Toggle("Anthropic / Claude", isOn: Binding(get: { claudePreset.enabled == true }, set: { claudePreset.enabled = $0; presetEdited = true }))
            }.disabled(loading || saving)
            Section {
                ForEach($draft) { $policy in
                    HStack(spacing: 8) {
                        Button {
                            editing = policy
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(policy.title).foregroundStyle(.primary)
                                Text(policy.reject ? "Блокировать" : policy.outbound ?? (policy.dnsServers.isEmpty && policy.dnsSchemeId == nil ? "Без назначения" : "Только DNS"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        Toggle("Включено", isOn: $policy.enabled).labelsHidden()
                    }
                }.onDelete { draft.remove(atOffsets: $0) }
                 .onMove { draft.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    editing = CS2ServicePolicy()
                } label: { Label("Добавить политику", systemImage: "plus") }
                    .disabled(loading || saving)
            } header: { Text("Пользовательские правила") }
            if loading { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle("Маршрутизация")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Отменить") { dismiss() }.disabled(saving)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сохранить") {
                    guard let source else { return }
                    let snapshot = draft
                    var savedSelections = selections
                    if presetEdited {
                        var list = selections ?? []
                        list.removeAll { $0.id == googlePreset.id }
                        list.append(googlePreset)
                        list.removeAll { $0.id == claudePreset.id }
                        list.append(claudePreset)
                        savedSelections = list
                    }
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await session.saveServicePolicies(snapshot, selections: savedSelections, source: source); dismiss() }
                        catch { self.error = CS01Session.friendlyGenerationError(error.localizedDescription) ?? error.localizedDescription }
                    }
                }.disabled(loading || saving || session.busy || source == nil)
            }
            ToolbarItem(placement: .bottomBar) { EditButton().disabled(saving || loading) }
        }
        .navigationBarBackButtonHidden(saving)
        .disabled(saving)
        .task {
            guard source == nil else { return }
            source = session.sourceID
            draft = session.store.services ?? []
            selections = session.store.presetSelections
            googlePreset = session.googlePresetSelection
            claudePreset = session.claudePresetSelection
            defer { loading = false }
            do {
                let targets = try await session.servicePolicyTargets()
                outbounds = targets.outbounds
                dns = targets.dns
            } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $editing) { policy in
            NavigationView {
                CS2ServicePolicyEditor(policy: policy, outbounds: outbounds, dns: dns, addressGroups: session.store.addressGroups ?? [], topology: session.store.topology ?? CS2Topology(), resources: session.store.resources ?? CS2Resources()) { updated in
                    if let index = draft.firstIndex(where: { $0.id == updated.id }) { draft[index] = updated }
                    else { draft.append(updated) }
                }
            }.navigationViewStyle(.stack)
        }
    }
}

@MainActor
private struct CS2ServicePolicyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var policy: CS2ServicePolicy
    @State private var values: String
    @State private var routeAction: String
    let outbounds: [String]
    let dns: [String]
    let addressGroups: [CS2AddressGroup]
    let topology: CS2Topology
    let resources: CS2Resources
    let onSave: (CS2ServicePolicy) -> Void

    init(policy: CS2ServicePolicy, outbounds: [String], dns: [String], addressGroups: [CS2AddressGroup], topology: CS2Topology, resources: CS2Resources, onSave: @escaping (CS2ServicePolicy) -> Void) {
        _policy = State(initialValue: policy)
        _values = State(initialValue: policy.values.joined(separator: "\n"))
        _routeAction = State(initialValue: policy.reject ? "reject" : policy.outbound == nil ? "none" : "route")
        self.outbounds = outbounds
        self.dns = dns
        self.addressGroups = addressGroups
        self.topology = topology
        self.resources = resources
        self.onSave = onSave
    }
    private var parsedValues: [String] {
        values.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private var valid: Bool {
        !policy.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (policy.addressGroupId.map { id in addressGroups.contains { $0.id == id } } ?? (!parsedValues.isEmpty && parsedValues.count <= 256)) &&
        (routeAction != "route" || (policy.outbound.map { outbounds.contains($0) } ?? false)) &&
        (routeAction != "none" || !policy.dnsServers.isEmpty || policy.dnsSchemeId != nil) &&
        (policy.addressGroupId != nil || policy.conditionKind != "ip_cidr" || (policy.dnsServers.isEmpty && policy.dnsSchemeId == nil)) &&
        (policy.dnsSchemeId.map { id in resources.dnsSchemes.contains { $0.id == id } } ?? (policy.dnsServers.allSatisfy { dns.contains($0) } && Set(policy.dnsServers).count == policy.dnsServers.count))
    }
    private func targetTitle(_ tag: String) -> String {
        if let item = topology.strategies.first(where: { "cs2-strategy-" + $0.id.uuidString == tag }) { return item.title }
        if let item = topology.chains.first(where: { "cs2-chain-" + $0.id.uuidString == tag }) { return item.title }
        return tag
    }
    var body: some View {
        Form {
            Section {
                TextField("Название", text: $policy.title)
                Toggle("Включено", isOn: $policy.enabled)
            }
            Section("Условия") {
                Picker("Профиль трафика", selection: $policy.addressGroupId) {
                    Text("Свои условия").tag(nil as UUID?)
                    ForEach(addressGroups) { Text($0.title).tag(Optional($0.id)) }
                    if let id = policy.addressGroupId, !addressGroups.contains(where: { $0.id == id }) { Text("Профиль недоступен").tag(Optional(id)) }
                }
                if policy.addressGroupId == nil {
                Picker("Тип", selection: $policy.conditionKind) {
                    Text("Домен и поддомены").tag("domain_suffix")
                    Text("Точный домен").tag("domain")
                    Text("Часть домена").tag("domain_keyword")
                    Text("Регулярное выражение").tag("domain_regex")
                    Text("IP / CIDR").tag("ip_cidr")
                    Text("Набор правил").tag("rule_set")
                }
                TextEditor(text: $values).frame(minHeight: 80)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Picker("Режим", selection: $policy.mode) {
                    Text("Все обычные режимы").tag(nil as String?)
                    ForEach(["Rule", "G-Smart", "G-Direct", "G-Proxy", "G-Gemini"], id: \.self) { mode in Text(mode).tag(Optional(mode)) }
                }
            }
            Section("Маршрут") {
                Picker("Действие", selection: $routeAction) {
                    Text("Не менять").tag("none")
                    Text("Направить").tag("route")
                    Text("Блокировать").tag("reject")
                }
                if routeAction == "route" {
                    Picker("Назначение", selection: $policy.outbound) {
                        Text("Выбрать").tag(nil as String?)
                        if let target = policy.outbound, !outbounds.contains(target) { Text("Недоступно: " + target).tag(Optional(target)) }
                        ForEach(outbounds, id: \.self) { Text(targetTitle($0)).tag(Optional($0)) }
                    }
                }
            }
            Section("DNS") {
                Picker("Схема", selection: $policy.dnsSchemeId) {
                    Text("Свои серверы").tag(nil as UUID?)
                    ForEach(resources.dnsSchemes) { Text($0.title).tag(Optional($0.id)) }
                    if let id = policy.dnsSchemeId, !resources.dnsSchemes.contains(where: { $0.id == id }) { Text("Схема недоступна").tag(Optional(id)) }
                }
                if policy.dnsSchemeId == nil {
                ForEach(policy.dnsServers.indices, id: \.self) { index in
                    Picker(index == 0 ? "Основной" : "Резервный \(index)", selection: $policy.dnsServers[index]) {
                        if !dns.contains(policy.dnsServers[index]) { Text("Недоступно: " + policy.dnsServers[index]).tag(policy.dnsServers[index]) }
                        ForEach(dns, id: \.self) { tag in Text(resources.dnsServers.first(where: { $0.tag == tag })?.title ?? tag).tag(tag) }
                    }
                }.onDelete { policy.dnsServers.remove(atOffsets: $0) }
                if policy.dnsServers.count < 3, let next = dns.first(where: { !policy.dnsServers.contains($0) }) {
                    Button { policy.dnsServers.append(next) } label: { Label("Добавить DNS", systemImage: "plus") }
                }
                if !policy.dnsServers.isEmpty {
                    Button("Не менять DNS") { policy.dnsServers = [] }
                }
                }
            }
        }
        .navigationTitle("Политика")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") {
                    policy.values = parsedValues
                    policy.title = policy.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    policy.reject = routeAction == "reject"
                    if routeAction != "route" { policy.outbound = nil }
                    onSave(policy)
                    dismiss()
                }.disabled(!valid)
            }
        }
    }
}

private enum CS2TopologyPage: String, CaseIterable, Identifiable {
    case groups, strategies, chains
    var id: String { rawValue }
    var title: String {
        switch self { case .groups: "Группы"; case .strategies: "Стратегии"; case .chains: "Цепочки" }
    }
    var icon: String {
        switch self { case .groups: "folder"; case .strategies: "arrow.triangle.branch"; case .chains: "link" }
    }
    func count(_ topology: CS2Topology) -> Int {
        switch self { case .groups: topology.groups.count; case .strategies: topology.strategies.count; case .chains: topology.chains.count }
    }
}
private enum CS2TopologyEdit: Identifiable {
    case group(CS2Group), strategy(CS2Strategy), chain(CS2Chain)
    var id: UUID {
        switch self { case .group(let x): x.id; case .strategy(let x): x.id; case .chain(let x): x.id }
    }
}
private struct CS2ReferenceChoice: Identifiable {
    let ref: CS2Reference
    let title: String
    var id: String { ref.stableKey }
}

@MainActor
private struct CS2TopologyView: View {
    @ObservedObject var session: CS01Session
    let page: CS2TopologyPage
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CS2Topology()
    @State private var source: UUID?
    @State private var editing: CS2TopologyEdit?
    @State private var builtins: [String] = []
    @State private var dns: [String] = []
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?

    private var choices: [CS2ReferenceChoice] {
        let connections = (session.store.connections ?? []).filter { $0.missingSince == nil }.map {
            CS2ReferenceChoice(ref: .init(id: $0.id.uuidString, kind: "connection"), title: $0.canonicalName)
        }
        let logical = (session.store.logicalNodes ?? []).filter { $0.missingSince == nil }.map { node in
            let name = session.store.connections?.first(where: { $0.logicalID == node.id })?.canonicalName ?? "Логический узел"
            return CS2ReferenceChoice(ref: .init(id: node.id.uuidString, kind: "logical"), title: name + " · все варианты")
        }
        let groups = draft.groups.map { CS2ReferenceChoice(ref: .init(id: $0.id.uuidString, kind: "group"), title: $0.title) }
        let strategies = draft.strategies.map { CS2ReferenceChoice(ref: .init(id: $0.id.uuidString, kind: "strategy"), title: $0.title) }
        let chains = draft.chains.map { CS2ReferenceChoice(ref: .init(id: $0.id.uuidString, kind: "chain"), title: $0.title) }
        return connections + logical + groups + strategies + chains + builtins.map { CS2ReferenceChoice(ref: .init(id: $0, kind: "builtin"), title: $0) }
    }
    private func row(_ title: String, _ detail: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }.contentShape(Rectangle())
    }
    var body: some View {
        List {
            Section {
                switch page {
                case .groups:
                    ForEach(draft.groups) { item in
                        Button { editing = .group(item) } label: { row(item.title, "\(item.members.count) · \(item.filters.count)") }.buttonStyle(.plain)
                    }.onDelete { draft.groups.remove(atOffsets: $0) }.onMove { draft.groups.move(fromOffsets: $0, toOffset: $1) }
                    Button { editing = .group(CS2Group()) } label: { Label("Добавить группу", systemImage: "plus") }
                case .strategies:
                    ForEach(draft.strategies) { item in
                        Button { editing = .strategy(item) } label: { row(item.title, CS2ModePicker.title(item.mode)) }.buttonStyle(.plain)
                    }.onDelete { draft.strategies.remove(atOffsets: $0) }.onMove { draft.strategies.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        if let group = draft.groups.first { editing = .strategy(CS2Strategy(groupId: group.id)) }
                    } label: { Label("Добавить стратегию", systemImage: "plus") }.disabled(draft.groups.isEmpty)
                case .chains:
                    ForEach(draft.chains) { item in
                        Button { editing = .chain(item) } label: { row(item.title, "\(item.hops.count) хопа") }.buttonStyle(.plain)
                    }.onDelete { draft.chains.remove(atOffsets: $0) }.onMove { draft.chains.move(fromOffsets: $0, toOffset: $1) }
                    Button {
                        if let group = draft.groups.first { editing = .chain(CS2Chain(hops: [.init(groupId: group.id), .init(groupId: group.id)])) }
                    } label: { Label("Добавить цепочку", systemImage: "plus") }.disabled(draft.groups.isEmpty)
                }
            }.disabled(loading || saving)
            if loading { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("Отменить") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сохранить") {
                    guard let source else { return }
                    let snapshot = draft
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await session.saveTopology(snapshot, source: source); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(loading || saving || session.busy || source == nil)
            }
            ToolbarItem(placement: .bottomBar) { EditButton().disabled(loading || saving) }
        }
        .navigationBarBackButtonHidden(saving)
        .disabled(saving)
        .task {
            guard source == nil else { return }
            source = session.sourceID
            draft = session.store.topology ?? CS2Topology()
            defer { loading = false }
            do {
                let result = try await session.topologyTargets()
                builtins = result.builtins
                dns = result.dns
            } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $editing) { item in
            NavigationView {
                switch item {
                case .group(let group):
                    CS2GroupEditor(group: group, choices: choices.filter { $0.ref.kind != "group" || $0.ref.id != group.id.uuidString }) { updated in
                        if let i = draft.groups.firstIndex(where: { $0.id == updated.id }) { draft.groups[i] = updated }
                        else { draft.groups.append(updated) }
                    }
                case .strategy(let strategy):
                    CS2StrategyEditor(strategy: strategy, groups: draft.groups) { updated in
                        if let i = draft.strategies.firstIndex(where: { $0.id == updated.id }) { draft.strategies[i] = updated }
                        else { draft.strategies.append(updated) }
                    }
                case .chain(let chain):
                    CS2ChainEditor(chain: chain, groups: draft.groups, dns: dns) { updated in
                        if let i = draft.chains.firstIndex(where: { $0.id == updated.id }) { draft.chains[i] = updated }
                        else { draft.chains.append(updated) }
                    }
                }
            }.navigationViewStyle(.stack)
        }
    }
}

private struct CS2ModePicker: View {
    @Binding var mode: String
    static let values = ["manual", "hold", "fastest", "failover", "balancer", "roundRobin"]
    static func title(_ mode: String) -> String {
        switch mode {
        case "manual": "Ручной выбор"
        case "hold": "До отказа"
        case "fastest": "Быстрейший"
        case "failover": "По приоритету"
        case "balancer": "Балансировка"
        case "roundRobin": "Round-robin"
        default: mode
        }
    }
    var body: some View {
        Picker("Алгоритм", selection: $mode) {
            ForEach(Self.values, id: \.self) { value in Text(Self.title(value)).tag(value) }
        }
    }
}
private struct CS2GroupPicker: View {
    @Binding var id: UUID
    let groups: [CS2Group]
    var body: some View {
        Picker("Группа", selection: $id) {
            if !groups.contains(where: { $0.id == id }) { Text("Группа удалена").tag(id) }
            ForEach(groups) { Text($0.title).tag($0.id) }
        }
    }
}

@MainActor
private struct CS2GroupEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var group: CS2Group
    @State private var search = ""
    let choices: [CS2ReferenceChoice]
    let onSave: (CS2Group) -> Void
    init(group: CS2Group, choices: [CS2ReferenceChoice], onSave: @escaping (CS2Group) -> Void) {
        _group = State(initialValue: group); self.choices = choices; self.onSave = onSave
    }
    private var filtered: [CS2ReferenceChoice] {
        choices.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }.prefix(200).map { $0 }
    }
    private func title(_ ref: CS2Reference) -> String {
        choices.first(where: { $0.ref == ref })?.title ?? "Недоступно · " + ref.id
    }
    var body: some View {
        List {
            Section { TextField("Название", text: $group.title) }
            Section("Состав") {
                ForEach(group.members, id: \.stableKey) { ref in Text(title(ref)) }
                    .onDelete { group.members.remove(atOffsets: $0) }
                    .onMove { group.members.move(fromOffsets: $0, toOffset: $1) }
                TextField("Найти узел или группу", text: $search)
                ForEach(filtered.filter { choice in !group.members.contains(choice.ref) }) { choice in
                    Button {
                        group.members.append(choice.ref)
                    } label: {
                        HStack { Text(choice.title); Spacer(); Image(systemName: "plus.circle") }
                    }
                }
            }
            Section("Динамический состав") {
                Toggle("Все доступные узлы", isOn: $group.includeAll)
                Picker("Условия включения", selection: $group.matchAll) {
                    Text("Все (И)").tag(true)
                    Text("Любое (ИЛИ)").tag(false)
                }
                ForEach($group.filters) { $filter in
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Действие", selection: $filter.action) { Text("Включить").tag("include"); Text("Исключить").tag("exclude") }
                        Picker("Поле", selection: $filter.field) {
                            ForEach([("name","Название"),("country","Страна"),("labels","Метка"),("protocol","Протокол"),("transport","Транспорт"),("security","Защита"),("white","White"),("russia","Россия"),("gemini","Gemini"),("claude","Claude"),("catalogBase","Основные")], id: \.0) { Text($0.1).tag($0.0) }
                        }
                        Picker("Совпадение", selection: $filter.match) {
                            Text("Содержит").tag("contains"); Text("Точно").tag("exact"); Text("Начинается с").tag("prefix"); Text("Заканчивается на").tag("suffix")
                        }
                        TextField("Значение", text: $filter.value)
                    }
                }.onDelete { group.filters.remove(atOffsets: $0) }
                Button { group.filters.append(CS01Rule(action: "include")) } label: { Label("Добавить условие", systemImage: "plus") }
            }
        }
        .navigationTitle("Группа")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { onSave(group); dismiss() }
                    .disabled(group.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || group.filters.contains { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            }
            ToolbarItem(placement: .bottomBar) { EditButton() }
        }
    }
}

@MainActor
private struct CS2StrategyEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var strategy: CS2Strategy
    let groups: [CS2Group]
    let onSave: (CS2Strategy) -> Void
    init(strategy: CS2Strategy, groups: [CS2Group], onSave: @escaping (CS2Strategy) -> Void) {
        _strategy = State(initialValue: strategy); self.groups = groups; self.onSave = onSave
    }
    var body: some View {
        Form {
            Section {
                TextField("Название", text: $strategy.title)
                CS2GroupPicker(id: $strategy.groupId, groups: groups)
                CS2ModePicker(mode: $strategy.mode)
            }
            if strategy.mode != "manual" {
                Section("Проверка доступности") {
                    TextField("URL проверки", text: $strategy.probeURL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Stepper("Интервал: \(strategy.intervalSeconds) с", value: $strategy.intervalSeconds, in: 10...3600, step: 10)
                    Stepper("Idle timeout: \(strategy.idleSeconds) с", value: $strategy.idleSeconds, in: 10...7200, step: 10)
                    if strategy.mode == "fastest" { Stepper("Допуск: \(strategy.tolerance) мс", value: $strategy.tolerance, in: 0...1000, step: 25) }
                    if strategy.mode == "balancer" || strategy.mode == "roundRobin" {
                        Stepper("Размер пула: \(strategy.pool)", value: $strategy.pool, in: 1...32)
                        Stepper("Допуск пула: \(strategy.poolTolerance) мс", value: $strategy.poolTolerance, in: 0...1000, step: 25)
                    }
                }
            }
            Section {
                Picker("При смене узла", selection: $strategy.interrupt) {
                    Text("По умолчанию").tag(nil as Bool?)
                    Text("Сохранять соединения").tag(Optional(false))
                    Text("Прерывать соединения").tag(Optional(true))
                }
            }
        }
        .navigationTitle("Стратегия")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { onSave(strategy); dismiss() }
                    .disabled(strategy.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !groups.contains { $0.id == strategy.groupId } || (strategy.mode != "manual" && strategy.idleSeconds < strategy.intervalSeconds))
            }
        }
    }
}

@MainActor
private struct CS2ChainEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var chain: CS2Chain
    let groups: [CS2Group]
    let dns: [String]
    let onSave: (CS2Chain) -> Void
    init(chain: CS2Chain, groups: [CS2Group], dns: [String], onSave: @escaping (CS2Chain) -> Void) {
        _chain = State(initialValue: chain); self.groups = groups; self.dns = dns; self.onSave = onSave
    }
    var body: some View {
        List {
            Section { TextField("Название", text: $chain.title) }
            Section("Хопы от клиента к выходу") {
                ForEach($chain.hops) { $hop in
                    VStack(alignment: .leading, spacing: 6) {
                        CS2GroupPicker(id: $hop.groupId, groups: groups)
                        CS2ModePicker(mode: $hop.mode)
                        DisclosureGroup("Параметры хопа") {
                            Picker("Record fragmentation", selection: $hop.overrides.recordFragment) {
                                Text("Наследовать").tag(nil as Bool?); Text("Включить").tag(Optional(true)); Text("Выключить").tag(Optional(false))
                            }
                            Picker("Key share", selection: $hop.overrides.keyShare) {
                                Text("Наследовать").tag(nil as String?); Text("Hybrid").tag(Optional("hybrid")); Text("Classical").tag(Optional("classical"))
                            }
                            Picker("TCP concurrent", selection: $hop.overrides.tcpConcurrent) {
                                Text("Наследовать").tag(nil as Bool?); Text("Включить").tag(Optional(true)); Text("Выключить").tag(Optional(false))
                            }
                            Picker("Connect timeout", selection: $hop.overrides.connectTimeoutSeconds) {
                                Text("Наследовать").tag(nil as Int?); ForEach([2, 4, 6, 10, 15], id: \.self) { Text("\($0) с").tag(Optional($0)) }
                            }
                            Picker("DNS резолвер", selection: $hop.overrides.dnsResolver) {
                                Text("Наследовать").tag(nil as String?)
                                if let target = hop.overrides.dnsResolver, !dns.contains(target) { Text("Недоступно: " + target).tag(Optional(target)) }
                                ForEach(dns, id: \.self) { Text($0).tag(Optional($0)) }
                            }
                        }
                    }
                }.onDelete { chain.hops.remove(atOffsets: $0) }.onMove { chain.hops.move(fromOffsets: $0, toOffset: $1) }
                Button {
                    if let first = groups.first { chain.hops.append(CS2Hop(groupId: first.id)) }
                } label: { Label("Добавить хоп", systemImage: "plus") }.disabled(chain.hops.count >= 8 || groups.isEmpty)
            }
        }
        .navigationTitle("Цепочка")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { onSave(chain); dismiss() }
                    .disabled(chain.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chain.hops.count < 2 || chain.hops.contains { hop in !groups.contains { $0.id == hop.groupId } })
            }
            ToolbarItem(placement: .bottomBar) { EditButton() }
        }
    }
}

@MainActor
private struct CS2AddressGroupsView: View {
    @ObservedObject var session: CS01Session
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [CS2AddressGroup] = []
    @State private var source: UUID?
    @State private var editing: CS2AddressGroup?
    @State private var saving = false
    @State private var error: String?
    var body: some View {
        List {
            ForEach(groups) { group in
                Button { editing = group } label: {
                    HStack { Text(group.title).foregroundStyle(.primary); Spacer(); Text("\(group.conditions.count)").foregroundStyle(.secondary); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary) }
                }.buttonStyle(.plain)
            }.onDelete { groups.remove(atOffsets: $0) }
            Button { editing = CS2AddressGroup() } label: { Label("Добавить профиль трафика", systemImage: "plus") }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle("Профили трафика источника")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("Отменить") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сохранить") {
                    guard let source else { return }
                    let snapshot = groups
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await session.saveAddressGroups(snapshot, source: source); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(saving || source == nil || session.busy)
            }
        }
        .navigationBarBackButtonHidden(saving)
        .disabled(saving)
        .onAppear {
            guard source == nil else { return }
            source = session.sourceID
            groups = session.store.addressGroups ?? []
        }
        .sheet(item: $editing) { group in
            NavigationView {
                CS2AddressGroupEditor(group: group, others: groups.filter { $0.id != group.id }) { updated in
                    if let i = groups.firstIndex(where: { $0.id == updated.id }) { groups[i] = updated }
                    else { groups.append(updated) }
                }
            }.navigationViewStyle(.stack)
        }
    }
}
@MainActor
private struct CS2AddressGroupEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var group: CS2AddressGroup
    let others: [CS2AddressGroup]
    let onSave: (CS2AddressGroup) -> Void
    init(group: CS2AddressGroup, others: [CS2AddressGroup], onSave: @escaping (CS2AddressGroup) -> Void) {
        _group = State(initialValue: group); self.others = others; self.onSave = onSave
    }
    private var valid: Bool {
        !group.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !group.conditions.isEmpty &&
        group.conditions.allSatisfy { condition in
            condition.kind == "group" ? others.contains { $0.id == condition.groupId } :
            !condition.values.isEmpty && condition.values.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }
    var body: some View {
        List {
            Section {
                TextField("Название", text: $group.title)
                Picker("Совпадение", selection: $group.logic) { Text("Любое (ИЛИ)").tag("or"); Text("Все (И)").tag("and") }
            }
            Section("Условия") {
                ForEach($group.conditions) { $condition in
                    VStack(alignment: .leading, spacing: 6) {
                        Picker("Тип", selection: $condition.kind) {
                            ForEach([("domain_suffix","Домен и поддомены"),("domain","Точный домен"),("domain_keyword","Часть домена"),("domain_regex","Regex"),("ip_cidr","IP / CIDR"),("source_ip_cidr","IP источника"),("rule_set","Набор правил"),("port","Порт"),("port_range","Диапазон портов"),("protocol","Протокол"),("network","Сеть"),("group","Профиль трафика")], id: \.0) { Text($0.1).tag($0.0) }
                        }
                        if condition.kind == "group" {
                            Picker("Профиль трафика", selection: $condition.groupId) {
                                Text("Выбрать").tag(nil as UUID?)
                                ForEach(others) { Text($0.title).tag(Optional($0.id)) }
                            }
                        } else {
                            TextField("Значения через запятую", text: Binding(
                                get: { condition.values.joined(separator: ", ") },
                                set: { condition.values = $0.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
                            )).textInputAutocapitalization(.never).autocorrectionDisabled()
                        }
                        Toggle("НЕ", isOn: $condition.negated)
                    }
                }.onDelete { group.conditions.remove(atOffsets: $0) }.onMove { group.conditions.move(fromOffsets: $0, toOffset: $1) }
                Button { group.conditions.append(CS2AddressCondition()) } label: { Label("Добавить условие", systemImage: "plus") }
            }
        }
        .navigationTitle("Профиль трафика")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово") { onSave(group); dismiss() }.disabled(!valid) }
            ToolbarItem(placement: .bottomBar) { EditButton() }
        }
    }
}

private enum CS2ResourcePage {
    case dns, rules, defaults
    var title: String {
        switch self { case .dns: "DNS"; case .rules: "Наборы правил"; case .defaults: "По умолчанию" }
    }
}
private enum CS2ResourceEdit: Identifiable {
    case server(CS2DNSServer), scheme(CS2DNSScheme), ruleSet(CS2RuleSet)
    var id: UUID { switch self { case .server(let x): x.id; case .scheme(let x): x.id; case .ruleSet(let x): x.id } }
}
@MainActor
private struct CS2ResourcesView: View {
    @ObservedObject var session: CS01Session
    let page: CS2ResourcePage
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CS2Resources()
    @State private var source: UUID?
    @State private var editing: CS2ResourceEdit?
    @State private var outbounds: [String] = []
    @State private var builtinDNS: [String] = []
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    private var dns: [String] { Array(Set(builtinDNS + draft.dnsServers.map(\.tag))).sorted() }
    private func dnsTitle(_ tag: String) -> String { draft.dnsServers.first(where: { $0.tag == tag })?.title ?? tag }
    private func row(_ title: String, _ detail: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.primary)
            Spacer()
            Text(detail).font(.caption).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
    }
    var body: some View {
        List {
            switch page {
            case .dns:
                Section("Серверы и группы") {
                    ForEach(draft.dnsServers) { item in
                        Button { editing = .server(item) } label: { row(item.title, item.type) }.buttonStyle(.plain)
                    }.onDelete { draft.dnsServers.remove(atOffsets: $0) }
                    Button { editing = .server(CS2DNSServer()) } label: { Label("Добавить DNS", systemImage: "plus") }
                    DisclosureGroup("Встроенные серверы · \(builtinDNS.count)") {
                        ForEach(builtinDNS, id: \.self) { tag in Label(tag, systemImage: "lock").foregroundStyle(.secondary) }
                    }
                }
                Section("DNS-схемы") {
                    ForEach(draft.dnsSchemes) { item in
                        Button { editing = .scheme(item) } label: { row(item.title, "\(item.servers.count) ступени") }.buttonStyle(.plain)
                    }.onDelete { draft.dnsSchemes.remove(atOffsets: $0) }
                    Button { editing = .scheme(CS2DNSScheme()) } label: { Label("Добавить схему", systemImage: "plus") }
                }
            case .rules:
                Section("Удалённые списки") {
                    ForEach(draft.ruleSets) { item in
                        Button { editing = .ruleSet(item) } label: { row(item.title, item.format) }.buttonStyle(.plain)
                    }.onDelete { draft.ruleSets.remove(atOffsets: $0) }
                    Button { editing = .ruleSet(CS2RuleSet()) } label: { Label("Добавить набор", systemImage: "plus") }
                }
            case .defaults:
                Section {
                    Picker("Остальной трафик", selection: $draft.defaultRoute) {
                        Text("Встроенное назначение").tag(nil as String?)
                        if let target = draft.defaultRoute, !outbounds.contains(target) { Text("Недоступно: " + target).tag(Optional(target)) }
                        ForEach(outbounds, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("DNS", selection: $draft.defaultDnsSchemeId) {
                        Text("Встроенная схема").tag(nil as UUID?)
                        ForEach(draft.dnsSchemes) { Text($0.title).tag(Optional($0.id)) }
                    }
                }
            }
            if loading { ProgressView() }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("Отменить") { dismiss() }.disabled(saving) }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Сохранить") {
                    guard let source else { return }
                    let snapshot = draft
                    saving = true
                    Task {
                        defer { saving = false }
                        do { try await session.saveResources(snapshot, source: source); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(saving || loading || session.busy || source == nil)
            }
        }
        .navigationBarBackButtonHidden(saving)
        .disabled(saving || loading)
        .task {
            guard source == nil else { return }
            source = session.sourceID
            draft = session.store.resources ?? CS2Resources()
            defer { loading = false }
            do { let targets = try await session.resourceTargets(); outbounds = targets.outbounds; builtinDNS = targets.dns }
            catch { self.error = error.localizedDescription }
        }
        .sheet(item: $editing) { item in
            NavigationView {
                switch item {
                case .server(let server):
                    CS2DNSServerEditor(server: server, dns: dns.filter { $0 != server.tag }, outbounds: outbounds, titleForDNS: dnsTitle) { updated in
                        if let i = draft.dnsServers.firstIndex(where: { $0.id == updated.id }) { draft.dnsServers[i] = updated }
                        else { draft.dnsServers.append(updated) }
                    }
                case .scheme(let scheme):
                    CS2DNSSchemeEditor(scheme: scheme, dns: dns, titleForDNS: dnsTitle) { updated in
                        if let i = draft.dnsSchemes.firstIndex(where: { $0.id == updated.id }) { draft.dnsSchemes[i] = updated }
                        else { draft.dnsSchemes.append(updated) }
                    }
                case .ruleSet(let ruleSet):
                    CS2RuleSetEditor(ruleSet: ruleSet) { updated in
                        if let i = draft.ruleSets.firstIndex(where: { $0.id == updated.id }) { draft.ruleSets[i] = updated }
                        else { draft.ruleSets.append(updated) }
                    }
                }
            }.navigationViewStyle(.stack)
        }
    }
}
@MainActor
private struct CS2DNSServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var server: CS2DNSServer
    let dns: [String]
    let outbounds: [String]
    let titleForDNS: (String) -> String
    let onSave: (CS2DNSServer) -> Void
    init(server: CS2DNSServer, dns: [String], outbounds: [String], titleForDNS: @escaping (String) -> String, onSave: @escaping (CS2DNSServer) -> Void) {
        _server = State(initialValue: server); self.dns = dns; self.outbounds = outbounds; self.titleForDNS = titleForDNS; self.onSave = onSave
    }
    private func optional(_ value: Binding<String?>) -> Binding<String> { Binding(get: { value.wrappedValue ?? "" }, set: { value.wrappedValue = $0.isEmpty ? nil : $0 }) }
    private var valid: Bool {
        guard !server.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch server.type {
        case "group": return !server.members.isEmpty && Set(server.members).count == server.members.count
        case "local": return true
        case "fakeip": return server.inet4Range != nil || server.inet6Range != nil
        default: return !server.server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
    var body: some View {
        List {
            Section {
                TextField("Название", text: $server.title)
                Picker("Тип", selection: $server.type) {
                    ForEach([("udp","UDP"),("tcp","TCP"),("tls","DoT"),("https","DoH"),("quic","DoQ"),("h3","HTTP/3"),("group","Группа"),("local","Системный"),("fakeip","FakeIP")], id: \.0) { Text($0.1).tag($0.0) }
                }
            }
            if server.type == "group" {
                Section {
                    Picker("Алгоритм", selection: $server.mode) {
                        Text("Устойчивый").tag("stable"); Text("Быстрейший").tag("fastest"); Text("Параллельный").tag("parallel")
                    }
                    ForEach(server.members.indices, id: \.self) { i in
                        Picker("Сервер", selection: $server.members[i]) { ForEach(dns, id: \.self) { Text(titleForDNS($0)).tag($0) } }
                    }.onDelete { server.members.remove(atOffsets: $0) }
                    if let next = dns.first(where: { !server.members.contains($0) }) {
                        Button { server.members.append(next) } label: { Label("Добавить сервер", systemImage: "plus") }
                    }
                    Stepper("Запоминание ошибки: \(server.errorTTLSeconds) с", value: $server.errorTTLSeconds, in: 10...3600, step: 10)
                    if server.mode == "fastest" { Stepper("Запоминание победы: \(server.winTTLSeconds) с", value: $server.winTTLSeconds, in: 10...3600, step: 10) }
                } header: { Text("Группа") } footer: { Text("Не объединяйте корпоративные и публичные DNS в одной группе.") }
            } else if server.type == "fakeip" {
                Section("Диапазоны") {
                    TextField("IPv4 CIDR", text: optional($server.inet4Range))
                    TextField("IPv6 CIDR", text: optional($server.inet6Range))
                }
            } else if server.type != "local" {
                Section("Подключение") {
                    TextField("IP или имя сервера", text: $server.server).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Порт (авто)", text: Binding(get: { server.port.map { String($0) } ?? "" }, set: { server.port = Int($0) })).keyboardType(.numberPad)
                    if ["tls","https","quic","h3"].contains(server.type) { TextField("TLS server name", text: optional($server.serverName)).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    if ["https","h3"].contains(server.type) { TextField("/dns-query", text: optional($server.path)).textInputAutocapitalization(.never).autocorrectionDisabled() }
                    Picker("Подключаться через", selection: $server.detour) {
                        Text("Напрямую").tag(nil as String?)
                        ForEach(outbounds.filter { $0 != "direct" }, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("Резолвер имени сервера", selection: $server.resolver) {
                        Text("Не задан").tag(nil as String?)
                        ForEach(dns, id: \.self) { Text(titleForDNS($0)).tag(Optional($0)) }
                    }
                }
            }
        }
        .navigationTitle("DNS-сервер")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Готово") { onSave(server); dismiss() }.disabled(!valid) }
        }
    }
}
@MainActor
private struct CS2DNSSchemeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scheme: CS2DNSScheme
    let dns: [String]
    let titleForDNS: (String) -> String
    let onSave: (CS2DNSScheme) -> Void
    init(scheme: CS2DNSScheme, dns: [String], titleForDNS: @escaping (String) -> String, onSave: @escaping (CS2DNSScheme) -> Void) {
        _scheme = State(initialValue: scheme); self.dns = dns; self.titleForDNS = titleForDNS; self.onSave = onSave
    }
    var body: some View {
        List {
            Section { TextField("Название", text: $scheme.title) }
            Section("Порядок разрешения") {
                ForEach(scheme.servers.indices, id: \.self) { i in
                    Picker(i == 0 ? "Основной" : "Резервный \(i)", selection: $scheme.servers[i]) {
                        if !dns.contains(scheme.servers[i]) { Text("Недоступно").tag(scheme.servers[i]) }
                        ForEach(dns, id: \.self) { Text(titleForDNS($0)).tag($0) }
                    }
                }.onDelete { scheme.servers.remove(atOffsets: $0) }.onMove { scheme.servers.move(fromOffsets: $0, toOffset: $1) }
                if scheme.servers.count < 3, let next = dns.first(where: { !scheme.servers.contains($0) }) {
                    Button { scheme.servers.append(next) } label: { Label("Добавить ступень", systemImage: "plus") }
                }
            }
        }
        .navigationTitle("DNS-схема")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { onSave(scheme); dismiss() }.disabled(scheme.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || scheme.servers.isEmpty || Set(scheme.servers).count != scheme.servers.count)
            }
            ToolbarItem(placement: .bottomBar) { EditButton() }
        }
    }
}
@MainActor
private struct CS2RuleSetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ruleSet: CS2RuleSet
    let onSave: (CS2RuleSet) -> Void
    init(ruleSet: CS2RuleSet, onSave: @escaping (CS2RuleSet) -> Void) {
        _ruleSet = State(initialValue: ruleSet); self.onSave = onSave
    }
    var body: some View {
        Form {
            TextField("Название", text: $ruleSet.title)
            TextField("HTTPS URL", text: $ruleSet.url).textInputAutocapitalization(.never).autocorrectionDisabled()
            Picker("Формат", selection: $ruleSet.format) { Text("SRS").tag("binary"); Text("JSON").tag("source") }
            Picker("Обновление", selection: $ruleSet.updateSeconds) {
                ForEach([3600, 21600, 43200, 86400], id: \.self) { value in Text("\(value / 3600) ч").tag(value) }
            }
            HStack { Text("Тег"); Spacer(); Text(ruleSet.tag).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .navigationTitle("Набор правил")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Готово") { onSave(ruleSet); dismiss() }.disabled(ruleSet.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !ruleSet.url.hasPrefix("https://"))
            }
        }
    }
}

private struct CS01AuditDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.zip] }
    var data = Data()
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

private struct CS2TemplateDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data = Data()
    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, data.count <= 2_000_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

@MainActor
private struct CS2TemplatesView: View {
    @ObservedObject var session: CS01Session
    @State private var library = CS2TemplateLibrary()
    @State private var name = ""
    @State private var chosen: CS2Template?
    @State private var confirming = false
    @State private var importing = false
    @State private var exporting = false
    @State private var document = CS2TemplateDocument()
    @State private var error: String?
    @State private var applying = false
    @State private var exportName = "config-studio-template"
    @State private var remoteURLs = ""
    @State private var pendingImport: CS2RoutingImport?
    @State private var confirmingImport = false
    var body: some View {
        List {
            Section("Сохранить текущую конфигурацию") {
                TextField("Название шаблона", text: $name)
                Button("Сохранить в библиотеку") {
                    do {
                        let template = CS2Template(title: name.trimmingCharacters(in: .whitespacesAndNewlines), store: session.store)
                        var next = library
                        try next.upsert(template); try next.save(); library = next; name = ""
                    } catch { self.error = error.localizedDescription }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !session.ready || session.busy)
            }
            if let binding = session.store.templateBinding {
                Section("Шаблон выбранной подписки") {
                    Text(binding.title + " · редакция " + String(binding.revision))
                    ForEach(session.store.templateConflicts ?? [], id: \.self) { Text("Локальное изменение: " + $0).font(.caption).foregroundStyle(.orange) }
                    if let latest = library.templates.first(where: { $0.id == binding.id && $0.revision > binding.revision }) {
                        Button("Обновить с сохранением правок") { chosen = latest; apply(false) }.disabled(session.busy)
                    }
                }
            }
            Section("Шаблон по HTTPS") {
                TextEditor(text: $remoteURLs).frame(minHeight: 70)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Text("Основной и до трёх резервных URL, каждый на новой строке.").font(.caption).foregroundStyle(.secondary)
                Button("Загрузить шаблон") {
                    let urls = remoteURLs.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                    refreshRemote(urls, existing: nil)
                }.disabled(remoteURLs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("Библиотека") {
                ForEach(library.templates) { template in
                    Menu {
                        Button("Применить…") { chosen = template; confirming = true }.disabled(!session.ready || session.busy)
                        if let remote = library.remoteSources?.first(where: { $0.id == template.id }) {
                            Button("Проверить обновление") { refreshRemote(remote.urls, existing: template) }
                        }
                        Button("Сохранить новую редакцию из текущей") {
                            do {
                                var updated = CS2Template(title: template.title, store: session.store)
                                updated.id = template.id; updated.revision = template.revision + 1
                                var next = library; try next.upsert(updated); try next.save(); library = next
                            } catch { self.error = error.localizedDescription }
                        }.disabled(!session.ready || session.busy)
                        Button("Экспорт JSON") {
                            do {
                                document = CS2TemplateDocument(data: try template.exportData())
                                exportName = "config-studio-" + template.id.uuidString
                                exporting = true
                            } catch { self.error = error.localizedDescription }
                        }
                        Button("Удалить", role: .destructive) {
                            do {
                                var next = library; next.templates.removeAll { $0.id == template.id }; next.remoteSources?.removeAll { $0.id == template.id }
                                try next.save(); library = next
                            } catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(template.title).foregroundStyle(.primary)
                                Text("Редакция \(template.revision) · правил: \(template.services.count)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
                Button { importing = true } label: { Label("Импорт JSON / Happ / INCY", systemImage: "square.and.arrow.down") }
            }
            if applying { ProgressView("Проверка ядром…") }
            if let error { Text(error).foregroundStyle(.red).font(.footnote) }
        }
        .navigationTitle("Шаблоны")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(applying)
        .task { do { library = try CS2TemplateLibrary.load() } catch { self.error = error.localizedDescription } }
        .confirmationDialog("Применить шаблон к выбранной подписке?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Добавить недостающие элементы") { apply(false) }
            Button("Заменить настройки Config Studio", role: .destructive) { apply(true) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("При добавлении локальные изменения сохраняются. Замена не затрагивает подписку и ручную классификацию узлов. Конфигурация будет проверена ядром перед записью.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 2_000_000 else { throw CocoaError(.fileReadCorruptFile) }
                let data = try Data(contentsOf: url)
                guard data.count <= 2_000_000 else { throw CocoaError(.fileReadCorruptFile) }
                if let template = try? JSONDecoder().decode(CS2Template.self, from: data) {
                    var next = library; try next.upsert(template); try next.save(); library = next
                } else {
                    pendingImport = try CS2RoutingImport.decode(data)
                    confirmingImport = true
                }
            } catch { self.error = error.localizedDescription }
        }
        .confirmationDialog("Импортировать маршрутизацию?", isPresented: $confirmingImport, titleVisibility: .visible) {
            Button("Сохранить импортированный шаблон") {
                guard let imported = pendingImport else { return }
                do { var next = library; try next.upsert(imported.template); try next.save(); library = next }
                catch { self.error = error.localizedDescription }
                pendingImport = nil
            }
            Button("Отмена", role: .cancel) { pendingImport = nil }
        } message: {
            Text(pendingImport?.warnings.joined(separator: "\n") ?? "")
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: exportName) { result in
            if case .failure(let error) = result { self.error = error.localizedDescription }
        }
    }
    private func refreshRemote(_ urls: [String], existing: CS2Template?) {
        applying = true; error = nil
        Task {
            defer { applying = false }
            do {
                let template = try await CS2TemplateLibrary.fetchRemote(urls, expected: existing?.id, minimumRevision: existing?.revision)
                var next = library
                try next.attachRemote(template, urls: urls)
                try next.save()
                library = next; remoteURLs = ""
            } catch { self.error = error.localizedDescription }
        }
    }
    private func apply(_ replace: Bool) {
        guard let template = chosen else { return }
        let source = session.sourceID
        applying = true; error = nil
        Task {
            defer { applying = false }
            do { try await session.applyTemplate(template, replace: replace, source: source) }
            catch { self.error = error.localizedDescription }
        }
    }
}
#endif
