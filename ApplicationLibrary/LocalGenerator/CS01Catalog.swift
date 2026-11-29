#if os(iOS)
import Foundation
import CryptoKit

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
    var labels: [String] = []
    var excludedLabels: [String]? = nil
    var priority: Int?
    var isEmpty: Bool {
        enabled == nil && white == nil && russia == nil && gemini == nil && labels.isEmpty && (excludedLabels ?? []).isEmpty && priority == nil
    }
}

struct CS01Policy: Codable, Hashable {
    var criteria: [String: [CS01Rule]] = [:]
    var filters: [CS01Rule] = []
    var overrides: [String: CS01Override] = [:]
    var isEmpty: Bool { criteria.isEmpty && filters.isEmpty && overrides.values.allSatisfy(\.isEmpty) }
}

struct CS01ProviderProfile: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let kind: String
    let technical: Bool
    let memberIDs: [String]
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
    let protocolName: String
    let transport: String
    let security: String
    let server: String
    let port: Int
    let sni: String
    let white: Bool
    let russia: Bool
    let gemini: Bool
    let autoWhite: Bool
    let autoRussia: Bool
    let autoGemini: Bool
    let available: Bool
    let reason: String
    let logicalName: String
    let fallbackRole: String
    let sourceJSON: String
    let normalizedJSON: String
    let effectiveJSON: String?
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
    var isBase: Bool { allowed && !white && !russia && profileTechnical != true }
    var technicallySupported: Bool { supported ?? (reason != "unsupported_node") }
    var eligible: Bool { profileEligible ?? (technicallySupported && !["white_disabled","russia_transport_only","no_xhttp","dedup","provider_duplicate"].contains(reason)) }
    var statusText: String {
        if !allowed { return Self.describe(userReason ?? reason) }
        if !technicallySupported { return Self.describe(supportReason ?? reason) }
        if !eligible { return Self.describe(profileReason ?? reason) }
        return "Разрешён"
    }
    enum CodingKeys: String, CodingKey {
        case id, fingerprint, providerIdentity, logicalIdentity, country, features, name, displayName, sourceIdentifier, protocolName = "protocol"
        case profileID, profileTechnical
        case transport, security, server, port, sni, white, russia, gemini
        case autoWhite, autoRussia, autoGemini, available, reason, logicalName, fallbackRole, sourceJSON, normalizedJSON, effectiveJSON
        case present, userAllowed, userReason, exclusionMatched, supported, supportReason, profileEligible, profileReason, included, logicalRelation, labels
    }
    var reasonText: String { Self.describe(reason) }
    static func describe(_ reason: String) -> String {
        switch reason {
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
    static func signature(raw: String, env: [String:String], query: [String:String], policy: CS01Policy) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try JSONSerialization.data(withJSONObject: [
            "source":raw, "env":env, "query":query,
            "policy":try JSONSerialization.jsonObject(with:encoder.encode(policy))
        ],options:[.sortedKeys])
        return SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined()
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

    // Only exact, unambiguous technical identities are carried between snapshots.
    // Identical occurrences are scoped to the exact source body by the parser.
    mutating func reconcile(_ rows: [CS01Row], at date: Date) -> CS01ChangeSummary {
        var result = CS01ChangeSummary()
        var used = Set<UUID>()
        let oldRecords = Dictionary(uniqueKeysWithValues: records.map { ($0.id, $0) })
        let currentCounts = Dictionary(grouping: rows, by: \.fingerprint)
        let previousCounts = Dictionary(grouping: records, by: \.fingerprint)
        let currentProvider = Dictionary(grouping: rows.compactMap(\.providerIdentity), by: { $0 })
        let previousProvider = Dictionary(grouping: records.compactMap(\.providerIdentity), by: { $0 })
        for row in rows {
            var candidates = records.indices.filter { records[$0].sourceKey == row.id && !used.contains(records[$0].id) }
            if candidates.isEmpty, currentCounts[row.fingerprint]?.count == 1,
               previousCounts[row.fingerprint]?.count == 1 {
                candidates = records.indices.filter { records[$0].fingerprint == row.fingerprint && !used.contains(records[$0].id) }
            }
            if candidates.isEmpty, let provider = row.providerIdentity, currentProvider[provider]?.count == 1, previousProvider[provider]?.count == 1 {
                candidates = records.indices.filter { records[$0].providerIdentity == provider && !used.contains(records[$0].id) }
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
                records[i].sourceKey = row.id
                records[i].name = row.name
                records[i].lastSeenAt = max(records[i].lastSeenAt, date)
                used.insert(records[i].id)
            } else {
                let new = CS01Record(sourceKey: row.id, fingerprint: row.fingerprint, providerIdentity: row.providerIdentity, name: row.name, firstSeenAt: date, lastSeenAt: date, lastSnapshot: row)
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
        lastSuccessfulUpdate = max(lastSuccessfulUpdate ?? .distantPast, date)
        return result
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
    func groupManual(_ id: UUID) -> CS01Override { logicalPolicies?[id.uuidString] ?? .init() }
    mutating func setGroupManual(_ value: CS01Override, for id: UUID) {
        var policies = logicalPolicies ?? [:]
        policies[id.uuidString] = value.isEmpty ? nil : value
        logicalPolicies = policies
    }
    func effectiveManual(_ record: CS01Record) -> CS01Override {
        let group = groupManual(record.logicalID), own = record.manual
        return CS01Override(enabled: group.enabled == false ? false : own.enabled ?? group.enabled, white: own.white ?? group.white, russia: own.russia ?? group.russia, gemini: own.gemini ?? group.gemini, labels: Array(Set(group.labels + own.labels)).sorted(), excludedLabels: Array(Set((group.excludedLabels ?? []) + (own.excludedLabels ?? []))).sorted(), priority: own.priority ?? group.priority)
    }
    var policy: CS01Policy {
        var mapped: [String: CS01Override] = [:]
        for record in records where record.missingSince == nil {
            let manual = effectiveManual(record)
            if !manual.isEmpty { mapped[record.sourceKey] = manual }
        }
        return CS01Policy(criteria: criteria, filters: filters, overrides: mapped)
    }
    var policySignature: String {
        var manual = Dictionary(uniqueKeysWithValues: records.filter { !$0.manual.isEmpty }.map { ($0.id.uuidString, $0.manual) })
        for (key, value) in logicalPolicies ?? [:] where !value.isEmpty { manual["logical:" + key] = value }
        let p = CS01Policy(criteria: criteria, filters: filters, overrides: manual)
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
        for i in records.indices { records[i].manual = CS01Override() }
    }
    static func defaults(_ key: String, variables: [String: String]) -> [CS01Rule] {
        let mapping: [String: (String, String)] = [
            "white": ("WHITELIST_NODE_NAME_PARTS", "белый"), "russia": ("RUSSIA_CHAIN_NODE_NAME_PARTS", "Россия"),
            "gemini": ("GEMINI_NODES", ""), "exclude": ("EXCLUDED_NODE_NAME_PARTS", "Россия")
        ]
        guard let pair = mapping[key] else { return [] }
        let value = key == "gemini" ? CS01Settings.geminiNameParts(variables[pair.0]) : (variables[pair.0] ?? pair.1)
        let parts = value.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if key == "exclude" {
            return parts.map { CS01Rule(value: $0, exclusionScope: "nonRussia") }
                + serviceExclusionDefaults()
        }
        return parts.map { CS01Rule(value: $0) }
    }
}
#endif
