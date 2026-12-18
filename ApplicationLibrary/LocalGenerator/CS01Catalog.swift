#if os(iOS)
import Foundation
import CryptoKit
import Library

struct CS01Rule: Codable, Hashable, Identifiable {
    var id = UUID()
    var field = "name"
    var action = "exclude"
    var match = "contains"
    var value = ""
    var exclusionScope: String? = nil
}

struct CS01Override: Codable, Hashable {
    var enabled: Bool?
    var white: Bool?
    var russia: Bool?
    var gemini: Bool?
    var claude: Bool? = nil
    var labels: [String] = []
    var excludedLabels: [String]? = nil
    var priority: Int?
    var isEmpty: Bool {
        enabled == nil && white == nil && russia == nil && gemini == nil && claude == nil && labels.isEmpty && (excludedLabels ?? []).isEmpty && priority == nil
    }
}

// Version 1 of the persisted service policy. UUID survives reordering and edits.
struct CS2AddressCondition: Codable, Hashable, Identifiable {
    var id = UUID()
    var kind = "domain_suffix"
    var values: [String] = []
    var groupId: UUID? = nil
    var negated = false
}
struct CS2AddressGroup: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var logic = "or"
    var conditions: [CS2AddressCondition] = []
}
struct CS2ServicePolicy: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var enabled = true
    var conditionKind = "domain_suffix"
    var addressGroupId: UUID? = nil
    var values: [String] = []
    var mode: String? = nil
    var outbound: String? = nil
    var reject = false
    var dnsServers: [String] = []
    var dnsSchemeId: UUID? = nil
}

struct CS2Reference: Codable, Hashable, Identifiable {
    var id: String
    var kind: String
    var stableKey: String { kind + ":" + id }
}
struct CS2Group: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var members: [CS2Reference] = []
    var filters: [CS01Rule] = []
    var matchAll = true
    var includeAll = false
}
struct CS2Strategy: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var groupId: UUID
    var mode = "manual"
    var intervalSeconds = 60
    var idleSeconds = 180
    var tolerance = 50
    var pool = 3
    var poolTolerance = 0
    var probeURL = "https://www.gstatic.com/generate_204"
    var sticky: [String]? = nil
    var interrupt: Bool? = nil
}
struct CS2HopOverrides: Codable, Hashable {
    var recordFragment: Bool? = nil
    var keyShare: String? = nil
    var tcpConcurrent: Bool? = nil
    var connectTimeoutSeconds: Int? = nil
    var dnsResolver: String? = nil
}
struct CS2Hop: Codable, Hashable, Identifiable {
    var id = UUID()
    var groupId: UUID
    var mode = "manual"
    var overrides = CS2HopOverrides()
}
struct CS2Chain: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var hops: [CS2Hop] = []
}
struct CS2Topology: Codable, Hashable {
    var version = 1
    var groups: [CS2Group] = []
    var strategies: [CS2Strategy] = []
    var chains: [CS2Chain] = []
    var isEmpty: Bool { groups.isEmpty && strategies.isEmpty && chains.isEmpty }
}

struct CS2PresetSelection: Codable, Hashable, Identifiable {
    var id: String
    var enabled: Bool? = nil
    var dnsEnabled: Bool? = nil
}
struct CS2DNSServer: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var type = "https"
    var server = ""
    var port: Int? = nil
    var serverName: String? = nil
    var path: String? = nil
    var detour: String? = nil
    var resolver: String? = nil
    var members: [String] = []
    var mode = "fastest"
    var errorTTLSeconds = 120
    var winTTLSeconds = 300
    var inet4Range: String? = nil
    var inet6Range: String? = nil
    var tag: String { "cs2-dns-" + id.uuidString }
}
struct CS2DNSScheme: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var servers: [String] = []
}
struct CS2RuleSet: Codable, Hashable, Identifiable {
    var id = UUID()
    var title = ""
    var format = "binary"
    var url = ""
    var updateSeconds = 86400
    var httpClient: String? = nil
    var tag: String { "cs2-rules-" + id.uuidString }
}
struct CS2Resources: Codable, Hashable {
    var version = 1
    var dnsServers: [CS2DNSServer] = []
    var dnsSchemes: [CS2DNSScheme] = []
    var ruleSets: [CS2RuleSet] = []
    var defaultRoute: String? = nil
    var defaultDnsSchemeId: UUID? = nil
    var isEmpty: Bool { dnsServers.isEmpty && dnsSchemes.isEmpty && ruleSets.isEmpty && defaultRoute == nil && defaultDnsSchemeId == nil }
}


struct CS2Template: Codable, Hashable, Identifiable {
    var version = 1
    var id = UUID()
    var title: String
    var revision = 1
    var services: [CS2ServicePolicy] = []
    var topology = CS2Topology()
    var presetSelections: [CS2PresetSelection] = []
    var addressGroups: [CS2AddressGroup] = []
    var resources = CS2Resources()

    init(title: String, store: CS01Store) {
        self.title = title
        services = store.services ?? []
        topology = store.topology ?? CS2Topology()
        presetSelections = store.presetSelections ?? []
        addressGroups = store.addressGroups ?? []
        resources = store.resources ?? CS2Resources()
    }

    func validate() throws {
        guard version == 1, revision > 0, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.count <= 160, services.count <= 128, addressGroups.count <= 128 else {
            throw NSError(domain: "ConfigStudio", code: 2, userInfo: [NSLocalizedDescriptionKey: "Неподдерживаемый шаблон или превышен допустимый размер."])
        }
    }


    // Three-way merge: the previously bound revision is the common ancestor.
    // A local edit or deletion wins; conflicting remote edits are visible.
    func rebased(onto original: CS01Store, previous: CS2Template) throws -> CS01Store {
        try validate()
        try previous.validate()
        guard id == previous.id, revision >= previous.revision else {
            throw NSError(domain: "ConfigStudio", code: 6, userInfo: [NSLocalizedDescriptionKey: "Нельзя обновить шаблон другой или более старой редакцией."])
        }
        if revision == previous.revision {
            guard self == previous else { throw NSError(domain: "ConfigStudio", code: 7, userInfo: [NSLocalizedDescriptionKey: "Содержимое шаблона изменено без новой редакции."]) }
            return original
        }
        var store = original
        var conflicts: [String] = []
        func merge<T: Identifiable & Equatable>(_ base: [T], _ local: [T], _ incoming: [T], _ section: String) throws -> [T] {
            guard Set(base.map(\.id)).count == base.count, Set(local.map(\.id)).count == local.count, Set(incoming.map(\.id)).count == incoming.count else {
                throw NSError(domain: "ConfigStudio", code: 8, userInfo: [NSLocalizedDescriptionKey: "Повторяющиеся ID: " + section])
            }
            let old = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
            let current = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
            let remote = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })
            var resolved: [T.ID: T] = [:]
            for key in Set(old.keys).union(current.keys).union(remote.keys) {
                let a = old[key], b = current[key], c = remote[key]
                if b == a { resolved[key] = c }
                else {
                    resolved[key] = b
                    if c != a && c != b { conflicts.append(section + ": " + String(describing: key)) }
                }
            }
            let baseIDs = base.map(\.id)
            let localIDs = local.map(\.id)
            let remoteIDs = incoming.map(\.id)
            let localOrder = localIDs.filter { old[$0] != nil }
            let priorOrder = baseIDs.filter { current[$0] != nil }
            let remoteOrder = remoteIDs.filter { old[$0] != nil }
            let priorRemoteOrder = baseIDs.filter { remote[$0] != nil }
            let reordered = localOrder != priorOrder
            if reordered && remoteOrder != priorRemoteOrder && localOrder != remoteOrder {
                conflicts.append(section + ": порядок сохранён локальный")
            }
            let order = reordered ? localIDs + remoteIDs : remoteIDs + localIDs
            var seen = Set<T.ID>()
            return order.compactMap { key in seen.insert(key).inserted ? resolved[key] : nil }
        }
        func scalar<T: Equatable>(_ base: T, _ local: T, _ remote: T, _ name: String) -> T {
            if local == base { return remote }
            if remote != base && remote != local { conflicts.append(name) }
            return local
        }
        store.services = try merge(previous.services, original.services ?? [], services, "Маршрутизация")
        store.addressGroups = try merge(previous.addressGroups, original.addressGroups ?? [], addressGroups, "Группы адресов")
        store.presetSelections = try merge(previous.presetSelections, original.presetSelections ?? [], presetSelections, "Политики")
        let local = original.topology ?? CS2Topology()
        store.topology = try CS2Topology(groups: merge(previous.topology.groups, local.groups, topology.groups, "Группы"), strategies: merge(previous.topology.strategies, local.strategies, topology.strategies, "Стратегии"), chains: merge(previous.topology.chains, local.chains, topology.chains, "Цепочки"))
        let dns = original.resources ?? CS2Resources()
        store.resources = try CS2Resources(dnsServers: merge(previous.resources.dnsServers, dns.dnsServers, resources.dnsServers, "DNS-серверы"), dnsSchemes: merge(previous.resources.dnsSchemes, dns.dnsSchemes, resources.dnsSchemes, "DNS-схемы"), ruleSets: merge(previous.resources.ruleSets, dns.ruleSets, resources.ruleSets, "Наборы правил"), defaultRoute: scalar(previous.resources.defaultRoute, dns.defaultRoute, resources.defaultRoute, "Маршрут по умолчанию"), defaultDnsSchemeId: scalar(previous.resources.defaultDnsSchemeId, dns.defaultDnsSchemeId, resources.defaultDnsSchemeId, "DNS по умолчанию"))
        store.templateBinding = self
        store.templateConflicts = conflicts.sorted()
        return store
    }

    // No source credentials, raw nodes, or account identity enter an export.
    // Refuse potentially credential-bearing URL parameters instead of
    // silently editing a URL that might be essential for a rule-set.
    func exportData() throws -> Data {
        try validate()
        let urls = resources.ruleSets.map(\.url) + topology.strategies.map(\.probeURL)
        for raw in urls {
            guard let url = URLComponents(string: raw), url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else {
                throw NSError(domain: "ConfigStudio", code: 9, userInfo: [NSLocalizedDescriptionKey: "Экспорт остановлен: URL содержит параметры или учётные данные."])
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    // A template is independent of the subscription and does not contain its
    // credentials or manual occurrence policies. Explicit UUID references are
    // retained; unresolved references must fail validation, not be remapped.
    func merged(into original: CS01Store, replace: Bool) throws -> CS01Store {
        try validate()
        if !replace, let previous = original.templateBinding, previous.id == id {
            return try rebased(onto: original, previous: previous)
        }
        var store = original
        func merge<T: Identifiable>(_ existing: [T], _ incoming: [T]) -> [T] {
            if replace { return incoming }
            var seen = Set(existing.map(\.id))
            return existing + incoming.filter { seen.insert($0.id).inserted }
        }
        store.services = merge(original.services ?? [], services)
        store.addressGroups = merge(original.addressGroups ?? [], addressGroups)
        store.presetSelections = merge(original.presetSelections ?? [], presetSelections)
        let old = original.topology ?? CS2Topology()
        store.topology = CS2Topology(groups: merge(old.groups, topology.groups), strategies: merge(old.strategies, topology.strategies), chains: merge(old.chains, topology.chains))
        let current = original.resources ?? CS2Resources()
        store.resources = CS2Resources(dnsServers: merge(current.dnsServers, resources.dnsServers), dnsSchemes: merge(current.dnsSchemes, resources.dnsSchemes), ruleSets: merge(current.ruleSets, resources.ruleSets), defaultRoute: replace ? resources.defaultRoute : current.defaultRoute ?? resources.defaultRoute, defaultDnsSchemeId: replace ? resources.defaultDnsSchemeId : current.defaultDnsSchemeId ?? resources.defaultDnsSchemeId)
        store.templateBinding = self
        store.templateConflicts = []
        return store
    }
}


struct CS2RoutingImport {
    let template: CS2Template
    let warnings: [String]

    // Happ/INCY documented JSON subset. Imported rules are an overlay, never
    // a replacement of xv's protected network rules or DNS bootstrap.
    static func decode(_ data: Data) throws -> Self {
        func invalid() -> NSError { NSError(domain: "ConfigStudio", code: 5, userInfo: [NSLocalizedDescriptionKey: "Неверный или неподдерживаемый JSON маршрутизации."]) }
        guard data.count <= 2_000_000,
              let raw = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw invalid() }
        var fields: [String: Any] = [:]
        for (key, value) in raw {
            let k = key.lowercased()
            guard fields[k] == nil else { throw invalid() }
            fields[k] = value
        }
        let routingFields = ["directsites","directip","proxysites","proxyip","blocksites","blockip"]
        guard routingFields.contains(where: { fields[$0] != nil }) || fields["globalproxy"] != nil else { throw invalid() }
        var warnings: [String] = ["Правила импортируются поверх xv.Standard. Защищённые правила сетей и встроенные исключения сохраняют приоритет."]
        let understood = Set(routingFields + ["name","globalproxy","routeorder","domainstrategy"])
        for key in fields.keys.sorted() where !understood.contains(key) { warnings.append("Не перенесено поле: " + key) }
        let name = (fields["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var template = CS2Template(title: (name?.isEmpty == false ? name! : "Happ / INCY"), store: CS01Store())
        let order = (fields["routeorder"] as? String ?? "block-direct-proxy").lowercased().split(separator: "-").map(String.init)
        guard order.count == 3, Set(order) == Set(["block","direct","proxy"]) else { throw invalid() }
        let strategy = (fields["domainstrategy"] as? String ?? "IPIfNonMatch").lowercased()
        guard ["asis","ipifnonmatch","ipondemand"].contains(strategy) else { throw invalid() }
        if strategy != "ipifnonmatch" { warnings.append("Стратегия разрешения IP в Xray не эквивалентна sing-box; порядок импортирован без переноса DNS-поведения.") }
        var global = true
        if let flag = fields["globalproxy"] {
            if let string = flag as? String {
                guard ["true","false"].contains(string.lowercased()) else { throw invalid() }
                global = string.lowercased() == "true"
            } else if let boolean = flag as? Bool { global = boolean }
            else { throw invalid() }
        }
        template.resources.defaultRoute = global ? "Стратегия" : "direct"
        func append(_ category: String, _ suffix: String) throws {
            let field = category + suffix
            guard let raw = fields[field] else { return }
            guard let entries = raw as? [String], entries.count <= 10_000 else { throw invalid() }
            let labels = ["block":"Блокировать","direct":"Напрямую","proxy":"Через VPN"]
            var buckets: [(kind: String, values: [String])] = []
            var skipped = 0
            for entry in entries {
                let value = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                if value.isEmpty { continue }
                let kind: String
                let payload: String
                if suffix == "ip" {
                    if value.lowercased().hasPrefix("geoip:") { skipped += 1; continue }
                    if value.contains(":") && !value.contains("/") && !value.allSatisfy({ $0.isHexDigit || $0 == ":" || $0 == "." }) { skipped += 1; continue }
                    kind = "ip_cidr"
                    payload = value.contains("/") ? value : value + (value.contains(":") ? "/128" : "/32")
                } else {
                    let pair = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
                    if pair.count == 1 { kind = "domain_keyword"; payload = value }
                    else {
                        let types = ["domain":"domain_suffix","full":"domain","keyword":"domain_keyword","regexp":"domain_regex"]
                        guard let target = types[String(pair[0]).lowercased()] else { skipped += 1; continue }
                        kind = target; payload = String(pair[1])
                    }
                }
                guard !payload.isEmpty, payload.count <= 1024 else { skipped += 1; continue }
                if let i = buckets.indices.last, buckets[i].kind == kind, buckets[i].values.count < 256 { buckets[i].values.append(payload) }
                else { buckets.append((kind, [payload])) }
            }
            if skipped > 0 { warnings.append("\(field): не перенесено записей — \(skipped) (геоданные или неизвестный синтаксис).") }
            for bucket in buckets {
                template.services.append(CS2ServicePolicy(title: (labels[category] ?? category) + " · " + suffix, conditionKind: bucket.kind, values: bucket.values, outbound: category == "block" ? nil : category == "direct" ? "direct" : "Стратегия", reject: category == "block"))
                guard template.services.count <= 128 else { throw invalid() }
            }
        }
        if strategy == "ipifnonmatch" {
            for suffix in ["sites","ip"] { for category in order { try append(category, suffix) } }
        } else {
            for category in order { for suffix in ["sites","ip"] { try append(category, suffix) } }
        }
        try template.validate()
        return Self(template: template, warnings: warnings)
    }
}

struct CS2RemoteTemplate: Codable, Identifiable, Hashable {
    var id: UUID
    var urls: [String]
    var updatedAt: Date
}

struct CS2TemplateLibrary: Codable {
    var templates: [CS2Template] = []
    var remoteSources: [CS2RemoteTemplate]? = nil

    @MainActor static func fetchRemote(_ urls: [String], expected: UUID? = nil, minimumRevision: Int? = nil) async throws -> CS2Template {
        guard !urls.isEmpty, urls.count <= 4 else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Укажите от 1 до 4 HTTPS URL.") }
        for url in urls {
            try Task.checkCancellation()
            do {
                let raw = try await LocalGeneratorEngine.fetchSubscription(from: url, headers: ["Accept": "application/json"])
                let template = try JSONDecoder().decode(CS2Template.self, from: Data(raw.utf8))
                try template.validate()
                guard expected == nil || expected == template.id,
                      minimumRevision == nil || template.revision >= (minimumRevision ?? 0) else { continue }
                return template
            } catch is CancellationError { throw CancellationError() }
            catch { continue }
        }
        throw LocalGeneratorEngine.GeneratorError.invalidInput("Ни один URL не вернул совместимую редакцию шаблона. Текущая сохранённая редакция не изменена.")
    }

    mutating func attachRemote(_ template: CS2Template, urls: [String]) throws {
        try template.validate()
        if let old = templates.first(where: { $0.id == template.id }), old.revision == template.revision {
            guard old == template else { throw LocalGeneratorEngine.GeneratorError.invalidInput("Одинаковая редакция содержит разные данные.") }
        } else { try upsert(template) }
        var sources = remoteSources ?? []
        sources.removeAll { $0.id == template.id }
        sources.append(.init(id: template.id, urls: urls, updatedAt: Date()))
        remoteSources = sources
    }
    @MainActor static func load() throws -> Self {
        let url = try LocalGeneratorEngine.privateStorageURL("cs2-templates.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }
    @MainActor func save() throws {
        let url = try LocalGeneratorEngine.privateStorageURL("cs2-templates.json")
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }
    mutating func upsert(_ template: CS2Template) throws {
        try template.validate()
        if let index = templates.firstIndex(where: { $0.id == template.id }) {
            guard template.revision > templates[index].revision else {
                throw NSError(domain: "ConfigStudio", code: 3, userInfo: [NSLocalizedDescriptionKey: "Эта или более новая редакция шаблона уже сохранена."])
            }
            templates[index] = template
        } else {
            guard templates.count < 128 else { throw NSError(domain: "ConfigStudio", code: 4, userInfo: [NSLocalizedDescriptionKey: "Достигнут лимит библиотеки шаблонов."]) }
            templates.append(template)
        }
    }
}

struct CS01Policy: Codable, Hashable {
    var criteria: [String: [CS01Rule]] = [:]
    var filters: [CS01Rule] = []
    var overrides: [String: CS01Override] = [:]
    var services: [CS2ServicePolicy]? = nil
    var topology: CS2Topology? = nil
    var identityRefs: [String: [String]]? = nil
    var presetSelections: [CS2PresetSelection]? = nil
    var addressGroups: [CS2AddressGroup]? = nil
    var resources: CS2Resources? = nil
    var graphEdits: [LXGraphEdit]? = nil
    var isEmpty: Bool { criteria.isEmpty && filters.isEmpty && overrides.values.allSatisfy(\.isEmpty) && (services ?? []).isEmpty && (topology?.isEmpty ?? true) && (presetSelections ?? []).isEmpty && (addressGroups ?? []).isEmpty && (resources?.isEmpty ?? true) && (graphEdits ?? []).isEmpty }
}

struct CS01ProviderProfile: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let kind: String
    let technical: Bool
    let memberIDs: [String]
    var providerIdentity: String? = nil
    var titleTemplate: String? = nil
    var memberSignature: String? = nil
    var memberKeys: [String]? = nil
    var purpose: String {
        switch kind {
        case "automatic": "Автоматический выбор провайдера"
        case "information": "Информация о подписке"
        case "separator": "Разделитель списка"
        case "fallback": "Основной и резервный варианты"
        case "technical": "Вспомогательный профиль"
        default: "Профиль подключения"
        }
    }
}

struct CS01Row: Codable, Identifiable, Hashable {
    let profileID: String?
    let profileTechnical: Bool?
    var profilePosition: Int? = nil
    var occurrenceMatch: String? = nil
    var connectionName: String? = nil
    var providerProfileName: String? = nil
    let id: String
    let fingerprint: String
    let providerIdentity: String?
    let logicalIdentity: String?
    let country: String?
    let features: [String]?
    let name: String
    let displayName: String?
    var userFacingName: String { displayName ?? name }
    let sourceIdentifier: String
    var aggregateSourceID: String? = nil
    let protocolName: String
    let transport: String
    let security: String
    let server: String
    let port: Int
    let sni: String
    let white: Bool
    let russia: Bool
    let gemini: Bool
    // SVC-001: optional to keep archived pre-Claude passports decodable.
    let claude: Bool?
    let autoWhite: Bool
    let autoRussia: Bool
    let autoGemini: Bool
    let autoClaude: Bool?
    let available: Bool
    let reason: String
    let logicalName: String
    let fallbackRole: String
    // Presentation role is optional to preserve archived B86 occurrence identity.
    var catalogFallbackRole: String? = nil
    // B88 optional for old catalog and archived passports.
    var catalogBase: Bool? = nil
    var generatorPools: [String]? = nil
    var visibleFallbackRole: String { catalogFallbackRole ?? fallbackRole }
    var sourceJSON: String
    var normalizedJSON: String
    var effectiveJSON: String?
    // Optional on disk for lossless decoding of B59 archived passports.
    let present: Bool?
    let userAllowed: Bool?
    let userReason: String?
    let exclusionMatched: Bool?
    let supported: Bool?
    let supportReason: String?
    let profileEligible: Bool?
    let profileReason: String?
    let included: Bool?
    let logicalRelation: String?
    let labels: [String]?
    var allowed: Bool { userAllowed ?? !["manual_exclusion","include_filter","exclude_filter","built_in_name","service_marker"].contains(reason) }
    // Base is a catalog assignment, independent of G and current profile eligibility.
    var isBase: Bool { catalogBase ?? (allowed && !white && !russia && profileTechnical != true) }
    var technicallySupported: Bool { supported ?? (reason != "unsupported_node") }
    var eligible: Bool { profileEligible ?? (technicallySupported && !["white_disabled","russia_transport_only","no_xhttp","dedup","provider_duplicate","pool_rule"].contains(reason)) }
    var statusText: String {
        if !allowed { return Self.describe(userReason ?? reason) }
        if !technicallySupported { return Self.describe(supportReason ?? reason) }
        if !eligible { return Self.describe(profileReason ?? reason) }
        return "Разрешён"
    }
    enum CodingKeys: String, CodingKey {
        case id, fingerprint, providerIdentity, logicalIdentity, country, features, name, displayName, sourceIdentifier, aggregateSourceID, protocolName = "protocol"
        case profileID, profileTechnical, profilePosition, occurrenceMatch, connectionName, providerProfileName
        case transport, security, server, port, sni, white, russia, gemini, claude
        case autoWhite, autoRussia, autoGemini, autoClaude, available, reason, logicalName, fallbackRole, catalogFallbackRole, catalogBase, generatorPools, sourceJSON, normalizedJSON, effectiveJSON
        case present, userAllowed, userReason, exclusionMatched, supported, supportReason, profileEligible, profileReason, included, logicalRelation, labels
    }
    var reasonText: String { Self.describe(reason) }
    static func describe(_ reason: String) -> String {
        switch reason {
        case "pool_rule": "Не входит в пул по правилам генератора"
        case "manual_exclusion": "Отключён вручную"
        case "include_filter": "Не прошёл условие включения"
        case "exclude_filter": "Исключён фильтром"
        case "built_in_name": "Встроенное исключение по названию"
        case "service_marker": "Служебная запись"
        case "white_disabled": "White отключён в генераторе"
        case "russia_transport_only": "Российский транспорт не используется текущим профилем"
        case "no_xhttp": "XHTTP отключён в генераторе"
        case "dedup", "provider_duplicate": "Дубликат по правилам генератора"
        case "unsupported_node": "Не поддерживается генератором"
        default: reason.isEmpty ? "Доступен" : reason
        }
    }
}

// Redacted evidence from an actual completed graph, never a second compiler.
// Its identity covers the exact accepted source body, query, env and policy.
// No raw graph or credentials are persisted in the evidence file.
struct CS01GraphEvidence: Codable {
    let signature: String
    let generatedAt: Date
    let coreValidated: Bool?
    let rows: [CS01Row]
    static func signature(raw: String, env: [String:String], query: [String:String], policy: CS01Policy, compilerDigest: String? = nil, includeApplicationBuild: Bool = true) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let compiler = try compilerDigest ?? CS01Store.snapshotDigest(LocalGeneratorBundle.javascript())
        let data = try JSONSerialization.data(withJSONObject: [
            "source":raw, "env":env, "query":query,
            "compiler":compiler,
            "applicationBuild":includeApplicationBuild ? (Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "") : "",
            "policy":try JSONSerialization.jsonObject(with:encoder.encode(policy))
        ],options:[.sortedKeys])
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
    }
    // A profile's applied inputs survive a UI-only OTA. The separate graph
    // evidence still includes the application build for runtime provenance.
    static func applicationSignature(raw: String, env: [String:String], query: [String:String], policy: CS01Policy, compilerDigest: String? = nil) throws -> String {
        try signature(raw: raw, env: env, query: query, policy: policy, compilerDigest: compilerDigest, includeApplicationBuild: false)
    }
    @MainActor static func load(sourceID: UUID, signature: String) -> Self? {
        guard let file = try? LocalGeneratorEngine.privateStorageURL("graph-\(sourceID.uuidString).json"),
              let data = try? Data(contentsOf:file),
              let evidence = try? JSONDecoder().decode(Self.self,from:data),
              evidence.signature == signature else { return nil }
        return evidence
    }
    @MainActor func save(sourceID: UUID) throws {
        let file = try LocalGeneratorEngine.privateStorageURL("graph-\(sourceID.uuidString).json")
        try JSONEncoder().encode(self).write(to:file,options:[.atomic,.completeFileProtection])
    }
}

// Full technical documents are written only inside the protected source
// registry, never in graph evidence, UI passports, logs or policy payloads.
struct CS01TechnicalDocument: Codable, Hashable {
    let sourceJSON: String
    let canonicalJSON: String
    let normalizedJSON: String?
}
struct CS01PrivateDocuments: Codable {
    let connections: [String:CS01TechnicalDocument]
    let profiles: [String:String]
}

// Persistent identities are separate from the compiler's per-snapshot row keys.
struct CS01StoredProfile: Codable, Identifiable, Hashable {
    var id = UUID()
    var matchKey: String
    var providerIdentity: String?
    var kind: String
    var title: String
    var titleTemplate: String?
    var memberSignature: String?
    var memberKeys: [String]? = nil
    var sourceJSON: String? = nil
    var firstSeenAt: Date
    var lastSeenAt: Date
    var missingSince: Date?
}
struct CS01Connection: Codable, Identifiable, Hashable {
    var id = UUID()
    var fingerprint: String
    var logicalID: UUID
    var canonicalName: String
    var firstSeenAt: Date
    var lastSeenAt: Date
    var missingSince: Date?
    var manual = CS01Override()
    var document: CS01TechnicalDocument? = nil
    var previousFingerprints: [String]? = nil
    var lastModifiedAt: Date? = nil
    var lastReappearedAt: Date? = nil
}
struct CS01LogicalNode: Codable, Identifiable, Hashable {
    var id: UUID
    var connectionIDs: [UUID]
    var firstSeenAt: Date
    var lastSeenAt: Date
    var missingSince: Date?
}
struct CS01Record: Codable, Identifiable, Hashable {
    var id = UUID()
    var logicalID = UUID()
    var sourceKey: String
    var fingerprint: String
    var providerIdentity: String?
    var name: String
    var firstSeenAt: Date
    var lastSeenAt: Date
    var lastModifiedAt: Date?
    var lastReappearedAt: Date?
    var missingSince: Date?
    var manual = CS01Override()
    var lastSnapshot: CS01Row?
    var archivedDetailsCompactedAt: Date? = nil
    var archivedDocumentDigests: [String:String]? = nil
    // CS-01.1 record UUID remains the Occurrence UUID. Never replace it
    // merely because the ephemeral compiler key changes.
    var connectionID: UUID? = nil
    var providerProfileID: UUID? = nil
    // Old inferred groups can disagree when occurrences are folded into a
    // Connection. Preserve their inherited policy without overwriting the
    // child's explicit value or granting it to unrelated occurrences.
    var legacyInherited: CS01Override? = nil
    var legacyLogicalID: UUID? = nil
}

// Counts always use Connection (technical fingerprint) as the unit, while
// permission status is the distribution across its current Occurrences.
struct CS01ConnectionAvailability: Hashable {
    let allowed: Int
    let total: Int
    init(_ rows: [CS01Row]) {
        allowed = rows.filter(\.allowed).count
        total = rows.count
    }
    var fullyAllowed: Bool { total > 0 && allowed == total }
    var partial: Bool { allowed > 0 && allowed < total }
    var excluded: Bool { allowed == 0 }
    var title: String {
        if partial { return "Частично (\(allowed)/\(total))" }
        return fullyAllowed ? "Разрешён" : "Исключён"
    }
}
struct CS01CatalogSummary: Hashable {
    let total: Int
    let allowed: Int
    let partial: Int
    let excluded: Int
    let occurrences: Int
    init(rows: [CS01Row]) {
        let states = Dictionary(grouping:rows,by:\.fingerprint).values.map { CS01ConnectionAvailability($0) }
        total = states.count
        allowed = states.filter(\.fullyAllowed).count
        partial = states.filter(\.partial).count
        excluded = states.filter(\.excluded).count
        occurrences = rows.count
    }
}
struct CS01ChangeSummary: Hashable {
    var added = 0
    var unchanged = 0
    var returned = 0
    var changed = 0
    var missing = 0
}

struct CS01Store: Codable {
    var exclusionRulesVersion: Int? = 1
    var name = "Основная"
    var criteria: [String: [CS01Rule]] = [:]
    var filters: [CS01Rule] = []
    var categoryPriority: [String: Int] = [:]
    var logicalPolicies: [String: CS01Override]? = [:]
    var logicalIndex: [String: UUID]? = [:]
    var records: [CS01Record] = []
    var lastSuccessfulUpdate: Date?
    var connections: [CS01Connection]? = nil
    var providerProfiles: [CS01StoredProfile]? = nil
    var identityDiagnostics: [String]? = nil
    var logicalNodes: [CS01LogicalNode]? = nil
    var lastSnapshotDigest: String? = nil
    var services: [CS2ServicePolicy]? = nil
    var topology: CS2Topology? = nil
    var presetSelections: [CS2PresetSelection]? = nil
    var addressGroups: [CS2AddressGroup]? = nil
    var resources: CS2Resources? = nil
    var graphEdits: [LXGraphEdit]? = nil
    var templateBinding: CS2Template? = nil
    var templateConflicts: [String]? = nil

    // Diagnostic export is an explicit allowlist, not a copy of the private
    // store. Never include raw subscription bytes, credentials, URLs, policy
    // values, technical JSON documents, or free-form diagnostic messages.
    func auditObject(sourceID: UUID) -> [String: Any] {
        func hash(_ value: String?) -> Any {
            guard let value else { return NSNull() }
            return Self.snapshotDigest(value)
        }
        func kind(_ value: String?, _ allowed: Set<String>) -> Any {
            guard let value else { return NSNull() }
            return allowed.contains(value) ? value : Self.snapshotDigest(value)
        }
        func date(_ value: Date?) -> Any {
            guard let value else { return NSNull() }
            return value.timeIntervalSince1970
        }
        func opt(_ value: UUID?) -> Any {
            guard let value else { return NSNull() }
            return value.uuidString
        }
        func manual(_ value: CS01Override) -> [String: Any] {
            var result: [String: Any] = ["labels": value.labels.map { Self.snapshotDigest($0) },
                "excludedLabels": (value.excludedLabels ?? []).map { Self.snapshotDigest($0) }]
            if let v = value.enabled { result["enabled"] = v }
            if let v = value.white { result["white"] = v }
            if let v = value.russia { result["russia"] = v }
            if let v = value.gemini { result["gemini"] = v }
            if let v = value.claude { result["claude"] = v }
            if let v = value.priority { result["priority"] = v }
            return result
        }
        // Display strings and host names are hashed too: a provider can embed
        // arbitrary secrets in remarks, domain labels or internal identifiers.
        // Equal inputs produce equal digests throughout this export.
        func row(_ value: CS01Row) -> [String: Any] {
            ["rowKey": hash(value.id), "fingerprint": hash(value.fingerprint),
             "providerIdentity": hash(value.providerIdentity), "logicalIdentity": hash(value.logicalIdentity),
             "profileKey": hash(value.profileID), "occurrenceMatch": hash(value.occurrenceMatch),
             "name": hash(value.name), "displayName": hash(value.displayName),
             "connectionName": hash(value.connectionName), "logicalName": hash(value.logicalName),
             "server": hash(value.server), "port": value.port, "sni": hash(value.sni),
             "protocol": kind(value.protocolName, ["vless","trojan","vmess","shadowsocks","hysteria2","tuic","unknown"]),
             "transport": kind(value.transport, ["tcp","xhttp","ws","grpc","http","quic","httpupgrade","raw"]),
             "security": kind(value.security, ["tls","reality","none"]),
             "fallbackRole": kind(value.fallbackRole, ["","primary","backup"]),
             "visibleFallbackRole": kind(value.visibleFallbackRole, ["","primary","backup"]),
             "logicalRelation": kind(value.logicalRelation, ["provider","inferred","none"]),
             "profileTechnical": value.profileTechnical.map { $0 as Any } ?? NSNull(),
             "profilePosition": value.profilePosition.map { $0 as Any } ?? NSNull(),
             "providerProfileName": hash(value.providerProfileName),
             "sourceIdentifier": hash(value.sourceIdentifier), "aggregateSourceID": hash(value.aggregateSourceID),
             "allowed": value.allowed, "eligible": value.eligible, "supported": value.technicallySupported,
             "included": value.included.map { $0 as Any } ?? NSNull(),
             "sourceDocumentDigest": hash(value.sourceJSON), "normalizedDocumentDigest": hash(value.normalizedJSON),
             "effectiveDocumentDigest": hash(value.effectiveJSON)]
        }
        let occurrenceRows: [[String: Any]] = records.map { item in
            var result: [String: Any] = ["id": item.id.uuidString, "connectionID": opt(item.connectionID),
                "providerProfileID": opt(item.providerProfileID), "logicalID": item.logicalID.uuidString,
                "legacyLogicalID": opt(item.legacyLogicalID), "sourceKey": hash(item.sourceKey),
                "fingerprint": hash(item.fingerprint), "providerIdentity": hash(item.providerIdentity),
                "name": hash(item.name), "firstSeenAt": date(item.firstSeenAt), "lastSeenAt": date(item.lastSeenAt),
                "missingSince": date(item.missingSince), "lastModifiedAt": date(item.lastModifiedAt),
                "lastReappearedAt": date(item.lastReappearedAt), "manual": manual(item.manual)]
            if let snapshot = item.lastSnapshot { result["lastSnapshot"] = row(snapshot) }
            if let compacted = item.archivedDetailsCompactedAt {
                result["archivedDetailsCompactedAt"] = date(compacted)
                result["archivedDocumentDigests"] = item.archivedDocumentDigests ?? [:]
            }
            if let inherited = item.legacyInherited { result["legacyInherited"] = manual(inherited) }
            return result
        }
        let connectionRows: [[String: Any]] = (connections ?? []).map { item in
            ["id": item.id.uuidString, "logicalID": item.logicalID.uuidString,
             "fingerprint": hash(item.fingerprint), "canonicalName": hash(item.canonicalName),
             "firstSeenAt": date(item.firstSeenAt), "lastSeenAt": date(item.lastSeenAt),
             "missingSince": date(item.missingSince), "lastModifiedAt": date(item.lastModifiedAt),
             "lastReappearedAt": date(item.lastReappearedAt), "manual": manual(item.manual),
             "previousFingerprints": (item.previousFingerprints ?? []).map { Self.snapshotDigest($0) }]
        }
        let profileRows: [[String: Any]] = (providerProfiles ?? []).map { item in
            ["id": item.id.uuidString, "matchKey": hash(item.matchKey), "providerIdentity": hash(item.providerIdentity),
             "kind": kind(item.kind, ["ordinary","fallback","automatic","information","separator","technical"]), "title": hash(item.title), "titleTemplate": hash(item.titleTemplate), "memberSignature": hash(item.memberSignature),
             "memberKeys": (item.memberKeys ?? []).map { Self.snapshotDigest($0) },
             "firstSeenAt": date(item.firstSeenAt), "lastSeenAt": date(item.lastSeenAt), "missingSince": date(item.missingSince)]
        }
        let logicalRows: [[String: Any]] = (logicalNodes ?? []).map { item in
            ["id": item.id.uuidString, "connectionIDs": item.connectionIDs.map(\.uuidString),
             "firstSeenAt": date(item.firstSeenAt), "lastSeenAt": date(item.lastSeenAt), "missingSince": date(item.missingSince),
             "manual": manual(groupManual(item.id))]
        }
        return ["sourceID": sourceID.uuidString, "name": hash(name), "snapshotDigest": hash(lastSnapshotDigest),
                "lastSuccessfulUpdate": date(lastSuccessfulUpdate), "records": occurrenceRows,
                "connections": connectionRows, "providerProfiles": profileRows, "logicalNodes": logicalRows,
                "archivedCount": records.filter { $0.missingSince != nil }.count,
                "identityDiagnosticCount": (identityDiagnostics ?? []).count,
                "identityDiagnosticDigests": (identityDiagnostics ?? []).map { Self.snapshotDigest($0) },
                "logicalIndex": Dictionary(uniqueKeysWithValues: (logicalIndex ?? [:]).map { (Self.snapshotDigest($0.key), $0.value.uuidString) }),
                "encodedStoreBytes": (try? JSONEncoder().encode(self).count) ?? 0]
    }

    // A single uncompressed ZIP member avoids introducing another dependency
    // into the release. Use the same portable ZIP format on every iOS version.
    static func auditZIP(_ payload: Data) throws -> Data {
        guard payload.count <= Int(UInt32.max) - 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        let name = Data("catalog-audit.json".utf8)
        let size = UInt32(payload.count)
        var crc: UInt32 = 0xffffffff
        for byte in payload {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0) }
        }
        crc ^= 0xffffffff
        var output = Data()
        func u16(_ n: UInt16) { var v = n.littleEndian; Swift.withUnsafeBytes(of: &v) { output.append(contentsOf: $0) } }
        func u32(_ n: UInt32) { var v = n.littleEndian; Swift.withUnsafeBytes(of: &v) { output.append(contentsOf: $0) } }
        u32(0x04034b50); u16(20); u16(0); u16(0); u16(0); u16(33)
        u32(crc); u32(size); u32(size); u16(UInt16(name.count)); u16(0)
        output.append(name); output.append(payload)
        let centralOffset = UInt32(output.count)
        u32(0x02014b50); u16(20); u16(20); u16(0); u16(0); u16(0); u16(33)
        u32(crc); u32(size); u32(size); u16(UInt16(name.count)); u16(0); u16(0)
        u16(0); u16(0); u32(0); u32(0); output.append(name)
        let centralSize = UInt32(output.count) - centralOffset
        u32(0x06054b50); u16(0); u16(0); u16(1); u16(1); u32(centralSize); u32(centralOffset); u16(0)
        return output
    }

    static func snapshotDigest(_ raw: String) -> String {
        SHA256.hash(data:Data(raw.utf8)).map { String(format:"%02x",$0) }.joined()
    }

    @MainActor static func legacySourceKey(url: String, pasted: String, variables: [String: String]) throws -> String {
        if !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "pasted" }
        return try LocalGeneratorEngine.cacheKey(url.trimmingCharacters(in: .whitespacesAndNewlines), variables: variables)
    }

    @MainActor static func migrate(sourceID: UUID, url: String, pasted: String, variables: [String: String]) throws {
        let key = sourceID.uuidString
        guard !exists(key) else { return }
        let legacy = try legacySourceKey(url: url, pasted: pasted, variables: variables)
        if exists(legacy) { try load(legacy).save(key) }
    }

    @MainActor static func load(_ key: String) throws -> Self {
        let url = try LocalGeneratorEngine.privateStorageURL("cs01-\(key).json")
        guard FileManager.default.fileExists(atPath: url.path) else { return Self() }
        var store = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        // Reading or migrating a source must preserve its archived documents.
        // Retention is applied only to an accepted fresh refresh transaction.
        if store.exclusionRulesVersion == nil {
            store.migrateExclusionRules()
            try store.save(key)
        }
        return store
    }
    @MainActor static func exists(_ key: String) -> Bool {
        guard let url = try? LocalGeneratorEngine.privateStorageURL("cs01-\(key).json") else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
    @MainActor func save(_ key: String) throws {
        let url = try LocalGeneratorEngine.privateStorageURL("cs01-\(key).json")
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }

    // Keep compact identity and policy indefinitely; only obsolete detailed
    // technical documents are eligible for the 90-day / 20 MB archive budget.
    // The limit is for encoded archive detail payload, not active configuration
    // or the compact identity registry. A future return can still be matched.
    @discardableResult
    mutating func compactArchivedDetails(at date: Date, maxAge: TimeInterval = 90 * 86400,
                                         maxDetailBytes: Int = 20_000_000) -> Bool {
        struct Detail {
            let kind: Int
            let index: Int
            let missing: Date
            let size: Int
        }
        let encoder = JSONEncoder()
        func bytes<T: Encodable>(_ value: T) -> Int { (try? encoder.encode(value).count) ?? 0 }
        var details: [Detail] = []
        for i in records.indices {
            guard let missing = records[i].missingSince, let row = records[i].lastSnapshot,
                  !row.sourceJSON.isEmpty || !row.normalizedJSON.isEmpty || row.effectiveJSON != nil else { continue }
            details.append(.init(kind:0,index:i,missing:missing,size:bytes(row.sourceJSON)+bytes(row.normalizedJSON)+bytes(row.effectiveJSON)))
        }
        for (i, item) in (connections ?? []).enumerated() {
            if let missing = item.missingSince, let doc = item.document {
                details.append(.init(kind:1,index:i,missing:missing,size:bytes(doc)))
            }
        }
        for (i, item) in (providerProfiles ?? []).enumerated() {
            if let missing = item.missingSince, let doc = item.sourceJSON {
                details.append(.init(kind:2,index:i,missing:missing,size:bytes(doc)))
            }
        }
        var total = details.reduce(0) { $0 + $1.size }
        var changed = false
        for detail in details.sorted(by: { a,b in
            if a.missing != b.missing { return a.missing < b.missing }
            if a.kind != b.kind { return a.kind < b.kind }
            return a.index < b.index
        }) {
            guard date.timeIntervalSince(detail.missing) >= maxAge || total > max(0,maxDetailBytes) else { continue }
            switch detail.kind {
            case 0:
                guard var row = records[detail.index].lastSnapshot else { continue }
                var digests = records[detail.index].archivedDocumentDigests ?? [:]
                if !row.sourceJSON.isEmpty { digests["source"] = Self.snapshotDigest(row.sourceJSON) }
                if !row.normalizedJSON.isEmpty { digests["normalized"] = Self.snapshotDigest(row.normalizedJSON) }
                if let effective = row.effectiveJSON { digests["effective"] = Self.snapshotDigest(effective) }
                records[detail.index].archivedDocumentDigests = digests
                records[detail.index].archivedDetailsCompactedAt = date
                row.sourceJSON = ""; row.normalizedJSON = ""; row.effectiveJSON = nil
                records[detail.index].lastSnapshot = row
            case 1: connections?[detail.index].document = nil
            default: providerProfiles?[detail.index].sourceJSON = nil
            }
            total -= detail.size
            changed = true
        }
        return changed
    }

    private static func recent(_ first: Date, at date: Date) -> Bool {
        let age = date.timeIntervalSince(first)
        return age >= 0 && age < 86400
    }
    func logicalFirstSeen(_ row: CS01Row) -> Date? {
        guard let record = record(row) else { return nil }
        return logicalNodes?.first { $0.id == record.logicalID }?.firstSeenAt
            ?? connection(row)?.firstSeenAt ?? record.firstSeenAt
    }
    func isNewLogical(_ row: CS01Row, at date: Date = Date()) -> Bool {
        logicalFirstSeen(row).map { Self.recent($0,at:date) } ?? false
    }
    func noveltyLabel(_ row: CS01Row, variant: Bool, occurrence: Bool, at date: Date = Date()) -> String? {
        guard let record = record(row) else { return nil }
        if occurrence { return Self.recent(record.firstSeenAt,at:date) ? "Новое вхождение" : nil }
        let logicalNew = isNewLogical(row,at:date)
        if logicalNew { return variant ? nil : "Новый узел" }
        if let connection = connection(row), Self.recent(connection.firstSeenAt,at:date) { return "Новый вариант" }
        return nil
    }

    // Profiles use unique evidence, never response order as a permanent ID.
    // Exact keys are accepted only where composition agrees. A changed
    // profile with a unique provider ID or a unique member set may retain
    // its identity across a rename. Ambiguous candidates are kept archived.
    private static func profileTemplate(_ title:String,kind:String) -> String {
        let normalized = kind == "information"
            ? title.replacingOccurrences(of:#"\d+(?:[.,]\d+)?\s*(?:[KMGT]i?B|[КМГТ]Б|байт(?:а|ов)?|%)"#,with:"<quota>",options:[.regularExpression,.caseInsensitive])
            : title
        return snapshotDigest(normalized.trimmingCharacters(in:.whitespacesAndNewlines).lowercased(with:Locale(identifier:"ru_RU")))
    }
    private static func profileKind(_ title:String,rows:[CS01Row]) -> String {
        if rows.contains(where:{ !$0.fallbackRole.isEmpty }) { return "fallback" }
        if !rows.contains(where:{$0.profileTechnical == true}) { return "ordinary" }
        let lower = title.lowercased()
        if lower.contains("осталось трафика") || lower.contains("remaining traffic") { return "information" }
        if lower.contains("белые списки ниже") || lower.contains("white list") && lower.contains("below") { return "separator" }
        if lower.contains("авто выбор") || lower.contains("auto select") || lower.contains("auto choose") { return "automatic" }
        return "technical"
    }
    // B77 did not persist profile UUIDs. Seed only evidence available in its
    // passports; archived occurrences with unknown profile metadata remain
    // historical and are never fabricated as a provider profile.
    private mutating func seedLegacyProfiles() {
        guard providerProfiles == nil else { return }
        var values:[CS01StoredProfile] = []
        let groups = Dictionary(grouping:records.indices.filter { records[$0].lastSnapshot?.profileID != nil },by:{records[$0].lastSnapshot!.profileID!})
        for (key,indices) in groups.sorted(by:{$0.key<$1.key}) {
            let current = indices.filter { records[$0].missingSince == nil }
            let last = indices.map { records[$0].lastSeenAt }.max() ?? .distantPast
            let selected = current.isEmpty ? indices.filter { records[$0].lastSeenAt == last } : current
            let rows = selected.compactMap { records[$0].lastSnapshot }
            guard let first = rows.first else { continue }
            let object = (try? JSONSerialization.jsonObject(with:Data(first.sourceJSON.utf8))) as? [String:Any]
            let meta = object?["providerProfile"] as? [String:Any]
            let title = first.providerProfileName ?? (meta?["remarks"] as? String) ?? first.userFacingName
            let kind = Self.profileKind(title,rows:rows)
            let keys = rows.map { $0.fingerprint + ":" + $0.fallbackRole }
            var pairs: [[String]] = rows.map { row -> [String] in
                [row.fingerprint, row.fallbackRole]
            }
            pairs.sort { lhs, rhs in
                if lhs[0] == rhs[0] { return lhs[1] < rhs[1] }
                return lhs[0] < rhs[0]
            }
            let signature = (try? JSONSerialization.data(withJSONObject:pairs)).map {
                SHA256.hash(data:$0).map { String(format:"%02x",$0) }.joined()
            }
            let provider = rows.count == 1 ? first.providerIdentity : nil
            var item = CS01StoredProfile(matchKey:key,providerIdentity:provider,kind:kind,title:title,titleTemplate:Self.profileTemplate(title,kind:kind),memberSignature:signature,memberKeys:keys,firstSeenAt:indices.map{records[$0].firstSeenAt}.min() ?? last,lastSeenAt:last)
            if current.isEmpty { item.missingSince = indices.compactMap{records[$0].missingSince}.min() }
            for i in indices { records[i].providerProfileID = item.id }
            values.append(item)
        }
        providerProfiles = values
    }

    // Staged mutual-unique matching. Match high-confidence unchanged
    // descriptors first, then use the remaining unmatched candidates.
    // No sequence number or iteration order resolves an ambiguous match.
    mutating func reconcileProfiles(_ profiles: [CS01ProviderProfile], sameSnapshot: Bool, at date: Date) -> [String: UUID] {
        seedLegacyProfiles()
        var stored = providerProfiles ?? []
        let old = stored
        var assignments:[Int:Int] = [:]
        var claimed = Set<Int>()
        func stage(activeOnly: Bool = false, _ predicate:(CS01ProviderProfile,CS01StoredProfile)->Bool) {
            var forward:[Int:[Int]] = [:], reverse:[Int:[Int]] = [:]
            for i in profiles.indices where assignments[i] == nil {
                for j in old.indices where !claimed.contains(j) && (!activeOnly || old[j].missingSince == nil) && predicate(profiles[i],old[j]) {
                    forward[i,default:[]].append(j)
                    reverse[j,default:[]].append(i)
                }
            }
            for (i,options) in forward where options.count == 1 {
                let j = options[0]
                if reverse[j]?.count == 1 { assignments[i] = j; claimed.insert(j) }
            }
        }
        // A historical duplicate must not block an unambiguous currently
        // live profile with the same composition and title. Keep all other
        // archived profiles and their UUIDs; never resolve by title alone.
        if sameSnapshot {
            stage(activeOnly: true) { $0.id == $1.matchKey && $0.memberSignature == $1.memberSignature && $0.kind == $1.kind }
            stage { $0.id == $1.matchKey && $0.memberSignature == $1.memberSignature && $0.kind == $1.kind }
        }
        stage(activeOnly: true) { $0.kind == $1.kind && $0.memberSignature != nil && $0.memberSignature == $1.memberSignature && $0.titleTemplate == $1.titleTemplate }
        stage { incoming,previous in
            guard let id = incoming.providerIdentity, previous.providerIdentity == id, previous.kind == incoming.kind else { return false }
            return profiles.filter { $0.providerIdentity == id }.count == 1 && old.filter { $0.providerIdentity == id }.count == 1
        }
        stage { $0.kind == $1.kind && $0.memberSignature != nil && $0.memberSignature == $1.memberSignature && $0.titleTemplate == $1.titleTemplate }
        stage { $0.kind == $1.kind && $0.memberSignature != nil && $0.memberSignature == $1.memberSignature }
        stage { $0.kind == $1.kind && $0.titleTemplate != nil && $0.titleTemplate == $1.titleTemplate && !Set($0.memberKeys ?? []).isDisjoint(with:Set($1.memberKeys ?? [])) }
        var mapped:[String:UUID] = [:]
        var used = Set<UUID>()
        for i in profiles.indices {
            let profile = profiles[i]
            if let j = assignments[i] {
                stored[j].matchKey = profile.id
                stored[j].providerIdentity = profile.providerIdentity
                stored[j].title = profile.title
                stored[j].titleTemplate = profile.titleTemplate
                stored[j].memberSignature = profile.memberSignature
                stored[j].memberKeys = profile.memberKeys
                stored[j].lastSeenAt = max(stored[j].lastSeenAt,date)
                stored[j].missingSince = nil
                mapped[profile.id] = stored[j].id
                used.insert(stored[j].id)
            } else {
                if old.contains(where:{ previous in
                    previous.kind == profile.kind && (previous.titleTemplate == profile.titleTemplate || !Set(previous.memberKeys ?? []).isDisjoint(with:Set(profile.memberKeys ?? [])))
                }) {
                    identityDiagnostics?.append("Неоднозначный профиль: " + profile.title)
                }
                let item = CS01StoredProfile(matchKey:profile.id,providerIdentity:profile.providerIdentity,kind:profile.kind,title:profile.title,titleTemplate:profile.titleTemplate,memberSignature:profile.memberSignature,memberKeys:profile.memberKeys,firstSeenAt:date,lastSeenAt:date)
                stored.append(item)
                mapped[profile.id] = item.id
                used.insert(item.id)
            }
        }
        for i in stored.indices where !used.contains(stored[i].id) && stored[i].missingSince == nil { stored[i].missingSince = date }
        providerProfiles = stored
        return mapped
    }

    mutating func reconcile(_ rows: [CS01Row], profiles: [CS01ProviderProfile] = [], snapshotDigest: String? = nil, documents: CS01PrivateDocuments? = nil, at date: Date) -> CS01ChangeSummary {
        identityDiagnostics = []
        seedLegacyConnections(at:date)
        let sameSnapshot = snapshotDigest != nil && snapshotDigest == lastSnapshotDigest
        let profileMap = reconcileProfiles(profiles,sameSnapshot:sameSnapshot,at:date)
        lastSnapshotDigest = snapshotDigest
        var result = CS01ChangeSummary()
        var used = Set<UUID>()
        let oldRecords = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        let currentCounts = Dictionary(grouping: rows, by: \.fingerprint)
        let previousCounts = Dictionary(grouping: records, by: \.fingerprint)
        let currentProvider = Dictionary(grouping: rows.compactMap(\.providerIdentity), by: { $0 })
        let previousProvider = Dictionary(grouping: records.compactMap(\.providerIdentity), by: { $0 })
        for row in rows {
            let profile = row.profileID.flatMap { profileMap[$0] }
            let available = records.indices.filter { !used.contains(records[$0].id) }
            // Exact occurrence key is safe for the same snapshot (including
            // historical ambiguous repeats). A new snapshot must establish
            // a unique profile+technical match before transferring policy.
            var candidates = available.filter {
                let previous = records[$0]
                return previous.sourceKey == row.id && previous.fingerprint == row.fingerprint &&
                    (sameSnapshot || previous.providerProfileID == nil || profile == nil || previous.providerProfileID == profile) &&
                    previous.lastSnapshot?.fallbackRole == row.fallbackRole
            }
            if candidates.isEmpty, let profile {
                let peers = rows.filter { $0.profileID == row.profileID && $0.occurrenceMatch == row.occurrenceMatch }
                let matching = available.filter { i in
                    records[i].providerProfileID == profile &&
                    records[i].fingerprint == row.fingerprint &&
                    records[i].lastSnapshot?.occurrenceMatch == row.occurrenceMatch
                }
                if peers.count == 1 && matching.count == 1 { candidates = matching }
                else if !matching.isEmpty { identityDiagnostics?.append("Неоднозначное вхождение: " + row.userFacingName) }
                if candidates.isEmpty {
                    let sameTechnical = available.filter { records[$0].providerProfileID == profile && records[$0].fingerprint == row.fingerprint && records[$0].lastSnapshot?.fallbackRole == row.fallbackRole }
                    let incoming = rows.filter { $0.profileID == row.profileID && $0.fingerprint == row.fingerprint && $0.fallbackRole == row.fallbackRole }
                    if sameTechnical.count == 1 && incoming.count == 1 { candidates = sameTechnical }
                }
            }
            // B103: ProviderProfile UUID can drift while the exact occurrence
            // key, technical fingerprint, occurrence match and role stay
            // unchanged. Only a mutually unique incoming match in the same
            // aggregate source may bypass the old profile UUID. Prefer a
            // single live record over archived duplicates; never merge policy.
            if candidates.count != 1, let match = row.occurrenceMatch, !match.isEmpty {
                let peers = rows.filter { $0.fingerprint == row.fingerprint && $0.occurrenceMatch == match &&
                    $0.fallbackRole == row.fallbackRole && $0.aggregateSourceID == row.aggregateSourceID }
                if peers.count == 1 {
                    let exact = available.filter { i in
                        let previous = records[i]
                        return previous.sourceKey == row.id && previous.fingerprint == row.fingerprint &&
                            previous.lastSnapshot?.occurrenceMatch == match &&
                            previous.lastSnapshot?.fallbackRole == row.fallbackRole &&
                            previous.lastSnapshot?.aggregateSourceID == row.aggregateSourceID
                    }
                    let active = exact.filter { records[$0].missingSince == nil }
                    if active.count == 1 { candidates = active }
                    else if active.isEmpty && exact.count == 1 { candidates = exact }
                }
            }
            if candidates.isEmpty, currentCounts[row.fingerprint]?.count == 1,
               previousCounts[row.fingerprint]?.count == 1 {
                candidates = available.filter { i in
                    let previous = records[i]
                    return previous.fingerprint == row.fingerprint && previous.lastSnapshot?.fallbackRole == row.fallbackRole &&
                        (profile == nil || previous.providerProfileID == nil || previous.providerProfileID == profile)
                }
            }
            if candidates.isEmpty, let provider = row.providerIdentity, currentProvider[provider]?.count == 1, previousProvider[provider]?.count == 1 {
                candidates = records.indices.filter { records[$0].providerIdentity == provider && !used.contains(records[$0].id) && records[$0].lastSnapshot?.fallbackRole == row.fallbackRole }
            }
            if candidates.count == 1, let i = candidates.first {
                if records[i].missingSince != nil {
                    records[i].lastReappearedAt = date
                    records[i].missingSince = nil
                    result.returned += 1
                } else { result.unchanged += 1 }
                if records[i].fingerprint != row.fingerprint { records[i].lastModifiedAt = date; result.changed += 1 }
                records[i].fingerprint = row.fingerprint
                records[i].providerIdentity = row.providerIdentity
                records[i].lastSnapshot = row
                records[i].archivedDetailsCompactedAt = nil
                records[i].providerProfileID = profile ?? records[i].providerProfileID
                records[i].sourceKey = row.id
                records[i].name = row.name
                records[i].lastSeenAt = max(records[i].lastSeenAt, date)
                used.insert(records[i].id)
            } else {
                var new = CS01Record(sourceKey: row.id, fingerprint: row.fingerprint, providerIdentity: row.providerIdentity, name: row.name, firstSeenAt: date, lastSeenAt: date, lastSnapshot: row)
                new.providerProfileID = profile
                records.append(new)
                used.insert(new.id)
                result.added += 1
            }
        }
        for i in records.indices where !used.contains(records[i].id) && records[i].missingSince == nil {
            records[i].missingSince = date
            result.missing += 1
        }
        // Group only explicit provider fallback pairs or confirmed technical
        // families (authenticated endpoint + provider name). Never merge records.
        let grouped = Dictionary(grouping: rows.filter { $0.logicalIdentity != nil }, by: { $0.logicalIdentity! })
        var index = logicalIndex ?? [:]
        var usedGroups = Set<UUID>()
        let currentKeys = Set(grouped.keys)
        let currentByOldGroup = Dictionary(grouping: records.filter { used.contains($0.id) && oldRecords[$0.id] != nil }, by: { oldRecords[$0.id]!.logicalID })
        for (key, group) in grouped.sorted(by: { $0.key < $1.key }) {
            let keys = Set(group.map(\.id))
            let indices = records.indices.filter { keys.contains(records[$0].sourceKey) && used.contains(records[$0].id) }
            let priorIDs = Set(indices.compactMap { oldRecords[records[$0].id]?.logicalID })
            var chosen = index[key]
            if chosen == nil, priorIDs.count == 1, let prior = priorIDs.first,
               !usedGroups.contains(prior),
               currentByOldGroup[prior]?.allSatisfy({ keys.contains($0.sourceKey) }) == true,
               !index.contains(where: { $0.value == prior && currentKeys.contains($0.key) && $0.key != key }) {
                chosen = prior
            }
            let logical = chosen.flatMap { usedGroups.contains($0) ? nil : $0 } ?? UUID()
            index[key] = logical
            usedGroups.insert(logical)
            for i in indices { records[i].logicalID = logical }
        }
        logicalIndex = index
        reconcileConnections(at:date,oldRecords:oldRecords)
        if let documents {
            if var values = connections {
                for i in values.indices where values[i].missingSince == nil {
                    if let document = documents.connections[values[i].fingerprint] { values[i].document = document }
                }
                connections = values
            }
            if var values = providerProfiles {
                for i in values.indices where values[i].missingSince == nil {
                    if let document = documents.profiles[values[i].matchKey] { values[i].sourceJSON = document }
                }
                providerProfiles = values
            }
        }
        lastSuccessfulUpdate = max(lastSuccessfulUpdate ?? .distantPast, date)
        return result
    }

    // One Connection per full raw fingerprint. Preserve old Occurrence UUIDs
    // and assignments; migration does not guess a Connection-wide override.
    private mutating func seedLegacyConnections(at date: Date) {
        guard connections == nil else { return }
        var values: [CS01Connection] = []
        let legacyGroups = Dictionary(grouping:records,by:\.logicalID)
        let groups = Dictionary(grouping:records.indices,by:{ records[$0].fingerprint })
        for (fingerprint,indices) in groups.sorted(by:{$0.key<$1.key}) {
            let representative = indices.first { records[$0].missingSince == nil && records[$0].lastSnapshot?.profileTechnical != true }
                ?? indices.first { records[$0].lastSnapshot?.profileTechnical != true } ?? indices[0]
            let record = records[representative]
            let first = indices.map { records[$0].firstSeenAt }.min() ?? date
            let last = indices.map { records[$0].lastSeenAt }.max() ?? date
            let previousIDs = Set(indices.map{records[$0].logicalID})
            let policies = Set(previousIDs.map{groupManual($0)})
            // A conflicting inherited policy must not expand its scope during
            // migration. Keep each old UUID and old child value, and use a
            // neutral parent for the merged resource until the user resolves it.
            let logical = policies.count > 1 ? UUID() : record.logicalID
            var connection = CS01Connection(fingerprint:fingerprint,logicalID:logical,canonicalName:record.lastSnapshot?.userFacingName ?? record.name,firstSeenAt:first,lastSeenAt:last)
            if indices.allSatisfy({ records[$0].missingSince != nil }) {
                connection.missingSince = indices.compactMap { records[$0].missingSince }.min()
            }
            for i in indices {
                let old = records[i].logicalID
                if old != logical {
                    records[i].legacyLogicalID = old
                    let inherited = groupManual(old)
                    if policies.count > 1 && !inherited.isEmpty { records[i].legacyInherited = inherited }
                    records[i].logicalID = logical
                }
                records[i].connectionID = connection.id
            }
            if policies.count > 1 {
                identityDiagnostics?.append("Конфликт прежних логических групп: " + connection.canonicalName + ". Назначения сохранены на вхождениях.")
            }
            values.append(connection)
        }
        connections = values
        // Even groups that lose every current member during safe migration
        // retain their old UUID, policy and history as archived logical nodes.
        logicalNodes = legacyGroups.map { id,children in
            let linked = values.filter{$0.logicalID == id}
            return CS01LogicalNode(id:id,connectionIDs:linked.map(\.id),firstSeenAt:children.map(\.firstSeenAt).min() ?? date,lastSeenAt:children.map(\.lastSeenAt).max() ?? date,missingSince:linked.contains(where:{$0.missingSince == nil}) ? nil : date)
        }
    }

    private mutating func reconcileConnections(at date: Date,oldRecords:[UUID:CS01Record]) {
        var stored = connections ?? []
        let established = Set(stored.map(\.id))
        var used = Set<UUID>()
        let active = records.indices.filter { records[$0].missingSince == nil }
        let groups = Dictionary(grouping:active,by:{records[$0].fingerprint})
        var assignments:[String:UUID] = [:], family:[UUID:String] = [:]
        var fallbackMembers = Set<UUID>(), primaryMembers = Set<UUID>()
        var providerFamilies: [String: Set<UUID>] = [:]
        for i in active {
            let record = records[i]
            if let row = record.lastSnapshot, row.profileTechnical != true,
               row.logicalRelation == "provider", let key = row.logicalIdentity, let profile = record.providerProfileID {
                providerFamilies[key, default: []].insert(profile)
            }
        }
        for (fingerprint,indices) in groups.sorted(by:{$0.key<$1.key}) {
            let ordinary = indices.filter { records[$0].lastSnapshot?.profileTechnical != true }
            let representative = (ordinary.isEmpty ? indices : ordinary)[0]
            let row = records[representative].lastSnapshot
            let name = row?.connectionName ?? row?.userFacingName ?? records[representative].name
            let exact = stored.indices.filter { stored[$0].fingerprint == fingerprint && !used.contains(stored[$0].id) }
            // Only a uniquely reconciled old Occurrence can carry a changed
            // Connection. Never choose an arbitrary side of a split.
            let prior = Set(indices.compactMap { records[$0].connectionID })
            let carried = stored.indices.filter { i in
                let item = stored[i]
                return prior.contains(item.id) && !used.contains(item.id) && groups[item.fingerprint] == nil &&
                    groups.values.filter { group in group.contains { records[$0].connectionID == item.id } }.count == 1
            }
            let chosen = exact.count == 1 ? exact.first : carried.count == 1 && prior.count == 1 ? carried.first : nil
            let id:UUID
            if let i = chosen {
                if stored[i].fingerprint != fingerprint {
                    var history = stored[i].previousFingerprints ?? []
                    if !history.contains(stored[i].fingerprint) { history.append(stored[i].fingerprint) }
                    stored[i].previousFingerprints = history
                    stored[i].lastModifiedAt = date
                }
                if stored[i].missingSince != nil { stored[i].lastReappearedAt = date }
                stored[i].fingerprint = fingerprint
                stored[i].canonicalName = name
                stored[i].lastSeenAt = max(stored[i].lastSeenAt,date)
                stored[i].missingSince = nil
                id = stored[i].id
            } else {
                if !prior.isEmpty { identityDiagnostics?.append("Неоднозначная смена параметров подключения: " + name) }
                let item = CS01Connection(fingerprint:fingerprint,logicalID:records[representative].logicalID,canonicalName:name,firstSeenAt:indices.map{records[$0].firstSeenAt}.min() ?? date,lastSeenAt:date)
                stored.append(item)
                id = item.id
            }
            assignments[fingerprint] = id
            if row?.logicalRelation == "provider", let profile = records[representative].providerProfileID {
                family[id] = "provider:" + profile.uuidString
            } else if let key = row?.logicalIdentity {
                // A proven alias can refer to an explicit provider family in
                // another source profile. Join only a single stable parent.
                if row?.catalogFallbackRole == "backup", let parents = providerFamilies[key], parents.count == 1,
                   let parent = parents.first {
                    family[id] = "provider:" + parent.uuidString
                } else { family[id] = key }
            }
            if row?.visibleFallbackRole == "backup" { fallbackMembers.insert(id) }
            if row?.visibleFallbackRole == "primary" { primaryMembers.insert(id) }
            used.insert(id)
        }
        // New variants may join exactly one established family. A family
        // conflict cannot move policy from one established group to another.
        var index = logicalIndex ?? [:]
        for (key,ids) in Dictionary(grouping:family.keys,by:{family[$0]!}) {
            let members = stored.indices.filter { ids.contains(stored[$0].id) }
            let oldGroups = Set(members.filter{established.contains(stored[$0].id)}.map{stored[$0].logicalID})
            if oldGroups.count > 1 {
                // Repair an already persisted split only with proven fallback
                // evidence, no unrelated live children and identical (empty)
                // inherited group policies. Never silently broaden a veto or
                // merge conflicting user assignments. Connection and occurrence
                // IDs, their manual overrides and archived groups stay intact.
                let memberIDs = Set(members.map { stored[$0].id })
                let closed = stored.filter { used.contains($0.id) && oldGroups.contains($0.logicalID) }
                    .allSatisfy { memberIDs.contains($0.id) }
                if !fallbackMembers.isDisjoint(with: memberIDs), closed, oldGroups.allSatisfy({ groupManual($0).isEmpty }) {
                    let primary = members.filter { primaryMembers.contains(stored[$0].id) && established.contains(stored[$0].id) }
                        .sorted { stored[$0].firstSeenAt < stored[$1].firstSeenAt }
                    let logical = primary.first.map { stored[$0].logicalID } ?? oldGroups.sorted { $0.uuidString < $1.uuidString }[0]
                    index[key] = logical
                    for i in members { stored[i].logicalID = logical }
                    continue
                }
                identityDiagnostics?.append("Неоднозначный логический узел: " + (members.first.map{stored[$0].canonicalName} ?? ""))
                for i in members where !established.contains(stored[i].id) { stored[i].logicalID = UUID() }
                continue
            }
            let logical = oldGroups.first ?? index[key] ?? members.first.map { stored[$0].logicalID } ?? UUID()
            index[key] = logical
            for i in members where !established.contains(stored[i].id) { stored[i].logicalID = logical }
        }
        logicalIndex = index
        for (fingerprint,indices) in groups {
            guard let id = assignments[fingerprint], let connection = stored.first(where:{$0.id==id}) else { continue }
            for i in indices {
                let previous = oldRecords[records[i].id]?.logicalID
                if let previous, previous != connection.logicalID, records[i].legacyInherited == nil {
                    let inherited = groupManual(previous)
                    if !inherited.isEmpty {
                        records[i].legacyLogicalID = previous
                        records[i].legacyInherited = inherited
                        identityDiagnostics?.append("Сохранены прежние назначения вхождения: " + records[i].name)
                    }
                }
                records[i].logicalID = connection.logicalID
                records[i].connectionID = id
            }
        }
        for i in stored.indices where !used.contains(stored[i].id) && stored[i].missingSince == nil { stored[i].missingSince = date }
        connections = stored
        var logical = logicalNodes ?? []
        let childrenByGroup = Dictionary(grouping:stored,by:\.logicalID)
        for (id,children) in childrenByGroup {
            let activeChildren = children.filter { $0.missingSince == nil }
            let memberIDs = children.map(\.id).sorted { $0.uuidString < $1.uuidString }
            if let i = logical.firstIndex(where:{$0.id==id}) {
                logical[i].connectionIDs = memberIDs
                if !activeChildren.isEmpty { logical[i].lastSeenAt = max(logical[i].lastSeenAt,date); logical[i].missingSince = nil }
                else if logical[i].missingSince == nil { logical[i].missingSince = date }
            } else {
                logical.append(CS01LogicalNode(id:id,connectionIDs:memberIDs,firstSeenAt:children.map(\.firstSeenAt).min() ?? date,lastSeenAt:children.map(\.lastSeenAt).max() ?? date,missingSince:activeChildren.isEmpty ? date : nil))
            }
        }
        for i in logical.indices where childrenByGroup[logical[i].id] == nil {
            logical[i].connectionIDs = []
            if logical[i].missingSince == nil { logical[i].missingSince = date }
        }
        logicalNodes = logical
    }
    func connection(_ row: CS01Row) -> CS01Connection? {
        guard let id = record(row)?.connectionID else { return nil }
        return connections?.first { $0.id == id }
    }
    mutating func setConnectionManual(_ value: CS01Override, for row: CS01Row) {
        guard let id = record(row)?.connectionID, var values = connections,
              let i = values.firstIndex(where: { $0.id == id }) else { return }
        values[i].manual = value
        connections = values
    }
    mutating func updatePassports(_ rows: [CS01Row]) {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id,$0) })
        for i in records.indices where records[i].missingSince == nil {
            if let row = byID[records[i].sourceKey] { records[i].lastSnapshot = row }
        }
    }
    func record(_ row: CS01Row) -> CS01Record? {
        records.first { $0.sourceKey == row.id && $0.missingSince == nil }
    }
    mutating func setManual(_ value: CS01Override, for row: CS01Row) {
        if let i = records.firstIndex(where: { $0.sourceKey == row.id && $0.missingSince == nil }) { records[i].manual = value }
    }
    mutating func clearLegacyInheritance(for row: CS01Row) {
        if let i = records.firstIndex(where: { $0.sourceKey == row.id && $0.missingSince == nil }) { records[i].legacyInherited = nil }
    }
    func groupManual(_ id: UUID) -> CS01Override { logicalPolicies?[id.uuidString] ?? .init() }
    mutating func setGroupManual(_ value: CS01Override, for id: UUID) {
        var policies = logicalPolicies ?? [:]
        policies[id.uuidString] = value.isEmpty ? nil : value
        logicalPolicies = policies
    }
    // Availability is a hard veto at every ancestor. Classification and
    // labels are inherited independently; the closest explicit value wins.
    private static func mergeManual(_ parent: CS01Override, _ child: CS01Override) -> CS01Override {
        let denied = Set(child.excludedLabels ?? [])
        let added = Set(child.labels).subtracting(denied)
        let labels = Set(parent.labels).subtracting(denied).union(added)
        let exclusions = Set(parent.excludedLabels ?? []).subtracting(added).union(denied)
        return CS01Override(enabled: parent.enabled == false || child.enabled == false ? false : child.enabled ?? parent.enabled,
            white:child.white ?? parent.white,russia:child.russia ?? parent.russia,gemini:child.gemini ?? parent.gemini,claude:child.claude ?? parent.claude,
            labels:Array(labels).sorted(),excludedLabels:Array(exclusions).sorted(),priority:child.priority ?? parent.priority)
    }
    func effectiveManual(_ record: CS01Record) -> CS01Override {
        let connection = connections?.first { $0.id == record.connectionID }?.manual ?? .init()
        return Self.mergeManual(Self.mergeManual(Self.mergeManual(groupManual(record.logicalID),connection),record.legacyInherited ?? .init()),record.manual)
    }
    private var topologyIdentityRefs: [String: [String]]? {
        guard let topology, !topology.isEmpty else { return nil }
        let refs = Set(topology.groups.flatMap(\.members).filter { $0.kind == "connection" || $0.kind == "logical" }.map(\.stableKey))
        var result: [String: [String]] = [:]
        for record in records where record.missingSince == nil {
            let keys = ["logical:" + record.logicalID.uuidString] + (record.connectionID.map { ["connection:" + $0.uuidString] } ?? [])
            for key in keys where refs.contains(key) { result[key, default: []].append(record.sourceKey) }
        }
        return result.mapValues { Array(Set($0)).sorted() }
    }
    var policy: CS01Policy {
        var mapped: [String: CS01Override] = [:]
        for record in records where record.missingSince == nil {
            let manual = effectiveManual(record)
            if !manual.isEmpty { mapped[record.sourceKey] = manual }
        }
        return CS01Policy(criteria: criteria, filters: filters, overrides: mapped, services: services, topology: topology, identityRefs: topologyIdentityRefs, presetSelections: presetSelections, addressGroups: addressGroups, resources: resources, graphEdits: graphEdits)
    }
    var policySignature: String {
        var manual = Dictionary(uniqueKeysWithValues: records.filter { !$0.manual.isEmpty }.map { ($0.id.uuidString, $0.manual) })
        for (key, value) in logicalPolicies ?? [:] where !value.isEmpty { manual["logical:" + key] = value }
        for record in records {
            if let legacy = record.legacyInherited, !legacy.isEmpty { manual["legacy:" + record.id.uuidString] = legacy }
        }
        for connection in connections ?? [] where !connection.manual.isEmpty { manual["connection:" + connection.id.uuidString] = connection.manual }
        let p = CS01Policy(criteria: criteria, filters: filters, overrides: manual, services: services, topology: topology, identityRefs: topologyIdentityRefs, presetSelections: presetSelections, addressGroups: addressGroups, resources: resources, graphEdits: graphEdits)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(p).base64EncodedString()) ?? ""
    }
    // Older custom exclusion lists still had unconditional service markers
    // applied by the compiler. Preserve them once, then make them editable.
    mutating func migrateExclusionRules() {
        guard exclusionRulesVersion == nil else { return }
        if let previous = criteria["exclude"] {
            criteria["exclude"] = previous + Self.serviceExclusionDefaults()
        }
        exclusionRulesVersion = 1
    }
    private static func serviceExclusionDefaults() -> [CS01Rule] {
        ["выбор", "авто выбор", "автовыбор", "осталось"].map { CS01Rule(value: $0, exclusionScope: "all") }
            + ["список", "списки"].map { CS01Rule(value: $0, exclusionScope: "nonWhite") }
    }
    mutating func reset() {
        exclusionRulesVersion = 1
        criteria = [:]; filters = []; categoryPriority = [:]; logicalPolicies = [:]
        for i in records.indices { records[i].manual = CS01Override(); records[i].legacyInherited = nil }
        if var values = connections {
            for i in values.indices { values[i].manual = CS01Override() }
            connections = values
        }
    }
    static func defaults(_ key: String, variables: [String: String]) -> [CS01Rule] {
        let mapping: [String: (String, String)] = [
            "white": ("WHITELIST_NODE_NAME_PARTS", "белый"), "russia": ("RUSSIA_CHAIN_NODE_NAME_PARTS", "Россия"),
            "gemini": ("GEMINI_NODES", ""), "claude": ("CLAUDE_NODES", ""), "exclude": ("EXCLUDED_NODE_NAME_PARTS", "Россия")
        ]
        guard let pair = mapping[key] else { return [] }
        let value = key == "gemini" ? CS01Settings.geminiNameParts(variables[pair.0]) : key == "claude" ? CS01Settings.claudeNameParts(variables[pair.0]) : (variables[pair.0] ?? pair.1)
        let parts = value.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if key == "exclude" {
            return parts.map { CS01Rule(value: $0, exclusionScope: "nonRussia") }
                + serviceExclusionDefaults()
        }
        return parts.map { CS01Rule(value: $0) }
    }
}
#endif
