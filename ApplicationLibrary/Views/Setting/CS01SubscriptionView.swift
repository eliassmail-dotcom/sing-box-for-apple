#if os(iOS)
import Foundation
import SwiftUI

@MainActor
final class CS01Session: ObservableObject {
    @Published private(set) var store = CS01Store()
    @Published private(set) var rows: [CS01Row] = []
    @Published private(set) var busy = false
    @Published var message: String?
    @Published private(set) var changes: CS01ChangeSummary?
    @Published private(set) var ready = false
    @Published private(set) var generationError: String?
    private let engine = LocalGeneratorEngine()
    private var raw = ""
    private var key = ""
    private var env: [String: String] = [:]
    private var query: [String: String] = [:]

    func load(url: String, pasted: String, variables: [String: String], query: [String: String], refresh: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let sourceKey = try CS01Store.sourceKey(url: url, pasted: pasted, variables: variables)
            if sourceKey != key {
                rows = []; raw = ""; ready = false; changes = nil
                store = try CS01Store.load(sourceKey)
                key = sourceKey
            }
            self.env = variables
            self.query = query
            let source: String, base: LocalGeneratorEngine.Result, date: Date, stale: Bool
            if !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                source = pasted
                base = try await engine.execute(variables: variables, subscription: source, query: query, preview: true)
                date = Date(); stale = false
            } else {
                guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                let loaded = try await engine.loadSource(url.trimmingCharacters(in: .whitespacesAndNewlines), variables: variables, query: query, preview: true, storedOnly: !refresh)
                source = loaded.sourceBody; base = loaded.result; date = loaded.savedAt; stale = loaded.stale
            }
            guard !Task.isCancelled, let catalog = base.catalog else { return }
            var candidate = store
            let diff = candidate.reconcile(catalog, at: date)
            let result = candidate.policy.isEmpty ? base : try await engine.execute(variables: variables, subscription: source, query: query, policy: candidate.policy, preview: true)
            guard !Task.isCancelled, let processed = result.catalog else { return }
            try candidate.save(key)
            store = candidate; rows = processed; raw = source; ready = true; generationError = result.generationError
            if refresh { changes = diff }
            message = stale ? "Источник недоступен. Показана последняя успешная копия." : nil
        } catch {
            guard !Task.isCancelled else { return }
            if refresh || ready { message = error.localizedDescription }
        }
    }

    func apply(_ candidate: CS01Store) async -> Bool {
        guard !busy, ready else { return false }
        busy = true
        defer { busy = false }
        do {
            let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: candidate.policy, preview: true)
            guard !Task.isCancelled, let processed = result.catalog else { return false }
            try candidate.save(key)
            store = candidate; rows = processed; message = nil; generationError = result.generationError
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func preview(_ candidate: CS01Store) async throws -> [CS01Row] {
        // A cancelled SwiftUI task may still be unwinding its WebKit call.
        // Wait cooperatively for it rather than start a competing evaluation.
        while busy {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try Task.checkCancellation()
        busy = true
        defer { busy = false }
        let result = try await engine.execute(variables: env, subscription: raw, query: query, policy: candidate.policy, preview: true)
        return result.catalog ?? []
    }

    func setName(_ name: String) {
        guard !key.isEmpty, ready, !busy else { return }
        var candidate = store
        candidate.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.name.isEmpty { candidate.name = "Основная" }
        do { try candidate.save(key); store = candidate }
        catch { message = "Не удалось сохранить название подписки." }
    }
}

enum CS01Category: String, CaseIterable, Identifiable {
    case white, russia, gemini, exclude
    var id: String { rawValue }
    var title: String {
        switch self {
        case .white: "Белые списки"
        case .russia: "Российский транспорт"
        case .gemini: "Gemini"
        case .exclude: "Исключения по названию"
        }
    }
    var letter: String {
        switch self { case .white: "W"; case .russia: "R"; case .gemini: "G"; case .exclude: "−" }
    }
    var color: Color {
        switch self {
        case .white: Color(red: 98/255, green: 150/255, blue: 123/255)
        case .russia: Color(red: 100/255, green: 139/255, blue: 165/255)
        case .gemini: Color(red: 151/255, green: 128/255, blue: 181/255)
        case .exclude: .secondary
        }
    }
    func matches(_ row: CS01Row) -> Bool {
        switch self { case .white: row.white; case .russia: row.russia; case .gemini: row.gemini; case .exclude: !row.available }
    }
    func automatic(_ row: CS01Row) -> Bool {
        switch self { case .white: row.autoWhite; case .russia: row.autoRussia; case .gemini: row.autoGemini; case .exclude: false }
    }
    func manual(_ value: CS01Override) -> Bool? {
        switch self { case .white: value.white; case .russia: value.russia; case .gemini: value.gemini; case .exclude: value.enabled }
    }
    func set(_ value: Bool?, in override: inout CS01Override) {
        switch self { case .white: override.white = value; case .russia: override.russia = value; case .gemini: override.gemini = value; case .exclude: override.enabled = value }
    }
    static var system: [Self] { [.white, .russia, .gemini] }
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
struct CS01SubscriptionView: View {
    @Binding var url: String
    @Binding var pasted: String
    let variables: [String: String]
    let query: [String: String]
    let onPolicyChange: () -> Void
    @StateObject private var session = CS01Session()
    @State private var draftURL = ""
    @State private var draftPasted = ""
    @State private var draftName = ""
    @State private var showURL = false
    @State private var confirmReset = false
    @State private var loaded = false

    var body: some View {
        List {
            Section("Источник") {
                TextField("Название", text: $draftName)
                    .onSubmit { session.setName(draftName) }
                HStack {
                    if showURL {
                        TextField("HTTPS-ссылка", text: $draftURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    } else {
                        SecureField("HTTPS-ссылка", text: $draftURL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    Button { showURL.toggle() } label: { Image(systemName: showURL ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless)
                }
                DisclosureGroup("Вставленный список вместо URL") {
                    TextEditor(text: $draftPasted).frame(minHeight: 65)
                        .font(.system(.footnote, design: .monospaced))
                }
                Button {
                    url = draftURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    pasted = draftPasted
                    Task {
                        await session.load(url: url, pasted: pasted, variables: variables, query: query, refresh: true)
                        session.setName(draftName)
                        onPolicyChange()
                    }
                } label: {
                    HStack {
                        Label("Обновить подписку", systemImage: "arrow.clockwise")
                        Spacer()
                        if session.busy { ProgressView() }
                    }
                }.disabled(session.busy || (draftURL.isEmpty && draftPasted.isEmpty))
                if let date = session.store.lastSuccessfulUpdate {
                    LabeledContentBackport("Последнее обновление", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let message = session.message {
                    Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                }
                if let changes = session.changes {
                    Text("Новых: \(changes.added) · прежних: \(changes.unchanged) · изменились: \(changes.changed) · вернулись: \(changes.returned) · исчезли: \(changes.missing)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                CS01Counts(rows: session.rows)
                if let error = session.generationError {
                    Text("Проверка графа: \(error). Действующая конфигурация не изменена.").font(.caption).foregroundStyle(.secondary)
                }
                NavigationLink {
                    CS01CatalogView(session: session, onChange: onPolicyChange)
                } label: { Label("Узлы подписки", systemImage: "list.bullet") }
                NavigationLink {
                    CS01ClassificationView(session: session, variables: variables, onChange: onPolicyChange)
                } label: { Label("Классификация", systemImage: "tag") }
                NavigationLink {
                    CS01RulesView(session: session, category: nil, variables: variables, onChange: onPolicyChange)
                } label: { Label("Фильтрация", systemImage: "line.3.horizontal.decrease.circle") }
                NavigationLink {
                    CS01CatalogView(session: session, initialFilter: "excluded", onChange: onPolicyChange)
                } label: { Label("Исключённые узлы", systemImage: "minus.circle") }
                NavigationLink {
                    CS01ArchiveView(session: session)
                } label: {
                    HStack { Label("Архив", systemImage: "archivebox"); Spacer(); Text("\(session.store.records.filter { $0.missingSince != nil }.count)").foregroundStyle(.secondary) }
                }
            }.disabled(!session.ready || session.busy)
            Section {
                Button("Восстановить встроенные настройки", role: .destructive) { confirmReset = true }
                    .disabled(!session.ready || session.busy)
            } footer: {
                Text("Изменения сохраняются отдельно от JSON. Действующая VPN-конфигурация не меняется до формирования и применения нового профиля.")
            }
        }
        .navigationTitle("Подписка")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Сбросить фильтры, классификацию и ручные назначения?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Восстановить", role: .destructive) {
                var candidate = session.store; candidate.reset()
                Task { if await session.apply(candidate) { onPolicyChange() } }
            }
        }
        .task {
            guard !loaded else { return }
            loaded = true; draftURL = url; draftPasted = pasted
            await session.load(url: url, pasted: pasted, variables: variables, query: query, refresh: false)
            draftName = session.store.name
        }
        .onDisappear { if !draftName.isEmpty { session.setName(draftName) } }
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
    let rows: [CS01Row]
    var body: some View {
        HStack {
            metric("Получено", rows.count)
            Spacer()
            metric("Доступно", rows.filter(\.available).count)
            Spacer()
            metric("Исключено", rows.filter { !$0.available }.count)
        }.padding(.vertical, 5)
    }
    private func metric(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)").font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

@MainActor
private struct CS01CatalogView: View {
    @ObservedObject var session: CS01Session
    var initialFilter = "all"
    let onChange: () -> Void
    @State private var filter = "all"
    @State private var search = ""
    @State private var grouping = "logical"
    @State private var sortNewest = false

    private var visible: [CS01Row] {
        let items = session.rows.filter { row in
            (filter == "all" || (filter == "available" ? row.available : !row.available)) &&
            (search.isEmpty || [row.name, row.server, row.sni, row.transport, row.security, row.protocolName].joined(separator: " ").localizedCaseInsensitiveContains(search))
        }
        return sortNewest ? items.sorted {
            (session.store.record($0)?.firstSeenAt ?? .distantPast) > (session.store.record($1)?.firstSeenAt ?? .distantPast)
        } : items
    }
    private var groups: [(String, [CS01Row])] {
        if grouping == "flat" { return [("Все узлы", visible)] }
        if grouping == "logical" { return [("Логические узлы", visible)] }
        func key(_ row: CS01Row) -> String {
            switch grouping {
            case "protocol": return row.protocolName.uppercased()
            case "transport": return row.transport.uppercased()
            case "security": return row.security.uppercased()
            case "country":
                if let country = row.country, !country.isEmpty { return country }
                let flag = row.name.prefix(1)
                return flag.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) } && flag.unicodeScalars.count == 2 ? String(flag) : "Не определено"
            case "category":
                let tags = CS01Category.system.filter { $0.matches(row) }.map(\.letter)
                return tags.isEmpty ? "Base" : tags.joined(separator: " · ")
            default: return session.store.name
            }
        }
        var order: [String] = [], grouped: [String: [CS01Row]] = [:]
        for row in visible {
            let k = key(row)
            if grouped[k] == nil { order.append(k) }
            grouped[k, default: []].append(row)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            Section {
                CS01Counts(rows: session.rows)
                Picker("Состав", selection: $filter) {
                    Text("Все").tag("all"); Text("Доступные").tag("available"); Text("Исключённые").tag("excluded")
                }.pickerStyle(.segmented)
                Picker("Группировка", selection: $grouping) {
                    Text("Логические узлы").tag("logical"); Text("Источник").tag("source")
                    Text("Страна").tag("country"); Text("Категории").tag("category")
                    Text("Протокол").tag("protocol"); Text("Транспорт").tag("transport")
                    Text("Защита").tag("security"); Text("Без группировки").tag("flat")
                }
                Toggle("Сначала новые", isOn: $sortNewest)
            }
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                Section(group.0) {
                    if grouping == "logical" {
                        let buckets = logicalGroups(group.1)
                        ForEach(buckets, id: \.key) { bucket in
                            if bucket.rows.count > 1 {
                                DisclosureGroup {
                                    NavigationLink {
                                        CS01LogicalView(session: session, logicalID: bucket.key, ids: bucket.rows.map(\.id), onChange: onChange)
                                    } label: { Label("Настройки логического узла", systemImage: "slider.horizontal.3") }
                                    ForEach(bucket.rows) { row in nodeLink(row, variant: true) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(bucket.rows[0].logicalName)
                                            Spacer()
                                            ForEach(CS01Category.system.filter { c in bucket.rows.contains { c.matches($0) } }) { c in CS01Badge(category: c) }
                                        }
                                        Text("\(bucket.rows.count) варианта" + (bucket.rows.contains { !$0.fallbackRole.isEmpty } ? " · Provider Fallback" : " подключения")).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            } else if let row = bucket.rows.first { nodeLink(row, variant: false) }
                        }
                    } else { ForEach(group.1) { row in nodeLink(row, variant: false) } }
                }
            }
            if visible.isEmpty { Text("Нет совпадений").foregroundStyle(.secondary) }
        }
        .searchable(text: $search, prompt: "Название, сервер, SNI")
        .navigationTitle("Узлы подписки")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if filter == "all" { filter = initialFilter } }
    }

    private func logicalGroups(_ items: [CS01Row]) -> [(key: UUID, rows: [CS01Row])] {
        var order: [UUID] = [], groups: [UUID: [CS01Row]] = [:]
        for row in items {
            guard let record = session.store.record(row) else { continue }
            let id = record.logicalID
            if groups[id] == nil { order.append(id) }
            groups[id, default: []].append(row)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    private func nodeLink(_ row: CS01Row, variant: Bool) -> some View {
        NavigationLink {
            CS01NodeView(session: session, rowID: row.id, onChange: onChange)
        } label: {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(variant ? "\(row.security.uppercased()) · \(row.transport.uppercased())" : row.name)
                        .font(.subheadline.weight(.medium))
                    Text(variant ? "\(row.server):\(row.port)" : "\(row.protocolName.uppercased()) · \(row.security.uppercased()) · \(row.transport.uppercased())")
                        .font(.caption).foregroundStyle(.secondary)
                    if variant {
                        let features = (row.fallbackRole.isEmpty ? [] : [row.fallbackRole == "primary" ? "Основной" : "Резервный"]) + (row.features ?? [])
                        if !features.isEmpty { Text(features.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary) }
                        if !row.sni.isEmpty { Text("SNI: \(row.sni)").font(.caption2).foregroundStyle(.secondary) }
                    }
                    if !row.available { Text(row.reasonText).font(.caption2).foregroundStyle(.secondary) }
                    else if let record = session.store.record(row), Date().timeIntervalSince(record.firstSeenAt) < 86400 { Text("Новый").font(.caption2).foregroundStyle(CS01Category.russia.color) }
                }
                Spacer(minLength: 2)
                ForEach(CS01Category.system.filter { $0.matches(row) }) { c in
                    CS01Badge(category: c, manual: c.manual(session.store.record(row).map { session.store.effectiveManual($0) } ?? .init()) == true)
                }
            }.opacity(row.available ? 1 : 0.55)
        }
    }
}

@MainActor
private struct CS01ClassificationView: View {
    @ObservedObject var session: CS01Session
    let variables: [String: String]
    let onChange: () -> Void
    var body: some View {
        List {
            Section {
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
                            Text("\(session.rows.filter { $0.available && c.matches($0) }.count)").foregroundStyle(.secondary)
                        }
                    }
                }
                HStack {
                    VStack(alignment: .leading) { Text("Base"); Text("Доступные без W и R").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Text("\(session.rows.filter { $0.available && !$0.white && !$0.russia }.count)")
                }
            }
            Section {
                NavigationLink {
                    CS01RulesView(session: session, category: .exclude, variables: variables, onChange: onChange)
                } label: { Label("Исключения по названию", systemImage: "minus.circle") }
            } footer: { Text("W, R и G независимы. Base определяется автоматически; назначение G не исключает из Base.") }
        }.navigationTitle("Классификация").navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct CS01RulesView: View {
    @ObservedObject var session: CS01Session
    let category: CS01Category?
    let variables: [String: String]
    let onChange: () -> Void
    @State private var draft: [CS01Rule] = []
    @State private var initialized = false
    @State private var previewRows: [CS01Row] = []
    @State private var error: String?
    @State private var checking = false
    @State private var saving = false

    private var candidate: CS01Store {
        var copy = session.store
        if let category { copy.criteria[category.rawValue] = draft }
        else { copy.filters = draft }
        return copy
    }
    var body: some View {
        List {
            Section {
                ForEach($draft) { $rule in
                    VStack(alignment: .leading, spacing: 8) {
                        if category == nil {
                            Picker("Действие", selection: $rule.action) { Text("Включить").tag("include"); Text("Исключить").tag("exclude") }
                            Picker("Параметр", selection: $rule.field) {
                                ForEach([("name","Название"),("protocol","Протокол"),("transport","Транспорт"),("security","Защита"),("server","Сервер"),("sni","SNI"),("port","Порт")], id: \.0) { item in Text(item.1).tag(item.0) }
                            }.onChange(of: rule.field) { field in rule.match = field == "port" ? "range" : "contains" }
                        }
                        Picker("Совпадение", selection: $rule.match) {
                            Text("Содержит").tag("contains"); Text("Точно").tag("exact")
                            Text("Начинается с").tag("prefix"); Text("Заканчивается на").tag("suffix")
                            Text("Регулярное выражение").tag("regex")
                            if category == nil { Text("Диапазон портов").tag("range") }
                        }
                        TextField("Значение", text: $rule.value).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }.padding(.vertical, 4)
                }.onDelete { draft.remove(atOffsets: $0) }
                Button { draft.append(CS01Rule()) } label: { Label("Добавить условие", systemImage: "plus.circle") }
            } footer: {
                Text(category == nil ? "Включающие условия одного поля объединяются через ИЛИ, разные поля — через И. Исключение по любому условию убирает узел." : "Достаточно совпадения с одним критерием. Ручное назначение имеет приоритет.")
            }
            Section("Предпросмотр") {
                if checking { ProgressView() }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                CS01Counts(rows: previewRows)
                ForEach(previewRows.filter { row in category.map { $0.matches(row) } ?? !row.available }) { row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.name).font(.subheadline)
                        Text(row.available ? "\(row.server):\(row.port)" : row.reasonText).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button("Сохранить условия") {
                    saving = true
                    Task {
                        if await session.apply(candidate) { onChange() }
                        else { error = session.message }
                        saving = false
                    }
                }.disabled(checking || error != nil || saving || !initialized || draft.contains { $0.value.trimmingCharacters(in: .whitespaces).isEmpty })
                Button("Восстановить встроенные настройки") {
                    draft = category.map { CS01Store.defaults($0.rawValue, variables: variables) } ?? []
                    var copy = session.store
                    if let category { copy.criteria.removeValue(forKey: category.rawValue) } else { copy.filters = [] }
                    Task { if await session.apply(copy) { onChange() } }
                }.disabled(saving || session.busy)
            }
        }
        .navigationTitle(category?.title ?? "Фильтрация")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !initialized else { return }
            draft = category.map { session.store.criteria[$0.rawValue] ?? CS01Store.defaults($0.rawValue, variables: variables) } ?? session.store.filters
            previewRows = session.rows; initialized = true
        }
        .task(id: draft) {
            guard initialized else { return }
            checking = true
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
                let rows = try await session.preview(candidate)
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
private struct CS01NodeView: View {
    @ObservedObject var session: CS01Session
    let rowID: String
    let onChange: () -> Void
    @State private var manual = CS01Override()
    @State private var loaded = false
    @State private var detailLayer = "source"

    private var row: CS01Row? { session.rows.first { $0.id == rowID } }
    private func passport(_ row: CS01Row) -> String {
        switch detailLayer { case "normalized": row.normalizedJSON; case "effective": row.effectiveJSON ?? "Нет результата генерации"; default: row.sourceJSON }
    }
    var body: some View {
        List {
            if let row {
                Section {
                    Text(row.name).font(.headline)
                    LabeledContentBackport("Подключение", value: "\(row.security.uppercased()) · \(row.transport.uppercased())")
                    LabeledContentBackport("Сервер", value: "\(row.server):\(row.port)")
                    if let record = session.store.record(row) {
                        LabeledContentBackport("В подписке с", value: record.firstSeenAt.formatted(date: .abbreviated, time: .omitted))
                    }
                    Text(row.available ? "Доступен генератору" : row.reasonText).font(.footnote).foregroundStyle(.secondary)
                }
                Section("Доступность") {
                    Picker("Использовать узел", selection: mode(\.enabled)) { Text("Авто").tag("auto"); Text("Да").tag("yes"); Text("Нет").tag("no") }
                        .pickerStyle(.segmented)
                    if let record = session.store.record(row), session.store.groupManual(record.logicalID).enabled == false {
                        Text("Логический узел отключён целиком.").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Отключение не удаляет запись из каталога. Принудительное включение не обходит неподдерживаемый протокол или выключенный пул.")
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
                    if !row.white && !row.russia { Text("Base").font(.caption).foregroundStyle(.secondary) }
                    Button("Сбросить ручные назначения") { manual = CS01Override() }
                }
                Section("Технический паспорт") {
                    LabeledContentBackport("Протокол", value: row.protocolName.uppercased())
                    LabeledContentBackport("SNI", value: row.sni.isEmpty ? "—" : row.sni)
                    LabeledContentBackport("Исходный ID", value: row.sourceIdentifier)
                    if !row.fallbackRole.isEmpty {
                        LabeledContentBackport("Fallback", value: row.fallbackRole == "primary" ? "Основной" : "Резервный")
                    }
                    Picker("Представление", selection: $detailLayer) { Text("Исходные").tag("source"); Text("Норм.").tag("normalized"); Text("Итоговые").tag("effective") }.pickerStyle(.segmented)
                    if detailLayer == "effective", row.effectiveJSON == nil { Text("Граф не удалось сформировать с текущими настройками.").font(.caption).foregroundStyle(.secondary) }
                    CS01TechnicalSections(json: passport(row))
                    NavigationLink {
                        ScrollView { Text(passport(row)).font(.system(.footnote, design: .monospaced)).textSelection(.enabled).padding() }
                            .navigationTitle("JSON · секреты скрыты")
                    } label: { Label("Полный JSON", systemImage: "curlybraces") }
                }
                if let record = session.store.record(row) {
                    Section("История") {
                        LabeledContentBackport("Node ID", value: record.id.uuidString)
                        LabeledContentBackport("Logical Node ID", value: record.logicalID.uuidString)
                        LabeledContentBackport("Fingerprint", value: row.fingerprint)
                        LabeledContentBackport("Первое обнаружение", value: record.firstSeenAt.formatted())
                        LabeledContentBackport("Последнее обнаружение", value: record.lastSeenAt.formatted())
                        if let date = record.lastModifiedAt { LabeledContentBackport("Изменение параметров", value: date.formatted()) }
                        if let date = record.lastReappearedAt { LabeledContentBackport("Возвращение", value: date.formatted()) }
                    }
                }
                Section {
                    Button("Сохранить") {
                        var copy = session.store; copy.setManual(manual, for: row)
                        Task { if await session.apply(copy) { onChange() } }
                    }.disabled(session.busy)
                    if let message = session.message { Text(message).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Подключение").navigationBarTitleDisplayMode(.inline)
        .onAppear { if !loaded, let row { manual = session.store.record(row)?.manual ?? .init(); loaded = true } }
    }
    private func mode(_ key: WritableKeyPath<CS01Override, Bool?>) -> Binding<String> {
        Binding(get: { manual[keyPath: key].map { $0 ? "yes" : "no" } ?? "auto" }, set: { manual[keyPath: key] = $0 == "auto" ? nil : $0 == "yes" })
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
                Button("Сохранить для всех вариантов") {
                    var copy = session.store
                    copy.setGroupManual(manual, for: logicalID)
                    Task { if await session.apply(copy) { onChange() } }
                }.disabled(session.busy)
            }
        }.navigationTitle("Логический узел").navigationBarTitleDisplayMode(.inline)
            .onAppear { if !loaded { manual = session.store.groupManual(logicalID); loaded = true } }
    }
}

@MainActor
private struct CS01ArchiveView: View {
    @ObservedObject var session: CS01Session
    var body: some View {
        List(session.store.records.filter { $0.missingSince != nil }) { record in
            NavigationLink {
                List {
                    LabeledContentBackport("Node ID", value: record.id.uuidString)
                    LabeledContentBackport("Первое обнаружение", value: record.firstSeenAt.formatted())
                    LabeledContentBackport("Последнее обнаружение", value: record.lastSeenAt.formatted())
                    if let snapshot = record.lastSnapshot { CS01TechnicalSections(json: snapshot.sourceJSON); CS01TechnicalSections(json: snapshot.normalizedJSON) }
                }.navigationTitle(record.name)
            } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(record.name)
                Text("Первое обнаружение: \(record.firstSeenAt.formatted(date: .abbreviated, time: .omitted))").font(.caption)
                if let date = record.missingSince { Text("Исчез: \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption) }
                if !record.manual.isEmpty { Text("Ручные настройки сохранены").font(.caption) }
            }.foregroundStyle(.secondary)
            }
        }.navigationTitle("Архив").navigationBarTitleDisplayMode(.inline)
    }
}
#endif
