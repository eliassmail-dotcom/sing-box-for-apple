import Foundation
import CoreFoundation
import CryptoKit

public extension Notification.Name {
    static let lxResilienceSettingsChanged = Notification.Name("lxResilienceSettingsChanged")
}

// Configurable per-profile LX overrides. Remote subscription files are never modified.
public struct LXURLTestOverride: Codable, Equatable {
    public var mode: String = "profile"
    public var pool: Int = 3
    public var poolTolerance: Int = 0
    public var sticky: Bool = true
    public init() {}
}

/// Presets do not alter node pools, routes, DNS, selector interruption or the
/// source health URLs. They tune only the existing LX reliability controls.
public enum LXResiliencePreset: String, CaseIterable {
    case custom, economy, balance, antiblock
}

public struct LXProfileSettings: Codable, Equatable {
    // Common mode for every URLTest group inside this profile.
    // Per-group entries take precedence, including an explicit "profile" opt-out.
    public var urlTestDefault = LXURLTestOverride()
    public var urlTests: [String: LXURLTestOverride] = [:]
    public var dnsGroups: [String: String] = [:]
    public var wgIdle: String = "profile"

    // Optional overrides distinguish "inherit from source profile" from an
    // explicit on/off. Numeric values remain separate from the enable policy.
    public var adaptiveTolerancePercent: Int = 0
    public var adaptiveToleranceOverride: Bool? = nil
    public var minHoldSeconds: Int = 0
    public var minHoldOverride: Bool? = nil
    public var probeURLs: String = ""
    public var passiveGuardOverride: Bool? = nil
    public var geminiChainsOverride: Bool? = nil

    // Source-compatible convenience properties for existing call sites.
    // Setting either to false is an explicit opt-out; a fresh profile remains nil.
    public var adaptiveToleranceEnabled: Bool {
        get { adaptiveToleranceOverride ?? (adaptiveTolerancePercent > 0) }
        set { adaptiveToleranceOverride = newValue }
    }
    public var minHoldEnabled: Bool {
        get { minHoldOverride ?? (minHoldSeconds > 0) }
        set { minHoldOverride = newValue }
    }
    public var passiveGuardEnabled: Bool {
        get { passiveGuardOverride ?? false }
        set { passiveGuardOverride = newValue }
    }
    public var geminiChainsEnabled: Bool {
        get { geminiChainsOverride ?? false }
        set { geminiChainsOverride = newValue }
    }

    public mutating func applyResiliencePreset(_ name: String) {
        resiliencePreset = name
        switch LXResiliencePreset(rawValue: name) ?? .custom {
        case .custom:
            break
        case .economy:
            adaptiveTolerancePercent = 0
            adaptiveToleranceOverride = false
            minHoldSeconds = 60
            minHoldOverride = true
            passiveGuardOverride = false
        case .balance:
            adaptiveTolerancePercent = 20
            adaptiveToleranceOverride = true
            minHoldSeconds = 30
            minHoldOverride = true
            passiveGuardOverride = false
        case .antiblock:
            adaptiveTolerancePercent = 35
            adaptiveToleranceOverride = true
            minHoldSeconds = 10
            minHoldOverride = true
            passiveGuardOverride = true
        }
        // Preserve Gemini Chains, probeURLs, URLTest mode, DNS, priorities and interrupt flag.
    }

    /// Existing saved settings are treated as Custom, never silently migrated.
    public var resiliencePreset: String = LXResiliencePreset.custom.rawValue

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case urlTestDefault, urlTests, dnsGroups, wgIdle
        case adaptiveTolerancePercent, minHoldSeconds, probeURLs, resiliencePreset
        case adaptiveToleranceOverride, minHoldOverride, passiveGuardOverride, geminiChainsOverride
        // Legacy keys from builds before tri-state inheritance.
        case passiveGuardEnabled, geminiChainsEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        urlTestDefault = try container.decodeIfPresent(LXURLTestOverride.self, forKey: .urlTestDefault) ?? LXURLTestOverride()
        urlTests = try container.decodeIfPresent([String: LXURLTestOverride].self, forKey: .urlTests) ?? [:]
        dnsGroups = try container.decodeIfPresent([String: String].self, forKey: .dnsGroups) ?? [:]
        wgIdle = try container.decodeIfPresent(String.self, forKey: .wgIdle) ?? "profile"
        adaptiveTolerancePercent = try container.decodeIfPresent(Int.self, forKey: .adaptiveTolerancePercent) ?? 0
        minHoldSeconds = try container.decodeIfPresent(Int.self, forKey: .minHoldSeconds) ?? 0
        probeURLs = try container.decodeIfPresent(String.self, forKey: .probeURLs) ?? ""
        resiliencePreset = try container.decodeIfPresent(String.self, forKey: .resiliencePreset) ?? LXResiliencePreset.custom.rawValue

        if container.contains(.adaptiveToleranceOverride) {
            adaptiveToleranceOverride = try container.decodeIfPresent(Bool.self, forKey: .adaptiveToleranceOverride)
        } else {
            adaptiveToleranceOverride = adaptiveTolerancePercent > 0 ? true : nil
        }
        if container.contains(.minHoldOverride) {
            minHoldOverride = try container.decodeIfPresent(Bool.self, forKey: .minHoldOverride)
        } else {
            minHoldOverride = minHoldSeconds > 0 ? true : nil
        }
        if container.contains(.passiveGuardOverride) {
            passiveGuardOverride = try container.decodeIfPresent(Bool.self, forKey: .passiveGuardOverride)
        } else {
            passiveGuardOverride = (try container.decodeIfPresent(Bool.self, forKey: .passiveGuardEnabled) ?? false) ? true : nil
        }
        if container.contains(.geminiChainsOverride) {
            geminiChainsOverride = try container.decodeIfPresent(Bool.self, forKey: .geminiChainsOverride)
        } else {
            geminiChainsOverride = (try container.decodeIfPresent(Bool.self, forKey: .geminiChainsEnabled) ?? false) ? true : nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(urlTestDefault, forKey: .urlTestDefault)
        try container.encode(urlTests, forKey: .urlTests)
        try container.encode(dnsGroups, forKey: .dnsGroups)
        try container.encode(wgIdle, forKey: .wgIdle)
        try container.encode(adaptiveTolerancePercent, forKey: .adaptiveTolerancePercent)
        try container.encode(minHoldSeconds, forKey: .minHoldSeconds)
        try container.encode(probeURLs, forKey: .probeURLs)
        try container.encode(resiliencePreset, forKey: .resiliencePreset)
        try container.encodeIfPresent(adaptiveToleranceOverride, forKey: .adaptiveToleranceOverride)
        try container.encodeIfPresent(minHoldOverride, forKey: .minHoldOverride)
        try container.encodeIfPresent(passiveGuardOverride, forKey: .passiveGuardOverride)
        try container.encodeIfPresent(geminiChainsOverride, forKey: .geminiChainsOverride)
    }

    public var isEmpty: Bool {
        urlTestDefault.mode == "profile" &&
        urlTests.isEmpty &&
        dnsGroups.values.allSatisfy { $0 == "profile" } && wgIdle == "profile" &&
        adaptiveTolerancePercent == 0 && adaptiveToleranceOverride == nil &&
        minHoldSeconds == 0 && minHoldOverride == nil &&
        passiveGuardOverride == nil && geminiChainsOverride == nil &&
        resiliencePreset == LXResiliencePreset.custom.rawValue &&
        probeURLs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
public struct LXOverridesStore: Codable, Equatable {
    public var profiles: [String: LXProfileSettings] = [:]
    public var studioEdits: [String: [LXStudioEdit]]? = nil
    public var graphEdits: [String: [LXGraphEdit]]? = nil
    public init() {}

    public static func decode(_ json: String) throws -> Self {
        guard !json.isEmpty else { return Self() }
        return try JSONDecoder().decode(Self.self, from: Data(json.utf8))
    }

    public func encode() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
}

public struct LXConfigGroup: Identifiable, Equatable {
    public let tag: String
    public let mode: String
    public var id: String { tag }
}

public struct LXConfigSummary: Equatable {
    public let urlTests: [LXConfigGroup]
    public let dnsGroups: [LXConfigGroup]
    public let wireGuardCount: Int
    public let chainCount: Int
    public let xhttpCount: Int
    public let encryptedVlessCount: Int
}

public enum LXProfileOverrides {
    public enum OverrideError: LocalizedError {
        case invalidJSON
        case invalidOption(String)
        public var errorDescription: String? {
            switch self {
            case .invalidJSON: return "Профиль не является JSON-объектом sing-box. LX-настройки не применены."
            case let .invalidOption(message): return "Некорректная LX-настройка: \(message)"
            }
        }
    }

    private static func document(_ content: String) throws -> [String: Any] {
        guard let value = try? JSONSerialization.jsonObject(with: Data(content.utf8)),
              let object = value as? [String: Any] else {
            throw OverrideError.invalidJSON
        }
        return object
    }

    public static func inspect(_ content: String) throws -> LXConfigSummary {
        let root = try document(content)
        let outbounds = root["outbounds"] as? [[String: Any]] ?? []
        let endpoints = root["endpoints"] as? [[String: Any]] ?? []
        let dns = root["dns"] as? [String: Any] ?? [:]
        let dnsServers = dns["servers"] as? [[String: Any]] ?? []

        let urlTests = outbounds.compactMap { item -> LXConfigGroup? in
            guard (item["type"] as? String) == "urltest",
                  let tag = item["tag"] as? String else { return nil }
            return LXConfigGroup(tag: tag, mode: item["mode"] as? String ?? "least_test")
        }
        let dnsGroups = dnsServers.compactMap { item -> LXConfigGroup? in
            guard (item["type"] as? String) == "group",
                  let tag = item["tag"] as? String else { return nil }
            return LXConfigGroup(tag: tag, mode: item["mode"] as? String ?? "stable")
        }

        return LXConfigSummary(
            urlTests: urlTests,
            dnsGroups: dnsGroups,
            wireGuardCount: (outbounds + endpoints).filter { ($0["type"] as? String) == "wireguard" }.count,
            chainCount: outbounds.filter { ($0["type"] as? String) == "chain" }.count,
            xhttpCount: outbounds.filter { ($0["transport"] as? [String: Any])?["type"] as? String == "xhttp" }.count,
            encryptedVlessCount: outbounds.filter {
                ($0["type"] as? String) == "vless" && !((($0["encryption"] as? String) ?? "").isEmpty)
            }.count
        )
    }

    // Native LX.40 groups are unambiguous. Historical GUI setting keys
    // are internal choices; never write them as former core mode names
    // into an LX.40 profile.
    static func usesNativeURLTest(_ outbounds: [[String: Any]]) -> Bool {
        outbounds.contains { ($0["type"] as? String) == "urltest" &&
            ["fastest", "balancer"].contains($0["mode"] as? String ?? "") }
    }

    static func isHeldURLTest(_ group: [String: Any]) -> Bool {
        guard (group["mode"] as? String) == "fastest",
              let value = group["tolerance"] as? NSNumber else { return false }
        return CFGetTypeID(value) == CFBooleanGetTypeID() && !value.boolValue
    }

    public static let preferredFallbackTag = "Авто · Умный"
    private static let legacyFallbackTag = "Авто · База → Белые"
    private static let baseTags = ["Авто · Базовая", "Авто"]
    private static let whiteTags = ["Авто · Белые", "Авто · Только белые"]
    private static let chainTags = ["Ru 🔗 Авто"]

    // This feature requires an LX kernel implementing priority_outbounds.
    // Smart is built as ONE URLTest pool: direct candidates from the Base tier
    // followed by complete Russia-chain candidates, then White-only candidates.
    // Explicit provider failover pairs stay atomic; ordinary pool groups are flattened.
    // The first and second tier are explicitly encoded in the LX core.
    //
    // Do not nest the two source URLTest groups here. A parent priority group that
    // wraps URLTest children can see only each child's currently selected leaf;
    // that is not an aggregate health view of the child's full pool. In particular,
    // a stale selected leaf can make Smart fall back to White while other Base nodes
    // have successful probes. Flattening gives the Smart group direct health history
    // for every candidate and lets the core enforce Base -> Chains -> White recovery.
    //
    // The source subscription and its original groups remain unchanged. The generated
    // Smart group is only selected when the user chooses it from the Dashboard.
    private static func flattenedURLTestMembers(
        _ rootTag: String,
        in outbounds: [[String: Any]],
        preserveProviderPairs: Bool
    ) throws -> (tags: [String], probeURLs: [String]) {
        let providerPairs = preserveProviderPairs
            ? GroupPresentationSettings.providerPairTags(inConfigOutbounds: outbounds)
            : Set<String>()
        var byTag: [String: [String: Any]] = [:]
        for item in outbounds {
            if let tag = item["tag"] as? String {
                byTag[tag] = item
            }
        }

        var result: [String] = []
        var included = Set<String>()
        var expandedGroups = Set<String>()
        var activeGroups = Set<String>()
        var probeURLs: [String] = []

        func visit(_ tag: String) throws {
            guard let item = byTag[tag] else {
                throw OverrideError.invalidOption("группа \(rootTag) ссылается на отсутствующий outbound \(tag)")
            }
            if (item["type"] as? String) == "urltest" {
                guard !activeGroups.contains(tag) else {
                    throw OverrideError.invalidOption("цикл вложенных URLTest-групп: \(tag)")
                }
                guard !expandedGroups.contains(tag) else { return }
                activeGroups.insert(tag)
                let urls = item["urls"] as? [String] ?? (item["url"] as? String).map { [$0] } ?? []
                for url in urls where !probeURLs.contains(url) && probeURLs.count < 3 {
                    probeURLs.append(url)
                }
                guard let members = item["outbounds"] as? [String], !members.isEmpty else {
                    throw OverrideError.invalidOption("URLTest-группа \(tag) не содержит узлов")
                }
                if providerPairs.contains(tag), (item["mode"] as? String) == "failover" || isHeldURLTest(item) {
                    // The parent ranks the pair as one candidate. Its own native
                    // failover group, not the Smart RTT ranking, selects the variant.
                    if included.insert(tag).inserted { result.append(tag) }
                } else {
                    for member in members { try visit(member) }
                }
                activeGroups.remove(tag)
                expandedGroups.insert(tag)
                return
            }
            // Keep selectors atomic: their current manual selection remains
            // authoritative. Chains and protocol outbounds are also leaf candidates.
            if included.insert(tag).inserted {
                result.append(tag)
            }
        }

        try visit(rootTag)
        return (result, probeURLs)
    }

    private static func smartMembers(
        base: String,
        white: String,
        in outbounds: [[String: Any]],
        preserveProviderPairs: Bool = true
    ) throws -> (all: [String], preferred: [String], secondary: [String], legacy: [String], probeURLs: [String]) {
        let preferred = try flattenedURLTestMembers(base, in: outbounds, preserveProviderPairs: preserveProviderPairs)
        let whiteMembers = try flattenedURLTestMembers(white, in: outbounds, preserveProviderPairs: preserveProviderPairs)
        let chainTag = chainTags.first { tag in
            outbounds.contains { ($0["tag"] as? String) == tag && ($0["type"] as? String) == "urltest" }
        }
        let chainMembers = try chainTag.map { try flattenedURLTestMembers($0, in: outbounds, preserveProviderPairs: preserveProviderPairs) }
        let preferredSet = Set(preferred.tags)
        let legacyWhite = whiteMembers.tags.filter { !preferredSet.contains($0) }
        let secondary = (chainMembers?.tags ?? []).filter { !preferredSet.contains($0) }
        let used = preferredSet.union(secondary)
        let fallbackOnly = whiteMembers.tags.filter { !used.contains($0) }
        guard !preferred.tags.isEmpty, !legacyWhite.isEmpty else {
            throw OverrideError.invalidOption("группы Базовая и Белые не содержат отдельных узлов для резервирования")
        }
        let probeURLs = (preferred.probeURLs + (chainMembers?.probeURLs ?? []) + whiteMembers.probeURLs).reduce(into: [String]()) {
            if !$0.contains($1) && $0.count < 3 { $0.append($1) }
        }
        return (preferred.tags + secondary + fallbackOnly, preferred.tags, secondary, preferred.tags + legacyWhite, probeURLs)
    }

    // Every compatible profile gets a dormant Smart group automatically.
    public static func supportsWhiteFallback(_ source: String) -> Bool {
        guard let root = try? document(source),
              let outbounds = root["outbounds"] as? [[String: Any]] else { return false }
        let urltestTags = Set(outbounds.compactMap { item -> String? in
            guard (item["type"] as? String) == "urltest" else { return nil }
            return item["tag"] as? String
        })
        guard let base = baseTags.first(where: urltestTags.contains),
              let white = whiteTags.first(where: urltestTags.contains),
              outbounds.contains(where: { ($0["tag"] as? String) == "Стратегия" &&
                  ($0["type"] as? String) == "selector" }) else { return false }
        return (try? smartMembers(base: base, white: white, in: outbounds)) != nil
    }

    private static func addWhiteFallback(to root: inout [String: Any]) throws {
        guard var outbounds = root["outbounds"] as? [[String: Any]] else {
            throw OverrideError.invalidOption("список outbounds отсутствует")
        }
        let urltestTags = Set(outbounds.compactMap { item -> String? in
            guard (item["type"] as? String) == "urltest" else { return nil }
            return item["tag"] as? String
        })
        guard let base = baseTags.first(where: urltestTags.contains),
              let white = whiteTags.first(where: urltestTags.contains) else {
            throw OverrideError.invalidOption("для резервирования требуются группы Базовая и Белые")
        }
        let members = try smartMembers(base: base, white: white, in: outbounds)
        // Accept precisely the older generated flat shapes as migration inputs.
        let previousMembers = try smartMembers(base: base, white: white, in: outbounds, preserveProviderPairs: false)
        let expectedMembers = members.all
        let expectedPreferred = members.preferred
        let expectedSecondary = members.secondary

        // Rebuild the previous nested implementation in-place. This is a known
        // generated shape from earlier app versions, not a user-authored group.
        // Always rebuild it AFTER the ordinary URLTest override pass, so a global
        // round_robin/failover preference can never make this priority group invalid.
        let existingIndices = outbounds.indices.filter {
            let tag = outbounds[$0]["tag"] as? String
            return tag == preferredFallbackTag || tag == legacyFallbackTag
        }
        for existingIndex in existingIndices.reversed() {
            let existing = outbounds[existingIndex]
            let oldGeneratedShape =
                (existing["type"] as? String) == "urltest" &&
                (existing["outbounds"] as? [String]) == [base, white] &&
                (existing["priority_outbounds"] as? [String]) == [base]
            let newGeneratedShape =
                (existing["type"] as? String) == "urltest" &&
                (existing["outbounds"] as? [String]) == expectedMembers &&
                (existing["priority_outbounds"] as? [String]) == expectedPreferred &&
                (existing["secondary_priority_outbounds"] as? [String] ?? []) == expectedSecondary
            let legacyFlatShape =
                (existing["type"] as? String) == "urltest" &&
                (existing["outbounds"] as? [String]) == members.legacy &&
                (existing["priority_outbounds"] as? [String]) == expectedPreferred &&
                (existing["secondary_priority_outbounds"] as? [String] ?? []).isEmpty
            let previousFlatShape =
                (existing["type"] as? String) == "urltest" &&
                (existing["priority_outbounds"] as? [String]) == previousMembers.preferred &&
                (((existing["outbounds"] as? [String]) == previousMembers.all &&
                  (existing["secondary_priority_outbounds"] as? [String] ?? []) == previousMembers.secondary) ||
                 ((existing["outbounds"] as? [String]) == previousMembers.legacy &&
                  (existing["secondary_priority_outbounds"] as? [String] ?? []).isEmpty))
            guard oldGeneratedShape || legacyFlatShape || newGeneratedShape || previousFlatShape else {
                throw OverrideError.invalidOption("существующая резервная группа имеет несовместимую конфигурацию")
            }
            outbounds.remove(at: existingIndex)
        }

        guard let rootIndex = outbounds.firstIndex(where: {
            ($0["tag"] as? String) == "Стратегия" &&
            ($0["type"] as? String) == "selector"
        }), var rootTags = outbounds[rootIndex]["outbounds"] as? [String] else {
            throw OverrideError.invalidOption("Стратегия не содержит список outbounds")
        }
        // Migrate the old generated tag without duplicating the Smart group.
        var seen = Set<String>()
        rootTags = rootTags.map { $0 == legacyFallbackTag ? preferredFallbackTag : $0 }
            .filter { seen.insert($0).inserted }
        if (outbounds[rootIndex]["default"] as? String) == legacyFallbackTag {
            outbounds[rootIndex]["default"] = preferredFallbackTag
        }
        if !rootTags.contains(preferredFallbackTag) {
            rootTags.append(preferredFallbackTag)
        }
        outbounds[rootIndex]["outbounds"] = rootTags

        let baseConfig = outbounds.first(where: { ($0["tag"] as? String) == base }) ?? [:]
        var fallback: [String: Any] = [
            "type": "urltest",
            "tag": preferredFallbackTag,
            "outbounds": expectedMembers,
            "mode": usesNativeURLTest(outbounds) ? "fastest" : "least_test",
            "priority_outbounds": expectedPreferred,
            "interrupt_exist_connections": false,
        ]

        if !expectedSecondary.isEmpty {
            fallback["secondary_priority_outbounds"] = expectedSecondary
        }

        // Use the Base group's timing and thresholds. Probe URLs from all tiers
        // are merged (up to the core's three-endpoint limit) so neither tier is
        // judged by an endpoint that existed only in the other tier.
        for field in ["interval", "idle_timeout", "tolerance", "tolerance_percent", "min_hold", "passive_guard"] {
            if let value = baseConfig[field] {
                // Priority tiers require numeric fastest, not held fastest.
                if field == "tolerance", isHeldURLTest(baseConfig) { continue }
                fallback[field] = value
            }
        }
        let probeURLs = members.probeURLs
        if probeURLs.count == 1 {
            fallback["url"] = probeURLs[0]
        } else if !probeURLs.isEmpty {
            fallback["urls"] = probeURLs
        }

        outbounds.append(fallback)
        root["outbounds"] = outbounds
    }

    // LX.36 rejects the old flat WireGuard idle keys. Normalize only the
    // effective configuration, without rewriting the stored source profile.
    private static let legacyWireGuardIdleKeys: [(String, String)] = [
        ("idle_suspend", "suspend"),
        ("idle_suspend_reachable", "suspend_reachable"),
        ("idle_teardown", "teardown"),
        ("lazy_build", "lazy_build"),
        ("build_max", "build_max"),
        ("build_overflow", "build_overflow"),
    ]

    private static func migrateWireGuardIdle(_ root: inout [String: Any]) throws -> Bool {
        guard var lx = root["lx"] as? [String: Any],
              var wg = lx["wg"] as? [String: Any],
              legacyWireGuardIdleKeys.contains(where: { wg[$0.0] != nil }) else { return false }
        guard wg["idle"] == nil || wg["idle"] is [String: Any] else {
            throw OverrideError.invalidOption("lx.wg.idle")
        }
        var idle = wg["idle"] as? [String: Any] ?? [:]
        for (oldKey, newKey) in legacyWireGuardIdleKeys {
            if let value = wg.removeValue(forKey: oldKey), idle[newKey] == nil {
                idle[newKey] = value
            }
        }
        wg["idle"] = idle
        lx["wg"] = wg
        root["lx"] = lx
        return true
    }

    private static func encodeDocument(_ root: [String: Any]) throws -> String {
        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]),
              let transformed = String(data: data, encoding: .utf8) else {
            throw OverrideError.invalidJSON
        }
        return transformed
    }

    /// Validate an LX.35 profile on LX.36 without mutating the source file.
    public static func normalizeWireGuardIdleForLX36(_ source: String) throws -> String {
        guard var root = try? document(source) else { return source }
        guard try migrateWireGuardIdle(&root) else { return source }
        return try encodeDocument(root)
    }

    public static func apply(_ source: String, profileID: Int64, storedJSON: String) throws -> String {
        let store = try LXOverridesStore.decode(storedJSON)
        let settings = store.profiles[String(profileID)] ?? LXProfileSettings()
        let studioEdits = store.studioEdits?[String(profileID)] ?? []
        let graphEdits = store.graphEdits?[String(profileID)] ?? []
        // No user overrides and no compatible base/white groups: byte-identical.
        // The fallback group's presence no longer depends on a separate toggle.
        let injectFallback = supportsWhiteFallback(source)
        let injectGemini = LXGeminiBuilder.hasSource(source)
        if settings.isEmpty && !injectFallback && !injectGemini {
            // Preserve the exact bytes of already compatible profiles.
            return try LXEffectiveGraph.apply(LXStudioConfiguration.apply(normalizeWireGuardIdleForLX36(source), edits: studioEdits), edits: graphEdits)
        }

        var root = try document(source)
        var changed = try migrateWireGuardIdle(&root)
        // Build on-device BEFORE applying URLTest health overrides so the
        // locally created Gemini groups inherit the same resilience settings.
        if let chainsEnabled = settings.geminiChainsOverride,
           try LXGeminiBuilder.apply(to: &root, chainsEnabled: chainsEnabled) {
            changed = true
        }

        guard LXResiliencePreset(rawValue: settings.resiliencePreset) != nil,
              (0...100).contains(settings.adaptiveTolerancePercent),
              (0...600).contains(settings.minHoldSeconds) else {
            throw OverrideError.invalidOption("порог адаптации / время удержания")
        }
        let healthURLs = settings.probeURLs.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if healthURLs.count > 3 || Set(healthURLs).count != healthURLs.count ||
            healthURLs.contains(where: { value in
                guard let url = URLComponents(string: value) else { return true }
                return !["https", "http"].contains(url.scheme ?? "") || (url.host ?? "").isEmpty
            }) {
            throw OverrideError.invalidOption("проверочные URL: 1–3 разных HTTP(S)-адреса")
        }

        if var outbounds = root["outbounds"] as? [[String: Any]] {
            let providerPairs = GroupPresentationSettings.providerPairTags(inConfigOutbounds: outbounds)
            let nativePolicy = usesNativeURLTest(outbounds)
            for index in outbounds.indices {
                guard (outbounds[index]["type"] as? String) == "urltest",
                      let tag = outbounds[index]["tag"] as? String else { continue }
                // This reserved Smart group must be validated and rebuilt by
                // addWhiteFallback after the normal URLTest override pass.
                // Changing its mode to round_robin here would strip
                // priority_outbounds, destroy the legacy migration signature,
                // and allow White nodes to bypass the Base tier.
                if tag == preferredFallbackTag || tag == legacyFallbackTag { continue }
                let setting = settings.urlTests[tag] ?? settings.urlTestDefault
                var group = outbounds[index]
                var groupChanged = false
                // The hidden technical pair keeps its ordinary failover algorithm.
                // Global pool overrides still apply to the parent groups.
                let preservePair = providerPairs.contains(tag) && ((group["mode"] as? String) == "failover" || isHeldURLTest(group))
                if setting.mode != "profile" && !preservePair {
                    guard ["least_test", "failover", "round_robin"].contains(setting.mode) else {
                        throw OverrideError.invalidOption("urltest \(tag): mode")
                    }
                    group["mode"] = nativePolicy ? (setting.mode == "round_robin" ? "balancer" : "fastest") : setting.mode
                    if setting.mode == "round_robin" {
                        guard (1...32).contains(setting.pool), (0...2000).contains(setting.poolTolerance) else {
                            throw OverrideError.invalidOption("urltest \(tag): pool / pool_tolerance")
                        }
                        group["balancer"] = [
                            "pool": setting.pool,
                            "pool_tolerance": setting.poolTolerance,
                            "sticky_hash": setting.sticky ? ["process", "domain"] : ["none"],
                        ] as [String: Any]
                        // Adaptive URLTest and Smart priority options are not
                        // valid in round_robin. Strip them when changing modes.
                        for key in ["tolerance", "tolerance_percent", "min_hold", "priority_outbounds", "secondary_priority_outbounds", "passive_guard"] {
                            group.removeValue(forKey: key)
                        }
                    } else {
                        group.removeValue(forKey: "balancer")
                        if setting.mode == "failover" {
                            for key in ["tolerance", "tolerance_percent", "min_hold", "priority_outbounds", "secondary_priority_outbounds"] {
                                group.removeValue(forKey: key)
                            }
                            if nativePolicy { group["tolerance"] = false }
                        } else if nativePolicy && isHeldURLTest(group) {
                            group.removeValue(forKey: "tolerance")
                        }
                    }
                    groupChanged = true
                }
                let effectiveMode = group["mode"] as? String ?? (nativePolicy ? "fastest" : "least_test")
                let held = isHeldURLTest(group)
                let numericFastest = effectiveMode == "least_test" || (effectiveMode == "fastest" && !held)
                // Source configs can contain options left over from a previous
                // mode. Even when only health URLs or other settings change,
                // never emit combinations rejected by the LX URLTest parser.
                // Keep this independent from the explicit mode-override path:
                // "profile" means inherit the mode, not incompatible fields.
                let disallowedFields: [String]
                switch effectiveMode {
                case "round_robin", "balancer":
                    disallowedFields = ["tolerance", "tolerance_percent", "min_hold", "priority_outbounds", "secondary_priority_outbounds", "passive_guard"]
                case "failover":
                    disallowedFields = ["tolerance", "tolerance_percent", "min_hold", "priority_outbounds", "secondary_priority_outbounds", "balancer"]
                case "least_test":
                    disallowedFields = ["balancer"]
                case "fastest":
                    disallowedFields = held ? ["balancer", "tolerance_percent", "min_hold", "priority_outbounds", "secondary_priority_outbounds"] : ["balancer", "degradation_detection"]
                default:
                    disallowedFields = []
                }
                for field in disallowedFields where group[field] != nil {
                    group.removeValue(forKey: field)
                    groupChanged = true
                }
                if numericFastest {
                    if settings.adaptiveToleranceOverride == true ||
                        (settings.adaptiveToleranceOverride == nil && settings.adaptiveTolerancePercent > 0) {
                        guard (5...100).contains(settings.adaptiveTolerancePercent) else {
                            throw OverrideError.invalidOption("urltest \(tag): tolerance_percent")
                        }
                        group["tolerance_percent"] = settings.adaptiveTolerancePercent
                        groupChanged = true
                    } else if settings.adaptiveToleranceOverride == false {
                        group.removeValue(forKey: "tolerance_percent")
                        groupChanged = true
                    }
                    if settings.minHoldOverride == true ||
                        (settings.minHoldOverride == nil && settings.minHoldSeconds > 0) {
                        guard (1...600).contains(settings.minHoldSeconds) else {
                            throw OverrideError.invalidOption("urltest \(tag): min_hold")
                        }
                        group["min_hold"] = "\(settings.minHoldSeconds)s"
                        groupChanged = true
                    } else if settings.minHoldOverride == false {
                        group.removeValue(forKey: "min_hold")
                        groupChanged = true
                    }
                }
                // nil = inherit the source profile; false = explicitly remove.
                if let passiveGuard = settings.passiveGuardOverride {
                    if passiveGuard && effectiveMode != "round_robin" && effectiveMode != "balancer" && !(nativePolicy && effectiveMode == "failover") {
                        group["passive_guard"] = true
                    } else {
                        group.removeValue(forKey: "passive_guard")
                    }
                    groupChanged = true
                }
                if (effectiveMode == "round_robin" || effectiveMode == "balancer" || (nativePolicy && effectiveMode == "failover")) && group["passive_guard"] != nil {
                    group.removeValue(forKey: "passive_guard")
                    groupChanged = true
                }
                if !healthURLs.isEmpty {
                    group.removeValue(forKey: "url")
                    group["urls"] = healthURLs
                    groupChanged = true
                }
                if groupChanged {
                    outbounds[index] = group
                    changed = true
                }
            }
            root["outbounds"] = outbounds
        }

        if var dns = root["dns"] as? [String: Any], var servers = dns["servers"] as? [[String: Any]] {
            for index in servers.indices {
                guard (servers[index]["type"] as? String) == "group",
                      let tag = servers[index]["tag"] as? String,
                      let mode = settings.dnsGroups[tag], mode != "profile" else { continue }
                guard ["stable", "fastest", "parallel"].contains(mode) else {
                    throw OverrideError.invalidOption("DNS \(tag): mode")
                }
                servers[index]["mode"] = mode
                changed = true
            }
            dns["servers"] = servers
            root["dns"] = dns
        }

        if settings.wgIdle != "profile" {
            guard ["on", "off"].contains(settings.wgIdle) else {
                throw OverrideError.invalidOption("wgIdle")
            }
            let outbounds = root["outbounds"] as? [[String: Any]] ?? []
            let endpoints = root["endpoints"] as? [[String: Any]] ?? []
            if (outbounds + endpoints).contains(where: { ($0["type"] as? String) == "wireguard" }) {
                var lx = root["lx"] as? [String: Any] ?? [:]
                var wg = lx["wg"] as? [String: Any] ?? [:]
                if settings.wgIdle == "on" {
                    guard wg["idle"] == nil || wg["idle"] is [String: Any] else {
                        throw OverrideError.invalidOption("lx.wg.idle")
                    }
                    var idle = wg["idle"] as? [String: Any] ?? [:]
                    idle["suspend"] = "30s"
                    idle["suspend_reachable"] = "5m"
                    idle["teardown"] = "10m"
                    wg["idle"] = idle
                } else {
                    wg.removeValue(forKey: "idle")
                }
                if wg.isEmpty { lx.removeValue(forKey: "wg") } else { lx["wg"] = wg }
                if lx.isEmpty { root.removeValue(forKey: "lx") } else { root["lx"] = lx }
                changed = true
            }
        }

        if injectFallback {
            try addWhiteFallback(to: &root)
            // The generated smart fallback group is appended after the normal
            // URLTest override pass. Apply the same reliability controls to it.
            if var outbounds = root["outbounds"] as? [[String: Any]],
               let index = outbounds.firstIndex(where: { ($0["tag"] as? String) == preferredFallbackTag }) {
                if settings.adaptiveToleranceOverride == true ||
                    (settings.adaptiveToleranceOverride == nil && settings.adaptiveTolerancePercent > 0) {
                    outbounds[index]["tolerance_percent"] = settings.adaptiveTolerancePercent
                } else if settings.adaptiveToleranceOverride == false {
                    outbounds[index].removeValue(forKey: "tolerance_percent")
                }
                if settings.minHoldOverride == true ||
                    (settings.minHoldOverride == nil && settings.minHoldSeconds > 0) {
                    outbounds[index]["min_hold"] = "\(settings.minHoldSeconds)s"
                } else if settings.minHoldOverride == false {
                    outbounds[index].removeValue(forKey: "min_hold")
                }
                if let passiveGuard = settings.passiveGuardOverride {
                    if passiveGuard { outbounds[index]["passive_guard"] = true }
                    else { outbounds[index].removeValue(forKey: "passive_guard") }
                }
                if !healthURLs.isEmpty {
                    outbounds[index].removeValue(forKey: "url")
                    outbounds[index]["urls"] = healthURLs
                }
                root["outbounds"] = outbounds
            }
            changed = true
        }

        let base = changed ? try encodeDocument(root) : source
        return try LXEffectiveGraph.apply(LXStudioConfiguration.apply(base, edits: studioEdits), edits: graphEdits)
    }
}


// CS2.1: lossless profile-bound edits. This is a post-compiler projection,
// not a replacement for the shared Yandex/CS2 compiler or LX controls.
public struct LXStudioEdit: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let expected: [String]
    public let value: [String]
    public let referenceIdentities: [String: String]
}

public struct LXStudioField: Identifiable, Sendable {
    public let id: String
    public let section: String
    public let title: String
    public let detail: String
    public let value: [String]
    public let choices: [String]
    public let multiple: Bool
    public let allowsEmpty: Bool
    public let emptyLabel: String
    fileprivate let identities: [String: String]

    public func edit(value: [String]) -> LXStudioEdit? {
        guard value != self.value else { return nil }
        return LXStudioEdit(id: id, expected: self.value, value: value,
                            referenceIdentities: Dictionary(uniqueKeysWithValues:
                                Set(value).compactMap { tag in identities[tag].map { (tag, $0) } }))
    }

    public func resolvedValue(for edit: LXStudioEdit) throws -> [String] {
        var target = edit.value
        var check = target
        // Pool edits that only remove members and append new ones can be
        // rebased over newly downloaded membership. Never rebase chain order.
        let removed = Set(edit.expected).subtracting(edit.value)
        let added = edit.value.filter { !edit.expected.contains($0) }
        let retained = edit.expected.filter { !removed.contains($0) }
        if section == "Группы", multiple, edit.value == retained + added {
            target = value.filter { !removed.contains($0) }
            target += added.filter { !target.contains($0) }
            check = added
        } else if value != edit.expected && value != edit.value {
            throw LXProfileOverrides.OverrideError.invalidOption("источник изменил значение «\(title)»; требуется согласовать изменение")
        }
        guard (allowsEmpty || !target.isEmpty), (multiple || target.count <= 1),
              Set(target).count == target.count,
              target.allSatisfy({ identities[$0] != nil }),
              check.allSatisfy({ identities[$0] == edit.referenceIdentities[$0] }) else {
            throw LXProfileOverrides.OverrideError.invalidOption("цель настройки «\(title)» изменилась или недоступна")
        }
        return target
    }
}

public enum LXStudioConfiguration {
    private enum Location {
        case scalar(String, String)
        case item(String, String?, Int, String)
    }
    private struct Located {
        let field: LXStudioField
        let location: Location
    }
    private static func digest(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private static func parse(_ json: String) throws -> [String: Any] {
        guard let root = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw LXProfileOverrides.OverrideError.invalidJSON
        }
        return root
    }
    private static func references(_ objects: [[String: Any]]) throws -> [String: String] {
        var result: [String: String] = [:]
        var duplicates = Set<String>()
        for item in objects {
            guard let tag = item["tag"] as? String, !tag.isEmpty else { continue }
            if result[tag] != nil { duplicates.insert(tag); continue }
            let kind = item["type"] as? String ?? ""
            // A named strategy/group retains its identity when its pool rotates.
            // A leaf must not silently become a different connection with the same tag.
            let identity: [String: Any] = ["selector", "urltest", "chain", "group", "direct"].contains(kind)
                ? ["tag": tag, "type": kind] : item
            result[tag] = try digest(identity)
        }
        for tag in duplicates { result.removeValue(forKey: tag) }
        return result
    }
    private static func collect(_ root: [String: Any]) throws -> [Located] {
        let outputs = root["outbounds"] as? [[String: Any]] ?? []
        let endpoints = root["endpoints"] as? [[String: Any]] ?? []
        let dns = root["dns"] as? [String: Any] ?? [:]
        let route = root["route"] as? [String: Any] ?? [:]
        let servers = dns["servers"] as? [[String: Any]] ?? []
        let outRefs = try references(outputs + endpoints)
        let dnsRefs = try references(servers)
        var list: [Located] = []
        func add(_ section: String, _ title: String, _ detail: String,
                 _ identity: [String], _ location: Location, _ value: [String],
                 _ refs: [String: String], multiple: Bool = false,
                 allowsEmpty: Bool = false, emptyLabel: String = "Не задано") throws {
            let field = LXStudioField(id: try digest(identity), section: section, title: title,
                detail: detail, value: value, choices: refs.keys.sorted(),
                multiple: multiple, allowsEmpty: allowsEmpty, emptyLabel: emptyLabel, identities: refs)
            list.append(Located(field: field, location: location))
        }
        if let final = route["final"] as? String {
            try add("Маршрутизация", "Маршрут по умолчанию", "Если ни одно правило не подошло",
                    ["route", "final"], .scalar("route", "final"), [final], outRefs)
        }
        if let final = dns["final"] as? String {
            try add("DNS", "Резервный DNS", "Если ни одно DNS-правило не подошло",
                    ["dns", "final"], .scalar("dns", "final"), [final], dnsRefs)
        }
        for (rootKey, rules, target, refs, section) in [
            ("route", route["rules"] as? [[String: Any]] ?? [], "outbound", outRefs, "Маршрутизация"),
            ("dns", dns["rules"] as? [[String: Any]] ?? [], "server", dnsRefs, "DNS")
        ] {
            for (index, rule) in rules.enumerated() {
                guard let value = rule[target] as? String,
                      rule["action"] == nil || rule["action"] as? String == "route" else { continue }
                var condition = rule
                condition.removeValue(forKey: target)
                let hint = ["rule_set", "domain", "domain_suffix", "ip_cidr", "inbound", "network", "protocol"]
                    .compactMap { key -> String? in
                        if let values = condition[key] as? [String] {
                            return values.prefix(3).joined(separator: ", ")
                        }
                        return condition[key] as? String
                    }.filter { !$0.isEmpty }.prefix(2).joined(separator: " · ")
                let title = rule["tag"] as? String ?? "Правило \(index + 1)"
                try add(section, title, hint, [rootKey, "rule", try digest(condition), target],
                        .item(rootKey, "rules", index, target), [value], refs)
            }
        }
        let providerPairs = GroupPresentationSettings.providerPairTags(inConfigOutbounds: outputs)
        for (index, item) in outputs.enumerated() {
            guard let tag = item["tag"] as? String, let kind = item["type"] as? String,
                  let members = item["outbounds"] as? [String],
                  ["selector", "urltest", "chain"].contains(kind) else { continue }
            // Generated smart fallback and provider failover pairs are owned by
            // the generator/LX policy. Do not make a competing membership editor.
            if tag == LXProfileOverrides.preferredFallbackTag || tag == "Авто · База → Белые" || tag.hasPrefix("cs2-hop-") ||
                providerPairs.contains(tag) { continue }
            var choices = outRefs
            choices.removeValue(forKey: tag)
            let section = kind == "chain" ? "Цепочки" : "Группы"
            try add(section, tag, kind == "chain" ? "Хопы по порядку" : "Участники группы",
                    ["outbounds", tag, kind, "outbounds"], .item("outbounds", nil, index, "outbounds"),
                    members, choices, multiple: true)
        }
        for (index, item) in servers.enumerated() {
            guard let tag = item["tag"] as? String, item["type"] as? String == "group",
                  let members = item["servers"] as? [String] else { continue }
            var choices = dnsRefs
            choices.removeValue(forKey: tag)
            try add("DNS", tag, "Серверы группы по порядку", ["dns", tag, "group", "servers"],
                    .item("dns", "servers", index, "servers"), members, choices, multiple: true)
        }
        for (index, item) in endpoints.enumerated() {
            guard let tag = item["tag"] as? String, item["type"] as? String == "tailscale" else { continue }
            let values = (item["detour"] as? String).map { [$0] } ?? []
            var choices = outRefs
            choices.removeValue(forKey: tag)
            try add("Локальные сети", tag, "Транспорт Tailscale", ["endpoints", tag, "tailscale", "detour"],
                    .item("endpoints", nil, index, "detour"), values, choices,
                    allowsEmpty: true, emptyLabel: "Напрямую")
        }
        // Identical conditions without distinct tags are ambiguous. A refresh
        // must never attach an edit to an arbitrary occurrence.
        let counts = Dictionary(grouping: list, by: { $0.field.id })
        return list.filter { counts[$0.field.id]?.count == 1 }
    }
    public static func fields(_ json: String) throws -> [LXStudioField] {
        try collect(parse(json)).map(\.field)
    }
    public static func apply(_ json: String, edits: [LXStudioEdit]) throws -> String {
        guard !edits.isEmpty else { return json }
        var root = try parse(json)
        let locations = Dictionary(uniqueKeysWithValues: try collect(root).map { ($0.field.id, $0) })
        var seen = Set<String>()
        var changed = false
        let trafficEdits = edits.filter { $0.id.hasPrefix("traffic:") }
        for edit in edits where !edit.id.hasPrefix("traffic:") {
            guard seen.insert(edit.id).inserted, let item = locations[edit.id] else {
                throw LXProfileOverrides.OverrideError.invalidOption("настройка профиля исчезла или неоднозначна; сбросьте конфликтующее изменение")
            }
            let field = item.field
            let target = try field.resolvedValue(for: edit)
            if field.value == target { continue }
            let value: Any?
            if field.multiple { value = target } else { value = target.first }
            switch item.location {
            case let .scalar(key, fieldKey):
                var object = root[key] as! [String: Any]
                object[fieldKey] = value
                root[key] = object
            case let .item(key, nested, index, fieldKey):
                if let nested {
                    var object = root[key] as! [String: Any]
                    var items = object[nested] as! [[String: Any]]
                    items[index][fieldKey] = value
                    object[nested] = items
                    root[key] = object
                } else {
                    var items = root[key] as! [[String: Any]]
                    items[index][fieldKey] = value
                    root[key] = items
                }
            }
            changed = true
        }
        if !trafficEdits.isEmpty {
            changed = try LXStudioTrafficProfiles.apply(to: &root, edits: trafficEdits) || changed
        }
        guard changed else { return json }
        return String(decoding: try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]), as: UTF8.self)
    }
}


// Existing route/DNS match expressions are projected from the accepted
// configuration, not from the source generator's optional custom policy.
public struct LXStudioTrafficField: Identifiable, Sendable {
    public let path: [Int]
    public let key: String
    public let values: [String]
    public let kind: String
    public let isArray: Bool
    public var id: String { path.map(String.init).joined(separator: ".") + "/" + key }
    public var title: String {
        switch key {
        case "domain": "Точный домен"
        case "domain_suffix": "Домен и поддомены"
        case "domain_keyword": "Часть домена"
        case "domain_regex": "Регулярное выражение"
        case "ip_cidr": "IP / CIDR"
        case "source_ip_cidr": "IP источника / CIDR"
        case "rule_set": "Набор правил"
        case "port": "Порт"
        case "port_range": "Диапазон портов"
        case "source_port": "Порт источника"
        case "source_port_range": "Диапазон портов источника"
        case "protocol": "Протокол"
        case "network": "Сеть"
        case "mode": "Совпадение И / ИЛИ"
        case "invert": "Инверсия"
        default: key
        }
    }
}

public struct LXStudioTrafficProfile: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let original: String
    public let fields: [LXStudioTrafficField]
    public let uses: [String]
    public let destinations: [String]
    public let ruleTags: [String]
    public var presentation: LXStudioTrafficPresentation {
        LXStudioTrafficProfiles.presentation(fields: fields, fallback: id, destinations: destinations, ruleTags: ruleTags)
    }
    public func edit(values: [String: [String]]) throws -> LXStudioEdit? {
        let result = try LXStudioTrafficProfiles.replacing(original, values: values)
        guard result != original else { return nil }
        return LXStudioEdit(id: id, expected: [original], value: [result],
                            referenceIdentities: ["uses": uses.joined(separator: "\n")])
    }
    public func currentFields(edit: LXStudioEdit?) throws -> [LXStudioTrafficField] {
        guard let edit else { return fields }
        guard edit.id == id, edit.expected == [original], edit.value.count == 1,
              edit.referenceIdentities["uses"] == uses.joined(separator: "\n") else {
            throw LXProfileOverrides.OverrideError.invalidOption("Профиль трафика изменился в источнике")
        }
        return try LXStudioTrafficProfiles.fields(edit.value[0])
    }
}

public struct LXStudioTrafficPresentation: Sendable {
    public let key: String
    public let title: String
    public let technical: Bool
}

public enum LXStudioTrafficProfiles {
    /// Presentation only. Never merge, reorder, or rewrite routing expressions.
    public static func presentation(fields: [LXStudioTrafficField], fallback: String, destinations: [String] = [], ruleTags: [String] = []) -> LXStudioTrafficPresentation {
        let domainKeys: Set<String> = ["domain", "domain_suffix"]
        let tags = fields.filter { $0.key == "rule_set" }.flatMap(\.values)
        let domains = fields.filter { domainKeys.contains($0.key) }.flatMap(\.values)
        func host(_ raw: String, _ suffix: String) -> Bool {
            let value = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return value == suffix || value.hasSuffix("." + suffix)
        }
        func classify(_ raw: String, tag: Bool) -> String? {
            let value = raw.lowercased()
            let tokens = Set(value.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            if tag {
                if value.hasPrefix("blocked-") { return "Заблокированные ресурсы" }
                if value.hasPrefix("whitelist-") { return "Белые списки" }
                if value.hasPrefix("direct-") { return "Прямой доступ" }
                if value.hasPrefix("openai-") { return "OpenAI" }
                if tokens.contains("corp1") || tokens.contains("corp") && tokens.contains("1") { return "Corp 1" }
                if tokens.contains("corp2") || tokens.contains("corp") && tokens.contains("2") { return "Corp 2" }
                if tokens.contains("corp") { return "Corp" }
                let mappings: [([String], String)] = [
                    (["localdev", "localdevvpn"], "LocalDev"),
                    (["tailscale"], "Tailscale"), (["gemini", "googleai"], "Gemini"),
                    (["gmail"], "Gmail"), (["youtube", "yt"], "YouTube"),
                    (["telegram", "tg"], "Telegram"), (["apple", "icloud"], "Apple"),
                    (["google"], "Google"), (["ru", "russia", "russian"], "Россия"),
                    (["private", "lan", "local"], "Локальные сети")
                ]
                for (keys, title) in mappings where !tokens.isDisjoint(with: keys) { return title }
                return nil
            }
            if ["gemini.google.com", "aistudio.google.com", "ai.google.dev", "generativelanguage.googleapis.com", "alkalimakersuite-pa.clients6.google.com", "aisandbox-pa.googleapis.com", "robinfrontend-pa.googleapis.com", "alkalicore-pa.clients6.google.com", "aida.googleapis.com", "aicode.googleapis.com", "jnn-pa.googleapis.com", "bard.google.com", "makersuite.google.com", "geller-pa.googleapis.com", "proactivebackend-pa.googleapis.com", "generativeai.google", "notebooklm.google", "notebooklm.google.com", "notebook.google", "gemini.google"].contains(where: { host(value, $0) }) { return "Gemini" }
            if ["mail.google.com", "gmail.com", "mail-attachment.google.com", "mail-attachment.googleusercontent.com"].contains(where: { host(value, $0) }) { return "Gmail" }
            if ["youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "youtubei.googleapis.com", "youtube-nocookie.com"].contains(where: { host(value, $0) }) { return "YouTube" }
            if ["telegram.org", "t.me", "telegram.me", "telegra.ph", "telegram.dog"].contains(where: { host(value, $0) }) { return "Telegram" }
            if ["apple.com", "icloud.com", "icloud-content.com", "apple-dns.net", "mzstatic.com", "me.com"].contains(where: { host(value, $0) }) { return "Apple" }
            if ["google.com", "googleapis.com", "gstatic.com", "googleusercontent.com", "google.dev"].contains(where: { host(value, $0) }) { return "Google" }
            if ["tailscale.com", "ts.net"].contains(where: { host(value, $0) }) { return "Tailscale" }
            if ["openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com"].contains(where: { host(value, $0) }) { return "OpenAI" }
            return nil
        }
        var recognized = Set(tags.compactMap { classify($0, tag: true) } + domains.compactMap { classify($0, tag: false) })
        let targets = Set(destinations.map { $0.lowercased() })
        // These are explicit endpoint identities used by our generator,
        // not guesses based on arbitrary IP ranges or proxy group names.
        if !targets.isDisjoint(with: ["corporate-vpn", "corp-dns-online", "corp-dns-dynamic"]) { recognized.insert("Corp 1") }
        if targets.contains("cd-vpn") { recognized.insert("Corp 2") }
        if targets.contains("tailscale") || targets.contains("tailscale-dns") { recognized.insert("Tailscale") }
        let cidrs = fields.filter { $0.key == "ip_cidr" }.flatMap(\.values)
        if cidrs == ["173.194.48.132/32"] { recognized.insert("YouTube") } // explicit generator exception
        if cidrs == ["10.7.0.1/32"] && destinations.isEmpty { recognized.insert("LocalDev") }
        let sourceTags = ruleTags.map { $0.lowercased() }
        if !sourceTags.isEmpty && sourceTags.allSatisfy({ $0.contains("bootstrap") }) {
            return LXStudioTrafficPresentation(key: "system:bootstrap", title: "DNS серверов", technical: true)
        }
        // Broad Google matchers can contain Gemini or Gmail hosts. Keep the
        // broad matcher in Google; dedicated product matchers stay separate.
        if recognized.contains("Google") && domains.contains(where: {
            ["google.com", "googleapis.com", "gstatic.com", "googleusercontent.com"].contains($0.lowercased())
        }) && recognized.isSubset(of: ["Google", "Gemini", "Gmail", "YouTube"]) {
            recognized = ["Google"]
        }
        let titles = recognized.sorted()
        if !titles.isEmpty {
            let title = titles.joined(separator: " + ")
            return LXStudioTrafficPresentation(key: "service:" + title, title: title, technical: title == "Локальные сети")
        }
        let protocols = fields.filter { $0.key == "protocol" }.flatMap(\.values)
        let ports = fields.filter { $0.key == "port" }.flatMap(\.values)
        let keys = Set(fields.map(\.key))
        let title: String
        let localPrefixes = ["127.", "169.254.", "192.168.", "10.", "172.16.", "172.17.", "172.18.", "172.19.", "172.20.", "172.21.", "172.22.", "172.23.", "172.24.", "172.25.", "172.26.", "172.27.", "172.28.", "172.29.", "172.30.", "172.31.", "::1", "fe80:", "ff02:"]
        if protocols.contains("dns") || ports.contains("53") && domains.isEmpty && tags.isEmpty { title = "DNS" }
        else if keys.contains("ip_is_private") || keys.contains("source_ip_is_private") || (!cidrs.isEmpty && cidrs.allSatisfy { cidr in localPrefixes.contains { cidr.hasPrefix($0) } }) { title = "Локальные сети" }
        else if !tags.isEmpty {
            title = String(tags[0].replacingOccurrences(of: "-domains", with: "").replacingOccurrences(of: "-ips", with: "").prefix(40))
        } else if keys.contains("ip_cidr") || keys.contains("source_ip_cidr") { title = "IP-адреса" }
        else if !domains.isEmpty { title = domains.count == 1 && domains[0].count <= 36 ? domains[0] : "Домены" }
        else if !protocols.isEmpty { title = "Протоколы" }
        else if !ports.isEmpty || keys.contains("port_range") { title = "Порты" }
        else if keys.contains("inbound") { title = "Входящие подключения" }
        else if keys.contains("network") || keys.contains("network_type") { title = "Тип сети" }
        else if keys.contains("query_type") { title = "Тип DNS-запроса" }
        else if keys.contains("clash_mode") { title = "Режим подключения" }
        else { title = "Системные условия" }
        let technical = tags.isEmpty && domains.isEmpty
        return LXStudioTrafficPresentation(key: technical ? "system:" + title : "condition:" + fallback, title: title, technical: technical)
    }

    // Only known match keys are projected. Unknown/action fields remain in
    // their exact original rule, including unsupported future extensions.
    private static let matchKeys: Set<String> = [
        "type", "mode", "rules", "invert", "inbound", "ip_version", "network",
        "auth_user", "protocol", "domain", "domain_suffix", "domain_keyword",
        "domain_regex", "source_ip_cidr", "source_ip_is_private", "ip_cidr",
        "ip_is_private", "source_port", "source_port_range", "port", "port_range",
        "process_name", "process_path", "process_path_regex", "package_name",
        "user", "user_id", "clash_mode", "network_type", "network_is_expensive",
        "network_is_constrained", "wifi_ssid", "wifi_bssid", "rule_set",
        "rule_set_ip_cidr_match_source", "rule_set_ip_cidr_accept_empty",
        "query_type", "outbound"
    ]
    private static let editableKeys: Set<String> = [
        "mode", "invert", "inbound", "ip_version", "network", "auth_user",
        "protocol", "domain", "domain_suffix", "domain_keyword", "domain_regex",
        "source_ip_cidr", "source_ip_is_private", "ip_cidr", "ip_is_private",
        "source_port", "source_port_range", "port", "port_range", "process_name",
        "process_path", "process_path_regex", "package_name", "user", "user_id",
        "clash_mode", "network_type", "network_is_expensive", "network_is_constrained",
        "wifi_ssid", "wifi_bssid", "rule_set", "rule_set_ip_cidr_match_source",
        "rule_set_ip_cidr_accept_empty", "query_type", "outbound"
    ]
    private struct Occurrence {
        let root: String
        let index: Int
        let condition: String
        let use: String
        let destination: String?
        let tag: String?
    }
    private static func encode(_ object: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
    private static func parse(_ json: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else {
            throw LXProfileOverrides.OverrideError.invalidJSON
        }
        return object
    }
    private static func condition(_ rule: [String: Any], root: String) -> [String: Any] {
        rule.filter { matchKeys.contains($0.key) && !(root == "route" && $0.key == "outbound") }
    }
    private static func occurrences(_ root: [String: Any]) throws -> [Occurrence] {
        var result: [Occurrence] = []
        for section in ["route", "dns"] {
            let rules = (root[section] as? [String: Any])?["rules"] as? [[String: Any]] ?? []
            for (index, rule) in rules.enumerated() {
                let expression = condition(rule, root: section)
                guard expression.keys.contains(where: { !["type", "mode", "invert"].contains($0) }) else { continue }
                // Guard refresh against newly added/removed occurrences, while
                // permitting rule ordering and independently edited destinations.
                var context = rule.filter { expression[$0.key] == nil }
                context.removeValue(forKey: section == "route" ? "outbound" : "server")
                let use = section + ":" + (try encode(context))
                result.append(Occurrence(root: section, index: index, condition: try encode(expression), use: use, destination: rule[section == "route" ? "outbound" : "server"] as? String, tag: rule["tag"] as? String))
            }
        }
        return result
    }
    private static func identifier(_ json: String) -> String {
        "traffic:" + SHA256.hash(data: Data(json.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func names(_ node: [String: Any]) -> [String] {
        for key in ["rule_set", "domain", "domain_suffix", "ip_cidr", "protocol", "network", "inbound", "port"] {
            if let strings = node[key] as? [String], !strings.isEmpty { return strings }
            if let string = node[key] as? String { return [string] }
            if let numbers = node[key] as? [NSNumber], !numbers.isEmpty { return numbers.map(\.stringValue) }
            if let number = node[key] as? NSNumber { return [number.stringValue] }
        }
        return (node["rules"] as? [[String: Any]] ?? []).flatMap { names($0) }
    }
    public static func profiles(_ json: String) throws -> [LXStudioTrafficProfile] {
        let items = try occurrences(parse(json))
        let groups = Dictionary(grouping: items, by: \.condition)
        var seen = Set<String>()
        return try items.compactMap { item in
            guard seen.insert(item.condition).inserted else { return nil }
            let matches = groups[item.condition] ?? []
            let object = try parse(item.condition)
            let labels = names(object)
            let title = labels.isEmpty ? "Условия \(item.index + 1)" : labels.prefix(3).joined(separator: " · ")
            let detail = [matches.contains { $0.root == "route" } ? "Маршрутизация" : nil,
                          matches.contains { $0.root == "dns" } ? "DNS" : nil].compactMap { $0 }.joined(separator: " · ")
            return LXStudioTrafficProfile(id: identifier(item.condition), title: title,
                detail: detail + " · \(matches.count)", original: item.condition,
                fields: try fields(item.condition), uses: matches.map(\.use).sorted(), destinations: Array(Set(matches.compactMap(\.destination))).sorted(), ruleTags: Array(Set(matches.compactMap(\.tag))).sorted())
        }
    }
    fileprivate static func fields(_ json: String) throws -> [LXStudioTrafficField] {
        var result: [LXStudioTrafficField] = []
        func visit(_ node: [String: Any], path: [Int]) {
            for key in node.keys.sorted() where editableKeys.contains(key) {
                guard let raw = node[key] else { continue }
                let isArray = raw is [Any]
                let items = (raw as? [Any]) ?? [raw]
                guard !items.isEmpty else { continue }
                let kind: String
                let values: [String]
                if items.allSatisfy({ $0 is String }) {
                    kind = key == "mode" ? "logic" : "string"
                    values = items.compactMap { $0 as? String }
                } else if items.allSatisfy({ ($0 as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } == true }) {
                    kind = "bool"
                    values = items.compactMap { ($0 as? NSNumber).map { $0.boolValue ? "true" : "false" } }
                } else if items.allSatisfy({ ($0 as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() && Int($0.stringValue) != nil } == true }) {
                    kind = "int"
                    values = items.compactMap { ($0 as? NSNumber)?.stringValue }
                } else { continue }
                result.append(LXStudioTrafficField(path: path, key: key, values: values, kind: kind, isArray: isArray))
            }
            for (index, child) in (node["rules"] as? [[String: Any]] ?? []).enumerated() {
                visit(child, path: path + [index])
            }
        }
        visit(try parse(json), path: [])
        return result
    }
    fileprivate static func replacing(_ json: String, values: [String: [String]]) throws -> String {
        let available = try fields(json)
        var root = try parse(json)
        func update(_ node: inout [String: Any], path: ArraySlice<Int>, key: String, value: Any) throws {
            guard let index = path.first else { node[key] = value; return }
            guard var children = node["rules"] as? [[String: Any]], children.indices.contains(index) else {
                throw LXProfileOverrides.OverrideError.invalidJSON
            }
            try update(&children[index], path: path.dropFirst(), key: key, value: value)
            node["rules"] = children
        }
        for field in available {
            guard let new = values[field.id], new != field.values else { continue }
            guard !new.isEmpty, (field.isArray || new.count == 1), new.allSatisfy({ !$0.isEmpty }) else {
                throw LXProfileOverrides.OverrideError.invalidOption("Пустое условие: \(field.title)")
            }
            let converted: [Any]
            switch field.kind {
            case "int":
                let numbers = new.compactMap(Int.init)
                guard numbers.count == new.count else { throw LXProfileOverrides.OverrideError.invalidOption(field.title) }
                converted = numbers.map { $0 as Any }
            case "bool":
                guard new.allSatisfy({ $0 == "true" || $0 == "false" }) else { throw LXProfileOverrides.OverrideError.invalidOption(field.title) }
                converted = new.map { ($0 == "true") as Any }
            case "logic":
                guard new.allSatisfy({ $0 == "and" || $0 == "or" }) else { throw LXProfileOverrides.OverrideError.invalidOption(field.title) }
                converted = new.map { $0 as Any }
            default: converted = new.map { $0 as Any }
            }
            try update(&root, path: field.path[...], key: field.key, value: field.isArray ? converted as Any : converted[0])
        }
        return try encode(root)
    }
    fileprivate static func apply(to root: inout [String: Any], edits: [LXStudioEdit]) throws -> Bool {
        let baseline = try occurrences(root)
        var seen = Set<String>()
        var changed = false
        for edit in edits {
            guard seen.insert(edit.id).inserted, edit.expected.count == 1, edit.value.count == 1 else {
                throw LXProfileOverrides.OverrideError.invalidOption("Повтор или повреждение профиля трафика")
            }
            let original = edit.expected[0]
            let matches = baseline.filter { identifier($0.condition) == edit.id && $0.condition == original }
            guard !matches.isEmpty, edit.referenceIdentities["uses"] == matches.map(\.use).sorted().joined(separator: "\n") else {
                throw LXProfileOverrides.OverrideError.invalidOption("Профиль трафика изменился в источнике")
            }
            // Validate that the edit only modifies supported leaf values, not
            // rule actions, unknown keys, or the logical tree structure.
            let edited = try fields(edit.value[0])
            let values = Dictionary(uniqueKeysWithValues: edited.map { ($0.id, $0.values) })
            guard try replacing(original, values: values) == edit.value[0] else {
                throw LXProfileOverrides.OverrideError.invalidOption("Недопустимое изменение структуры условий")
            }
            if original == edit.value[0] { continue }
            let replacement = try parse(edit.value[0])
            for occurrence in matches {
                guard var section = root[occurrence.root] as? [String: Any],
                      var rules = section["rules"] as? [[String: Any]], rules.indices.contains(occurrence.index) else {
                    throw LXProfileOverrides.OverrideError.invalidJSON
                }
                for (key, value) in replacement { rules[occurrence.index][key] = value }
                section["rules"] = rules
                root[occurrence.root] = section
            }
            changed = true
        }
        return changed
    }
}
