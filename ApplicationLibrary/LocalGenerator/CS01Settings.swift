#if os(iOS)
import Foundation

// Settings for fetching a source and its UUID are independent of cache keys.
struct CS01SourceDescriptor: Codable, Identifiable, Hashable {
    var id: UUID
    var url: String
    var pasted: String
    var fetch: [String: String]
}
struct CS01Settings: Codable {
    var sourceID: UUID = UUID()
    var subscriptionURL = ""
    var pastedSubscription: String? = nil
    var query: [String: String] = ["white":"true"]
    var variables: [String: String] = ["EXCLUDED_NODE_NAME_PARTS":"Россия","WHITELIST_NODE_NAME_PARTS":"белый","RUSSIA_CHAIN_NODE_NAME_PARTS":"Россия"]
    var profileName = "Локальный VPN"
    var otherSources: [CS01SourceDescriptor] = []
    enum CodingKeys: String, CodingKey { case sourceID, subscriptionURL, pastedSubscription, query, variables, profileName, otherSources }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sourceID = try c.decodeIfPresent(UUID.self, forKey: .sourceID) ?? UUID()
        subscriptionURL = try c.decode(String.self, forKey: .subscriptionURL)
        pastedSubscription = try c.decodeIfPresent(String.self, forKey: .pastedSubscription)
        query = try c.decode([String:String].self, forKey: .query)
        variables = try c.decode([String:String].self, forKey: .variables)
        profileName = try c.decode(String.self, forKey: .profileName)
        otherSources = try c.decodeIfPresent([CS01SourceDescriptor].self, forKey: .otherSources) ?? []
    }
    var active: CS01SourceDescriptor {
        CS01SourceDescriptor(id: sourceID, url: subscriptionURL, pasted: pastedSubscription ?? "", fetch: variables.filter { $0.key.hasPrefix("SUBSCRIPTION_") })
    }
    mutating func select(_ source: CS01SourceDescriptor) {
        let old = active
        otherSources.removeAll { $0.id == source.id || $0.id == old.id }
        if !old.url.isEmpty || !old.pasted.isEmpty { otherSources.append(old) }
        sourceID = source.id
        subscriptionURL = source.url
        pastedSubscription = source.pasted
        variables = variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }
        variables.merge(source.fetch) { _, new in new }
    }
    mutating func newSource() { select(CS01SourceDescriptor(id: UUID(), url: "", pasted: "", fetch: [:])) }
    @MainActor static func load() throws -> Self {
        let file = try LocalGeneratorEngine.privateStorageURL("settings.json")
        guard FileManager.default.fileExists(atPath: file.path) else {
            let new = Self(); try new.save(); return new
        }
        let data = try Data(contentsOf: file)
        let settings = try JSONDecoder().decode(Self.self, from: data)
        let old = try JSONSerialization.jsonObject(with: data) as? [String:Any]
        if old?["sourceID"] == nil {
            try CS01Store.migrate(sourceID: settings.sourceID, url: settings.subscriptionURL, pasted: settings.pastedSubscription ?? "", variables: settings.variables)
            try settings.save()
        }
        return settings
    }
    @MainActor func save() throws {
        try JSONEncoder().encode(self).write(to: LocalGeneratorEngine.privateStorageURL("settings.json"), options: [.atomic,.completeFileProtection])
    }
}
#endif
