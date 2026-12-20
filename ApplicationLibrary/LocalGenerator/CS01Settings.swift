#if os(iOS)
import Foundation

// Settings for fetching a source and its UUID are independent of cache keys.
struct CS01SourceDescriptor: Codable, Identifiable, Hashable {
    var id: UUID
    var url: String
    var pasted: String
    var fetch: [String: String]
    var aggregateSources: [UUID]? = nil
}
struct CS01Settings: Codable {
    var sourceID: UUID = UUID()
    var subscriptionURL = ""
    var pastedSubscription: String? = nil
    var query: [String: String] = ["white":"true"]
    var variables: [String: String] = ["EXCLUDED_NODE_NAME_PARTS":"Россия","WHITELIST_NODE_NAME_PARTS":"белый","RUSSIA_CHAIN_NODE_NAME_PARTS":"Россия","GEMINI_NODES":"Gemini","CLAUDE_NODES":"Claude"]
    var profileName = "Локальный VPN"
    var otherSources: [CS01SourceDescriptor] = []
    var aggregateSources: [UUID]? = nil
    enum CodingKeys: String, CodingKey { case sourceID, subscriptionURL, pastedSubscription, query, variables, profileName, otherSources, aggregateSources }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceID = try c.decodeIfPresent(UUID.self, forKey: .sourceID) ?? UUID()
        subscriptionURL = try c.decode(String.self, forKey: .subscriptionURL)
        pastedSubscription = try c.decodeIfPresent(String.self, forKey: .pastedSubscription)
        query = try c.decode([String:String].self, forKey: .query)
        query.removeValue(forKey: "lx40")
        variables = try c.decode([String:String].self, forKey: .variables)
        profileName = try c.decode(String.self, forKey: .profileName)
        otherSources = try c.decodeIfPresent([CS01SourceDescriptor].self, forKey: .otherSources) ?? []
        aggregateSources = try c.decodeIfPresent([UUID].self, forKey: .aggregateSources)
    }
    // The inherited name-part list must not turn arbitrary node numbers into
    // Gemini assignments. Explicit per-source policy rules remain untouched.
    static func geminiNameParts(_ raw: String?) -> String {
        let parts = (raw ?? "").split(separator: "|").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !$0.isEmpty && $0.range(of: #"^#?\s*[0-9]+[a-zA-Z]?$"#, options: .regularExpression) == nil
        }
        return parts.isEmpty ? "Gemini" : parts.joined(separator: "|")
    }

    // SVC-001: CLAUDE_NODES follows the same literal name-parts contract.
    static func claudeNameParts(_ raw: String?) -> String {
        let parts = (raw ?? "").split(separator: "|").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
            !$0.isEmpty && $0.range(of: #"^#?\s*[0-9]+[a-zA-Z]?$"#, options: .regularExpression) == nil
        }
        return parts.isEmpty ? "Claude" : parts.joined(separator: "|")
    }
    var active: CS01SourceDescriptor {
        CS01SourceDescriptor(id: sourceID, url: subscriptionURL, pasted: pastedSubscription ?? "", fetch: variables.filter { $0.key.hasPrefix("SUBSCRIPTION_") }, aggregateSources: aggregateSources)
    }
    @MainActor mutating func select(_ source: CS01SourceDescriptor) {
        guard source.id != sourceID else { return }
        let old = active
        otherSources.removeAll { $0.id == source.id || $0.id == old.id }
        if !old.url.isEmpty || !old.pasted.isEmpty || CS01Store.exists(old.id.uuidString) { otherSources.append(old) }
        sourceID = source.id
        aggregateSources = source.aggregateSources
        subscriptionURL = source.url
        pastedSubscription = source.pasted
        variables = variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }
        variables.merge(source.fetch) { _, new in new }
    }
    // Removing an active source must not use select(), which archives the old source.
    @MainActor mutating func removeSource(_ id: UUID) -> CS01SourceDescriptor? {
        guard !([active] + otherSources).contains(where: { $0.aggregateSources?.contains(id) == true }) else { return nil }
        if sourceID != id {
            guard let removed = otherSources.first(where: { $0.id == id }) else { return nil }
            otherSources.removeAll { $0.id == id }
            return removed
        }
        let removed = active
        otherSources.removeAll { $0.id == id }
        let replacement = otherSources.first ?? CS01SourceDescriptor(id: UUID(), url: "", pasted: "", fetch: [:])
        otherSources.removeAll { $0.id == replacement.id }
        sourceID = replacement.id
        aggregateSources = replacement.aggregateSources
        subscriptionURL = replacement.url
        pastedSubscription = replacement.pasted
        variables = variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }
        variables.merge(replacement.fetch) { _, new in new }
        return removed
    }

    // Call after the registry has been saved. Never touch VPN profiles or
    // UUID-scoped files belonging to another source.
    @MainActor func purgeRemovedSource(_ removed: CS01SourceDescriptor) throws {
        let remaining = [active] + otherSources
        guard !remaining.contains(where: { $0.id == removed.id }) else { return }
        let fm = FileManager.default
        func remove(_ filename: String) throws {
            let file = try LocalGeneratorEngine.privateStorageURL(filename)
            if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
        }
        // Legacy network caches may be shared by sources using identical URL/headers.
        // Purge only a provably unshared current key; never guess at orphaned legacy files.
        let url = removed.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !url.isEmpty {
            let key = try LocalGeneratorEngine.cacheKey(url, variables: removed.fetch)
            let remainingKeys = try remaining.filter { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.map {
                try LocalGeneratorEngine.cacheKey($0.url.trimmingCharacters(in: .whitespacesAndNewlines), variables: $0.fetch)
            }
            if !remainingKeys.contains(key) {
                try remove("source-\(key).json")
                let file = try LocalGeneratorEngine.privateStorageURL("source.json")
                if let data = try? Data(contentsOf: file),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   object["key"] as? String == key {
                    try remove("source.json")
                }
            }
        }
        for prefix in ["cs01-", "snapshot-", "graph-"] {
            try remove(prefix + removed.id.uuidString + ".json")
        }
    }

    @MainActor mutating func newSource() { select(CS01SourceDescriptor(id: UUID(), url: "", pasted: "", fetch: [:])) }
    @MainActor static func load() throws -> Self {
        let file = try LocalGeneratorEngine.privateStorageURL("settings.json")
        guard FileManager.default.fileExists(atPath: file.path) else {
            let new = Self(); try new.save(); return new
        }
        let data = try Data(contentsOf: file)
        var settings = try JSONDecoder().decode(Self.self, from: data)
        let old = try JSONSerialization.jsonObject(with: data) as? [String:Any]
        if old?["sourceID"] == nil {
            let activeLegacy = try CS01Store.legacySourceKey(url:settings.subscriptionURL,pasted:settings.pastedSubscription ?? "",variables:settings.variables)
            try CS01Store.migrate(sourceID: settings.sourceID, url: settings.subscriptionURL, pasted: settings.pastedSubscription ?? "", variables: settings.variables)
            _ = try LocalGeneratorEngine.migrateLegacySnapshot(activeLegacy,sourceID:settings.sourceID)
            // The previous release could create orphan policies when request
            // headers changed. Preserve each separately; hashes cannot prove
            // that two sources share an identity.
            let directory = file.deletingLastPathComponent()
            for entry in try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) {
                let filename = entry.lastPathComponent
                guard filename.hasPrefix("cs01-"),filename.hasSuffix(".json") else { continue }
                let key = String(filename.dropFirst(5).dropLast(5))
                let legacy = key == "pasted" || (key.count == 64 && key.allSatisfy { $0.isHexDigit })
                guard legacy,key != activeLegacy else { continue }
                let id = UUID()
                var store = try CS01Store.load(key)
                store.name += " · восстановлен"
                try store.save(id.uuidString)
                let body = try LocalGeneratorEngine.migrateLegacySnapshot(key,sourceID:id) ?? ""
                settings.otherSources.append(CS01SourceDescriptor(id:id,url:"",pasted:body,fetch:[:]))
            }
            try settings.save()
        }
        settings.variables["GEMINI_NODES"] = geminiNameParts(settings.variables["GEMINI_NODES"])
        settings.variables["CLAUDE_NODES"] = claudeNameParts(settings.variables["CLAUDE_NODES"])
        return settings
    }
    @MainActor func save() throws {
        try JSONEncoder().encode(self).write(to: LocalGeneratorEngine.privateStorageURL("settings.json"), options: [.atomic,.completeFileProtection])
    }

    // CORP-001: mirror the "Корпоративный VPN" checkbox of the local
    // generator settings exactly: on is "true", off is "false" or absent.
    var corpEnabled: Bool { query["corp"] == "true" }

    func withCorp(_ enabled: Bool) -> CS01Settings {
        var copy = self
        copy.query["corp"] = enabled ? "true" : "false"
        return copy
    }
}
#endif
