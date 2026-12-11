import XCTest
@testable import Library

final class LXProfileOverridesTests: XCTestCase {
    private let config = """
    {
      "outbounds": [
        {"type":"urltest","tag":"Auto","outbounds":["a","b","c"],"mode":"round_robin","balancer":{"pool":2,"pool_tolerance":100,"sticky_hash":["none"]},"interrupt_exist_connections":false},
        {"type":"urltest","tag":"Gemini","outbounds":["g1","g2"],"mode":"failover"},
        {"type":"chain","tag":"chain","outbounds":["a","g1"]},
        {"type":"vless","tag":"a","transport":{"type":"xhttp"},"encryption":"mlkem768x25519plus.test"}
      ],
      "endpoints":[{"type":"wireguard","tag":"wg"}],
      "dns":{"servers":[{"type":"group","tag":"dns","servers":["a","b"],"mode":"stable"}]},
      "lx":{"mtu_align":"clamp","wg":{"idle":{"suspend":"45s","lazy_build":true}}}
    }
    """

    private func parsed(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testB107RemoteDownloadRejectsStaleSnapshots() {
        let stamp = Date(timeIntervalSince1970: 1234)
        let download = RemoteProfileDownload(profileID: 42, path: "profile.json", url: "https://example.invalid/sub",
                                             lastUpdated: stamp, previousContent: "old", remoteContent: "new")
        XCTAssertTrue(download.matches(id: 42, path: "profile.json", url: "https://example.invalid/sub", lastUpdated: stamp, content: "old"))
        XCTAssertFalse(download.matches(id: 43, path: "profile.json", url: "https://example.invalid/sub", lastUpdated: stamp, content: "old"))
        XCTAssertFalse(download.matches(id: 42, path: "other.json", url: "https://example.invalid/sub", lastUpdated: stamp, content: "old"))
        XCTAssertFalse(download.matches(id: 42, path: "profile.json", url: "https://example.invalid/other", lastUpdated: stamp, content: "old"))
        XCTAssertFalse(download.matches(id: 42, path: "profile.json", url: "https://example.invalid/sub", lastUpdated: stamp.addingTimeInterval(1), content: "old"))
        XCTAssertFalse(download.matches(id: 42, path: "profile.json", url: "https://example.invalid/sub", lastUpdated: stamp, content: "edited"))
        let legacy = RemoteProfileDownload(profileID: 42, path: "profile.json", url: nil,
                                           lastUpdated: nil, previousContent: "old", remoteContent: "new")
        XCTAssertTrue(legacy.matches(id: 42, path: "profile.json", url: nil, lastUpdated: nil, content: "old"))
        XCTAssertFalse(legacy.matches(id: 42, path: "profile.json", url: nil, lastUpdated: stamp, content: "old"))
        let profile = Profile(name: "legacy", type: .remote, path: "profile.json")
        XCTAssertNil(profile.persistedLastUpdated)
    }

    func testB106RefreshGateIsPerProfileAndReleases() async {
        let gate = RemoteProfileRefreshGate()
        let first = await gate.begin(42)
        let duplicate = await gate.begin(42)
        let other = await gate.begin(43)
        XCTAssertTrue(first)
        XCTAssertFalse(duplicate)
        XCTAssertTrue(other)
        await gate.end(42)
        let retry = await gate.begin(42)
        XCTAssertTrue(retry)
        await gate.end(42)
        await gate.end(43)
    }

    func testB106NoOpPreservesDetoursOrderedRulesAndUnknownFields() throws {
        let source = """
        {"outbounds":[{"type":"direct","tag":"A","detour":"B","extension":{"zero":0,"off":false,"nil":null}},{"type":"direct","tag":"B"}],"route":{"rules":[{"domain_suffix":["b.example","a.example"],"outbound":"A"},{"outbound":"B"}],"final":"B"}}
        """
        XCTAssertEqual(try LXProfileOverrides.apply(source, profileID: 42, storedJSON: ""), source)
        XCTAssertEqual(try LXStudioConfiguration.apply(source, edits: []), source)
    }

    func testNoOverridesAreByteIdenticalAndProfileScoped() throws {
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 42, storedJSON: ""), config)
        var store = LXOverridesStore()
        var profile = LXProfileSettings()
        var item = LXURLTestOverride()
        item.mode = "failover"
        profile.urlTests["Auto"] = item
        store.profiles["999"] = profile
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()), config)
    }

    func testLegacyWireGuardIdleMigratesWithoutUserOverrides() throws {
        let legacy = """
        {"endpoints":[{"type":"wireguard","tag":"wg"}],"lx":{"mtu_align":"clamp","wg":{"idle_suspend":"45s","idle_suspend_reachable":"5m","idle_teardown":"10m","lazy_build":true,"build_max":2,"build_overflow":"wait","buffers":{"read_datagram_count":8}}}}
        """
        let result = try LXProfileOverrides.apply(legacy, profileID: 42, storedJSON: "")
        XCTAssertEqual(try LXProfileOverrides.normalizeWireGuardIdleForLX36(legacy), result)
        let lx = try XCTUnwrap(try parsed(result)["lx"] as? [String: Any])
        let wg = try XCTUnwrap(lx["wg"] as? [String: Any])
        let idle = try XCTUnwrap(wg["idle"] as? [String: Any])
        XCTAssertEqual(idle["suspend"] as? String, "45s")
        XCTAssertEqual(idle["suspend_reachable"] as? String, "5m")
        XCTAssertEqual(idle["teardown"] as? String, "10m")
        XCTAssertEqual(idle["lazy_build"] as? Bool, true)
        XCTAssertEqual(idle["build_max"] as? Int, 2)
        XCTAssertEqual(idle["build_overflow"] as? String, "wait")
        for key in ["idle_suspend", "idle_suspend_reachable", "idle_teardown", "lazy_build", "build_max", "build_overflow"] {
            XCTAssertNil(wg[key])
        }
        XCTAssertEqual((wg["buffers"] as? [String: Any])?["read_datagram_count"] as? Int, 8)
        XCTAssertEqual(try LXProfileOverrides.apply(result, profileID: 42, storedJSON: ""), result)
    }

    func testWireGuardIdleModernValueWinsAndOffPreservesOtherSettings() throws {
        let mixed = """
        {"endpoints":[{"type":"wireguard","tag":"wg"}],"lx":{"wg":{"idle_suspend":"45s","lazy_build":true,"idle":{"suspend":"60s"},"connected_socket":false,"buffers":{"read_datagram_count":8}}}}
        """
        let inherited = try LXProfileOverrides.apply(mixed, profileID: 42, storedJSON: "")
        let inheritedLX = try XCTUnwrap(try parsed(inherited)["lx"] as? [String: Any])
        let inheritedWG = try XCTUnwrap(inheritedLX["wg"] as? [String: Any])
        let idle = try XCTUnwrap(inheritedWG["idle"] as? [String: Any])
        XCTAssertEqual(idle["suspend"] as? String, "60s")
        XCTAssertEqual(idle["lazy_build"] as? Bool, true)
        var store = LXOverridesStore()
        var profile = LXProfileSettings()
        profile.wgIdle = "off"
        store.profiles["42"] = profile
        let disabled = try LXProfileOverrides.apply(mixed, profileID: 42, storedJSON: store.encode())
        let lx = try XCTUnwrap(try parsed(disabled)["lx"] as? [String: Any])
        let wg = try XCTUnwrap(lx["wg"] as? [String: Any])
        XCTAssertNil(wg["idle"])
        XCTAssertNil(wg["idle_suspend"])
        XCTAssertEqual(wg["connected_socket"] as? Bool, false)
        XCTAssertEqual((wg["buffers"] as? [String: Any])?["read_datagram_count"] as? Int, 8)
    }

    func testFailoverRemovesBalancerAndPreservesOtherFields() throws {
        var store = LXOverridesStore()
        var profile = LXProfileSettings()
        var item = LXURLTestOverride()
        item.mode = "failover"
        profile.urlTests["Auto"] = item
        store.profiles["42"] = profile
        let root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertEqual(groups[0]["mode"] as? String, "failover")
        XCTAssertNil(groups[0]["balancer"])
        XCTAssertEqual(groups[0]["interrupt_exist_connections"] as? Bool, false)
        XCTAssertEqual(groups[1]["mode"] as? String, "failover")
        XCTAssertEqual(groups[2]["type"] as? String, "chain")
    }

    func testRoundRobinStickyDisabledUsesNone() throws {
        var store = LXOverridesStore()
        var profile = LXProfileSettings()
        var item = LXURLTestOverride()
        item.mode = "round_robin"
        item.pool = 3
        item.poolTolerance = 175
        item.sticky = false
        profile.urlTests["Gemini"] = item
        store.profiles["42"] = profile
        let root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let balancer = try XCTUnwrap(groups[1]["balancer"] as? [String: Any])
        XCTAssertEqual(balancer["pool"] as? Int, 3)
        XCTAssertEqual(balancer["pool_tolerance"] as? Int, 175)
        XCTAssertEqual(balancer["sticky_hash"] as? [String], ["none"])
    }

    func testLX40HoldPairAndSmartUseNativeCompatiblePolicies() throws {
        let source = """
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые","Country"],"default":"Авто · Базовая"},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["Country"],"mode":"fastest","tolerance":false},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["w"],"mode":"fastest","tolerance":false},
          {"type":"urltest","tag":"Country","outbounds":["Country #1","Country #2"],"mode":"fastest","tolerance":false},
          {"type":"vless","tag":"Country #1"},{"type":"vless","tag":"Country #2"},{"type":"vless","tag":"w"}
        ]}
        """
        for mode in ["profile", "failover", "least_test", "round_robin"] {
            var store = LXOverridesStore()
            var settings = LXProfileSettings()
            settings.urlTestDefault.mode = mode
            settings.adaptiveTolerancePercent = 30
            settings.minHoldSeconds = 30
            store.profiles["42"] = settings
            let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
            let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
            let pair = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Country" })
            XCTAssertEqual(pair["mode"] as? String, "fastest")
            XCTAssertEqual(pair["tolerance"] as? Bool, false)
            XCTAssertNil(pair["tolerance_percent"])
            XCTAssertNil(pair["min_hold"])
            let smart = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag })
            XCTAssertEqual(smart["mode"] as? String, "fastest")
            XCTAssertNil(smart["tolerance"])
            XCTAssertEqual(smart["priority_outbounds"] as? [String], ["Country"])
            XCTAssertEqual(smart["outbounds"] as? [String], ["Country","w"])
            XCTAssertEqual(smart["tolerance_percent"] as? Int, 30)
            let base = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Авто · Базовая" })
            XCTAssertEqual(base["mode"] as? String, mode == "round_robin" ? "balancer" : "fastest")
            if mode == "least_test" {
                XCTAssertNil(base["tolerance"])
                XCTAssertEqual(base["tolerance_percent"] as? Int, 30)
            } else {
                XCTAssertNil(base["tolerance_percent"])
            }
        }
    }

    func testLogicalPairKeepsOrdinaryFailoverAndSmartKeepsTierPriorities() throws {
        let source = """
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые","Country"],"default":"Авто · Базовая"},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["Country"],"mode":"failover"},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["w"],"mode":"failover"},
          {"type":"urltest","tag":"Country","outbounds":["Country #1","Country #2"],"mode":"failover"},
          {"type":"vless","tag":"Country #1"},{"type":"vless","tag":"Country #2"},{"type":"vless","tag":"w"}
        ]}
        """
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.urlTestDefault.mode = "round_robin"
        settings.urlTestDefault.pool = 2
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let pair = try XCTUnwrap(groups.first { ($0["tag"] as? String) == "Country" })
        XCTAssertEqual(pair["mode"] as? String, "failover")
        XCTAssertNil(pair["priority_outbounds"])
        XCTAssertNil(pair["balancer"])
        let smart = try XCTUnwrap(groups.first { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag })
        XCTAssertEqual(smart["mode"] as? String, "least_test")
        XCTAssertEqual(smart["priority_outbounds"] as? [String], ["Country"])
        XCTAssertEqual(smart["outbounds"] as? [String], ["Country","w"])

        // b53's generated flat pair migrates without changing source groups.
        var old = root
        var oldGroups = groups
        let index = try XCTUnwrap(oldGroups.firstIndex { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag })
        oldGroups[index]["priority_outbounds"] = ["Country #1","Country #2"]
        oldGroups[index]["outbounds"] = ["Country #1","Country #2","w"]
        old["outbounds"] = oldGroups
        let oldJSON = String(decoding: try JSONSerialization.data(withJSONObject: old), as: UTF8.self)
        let migrated = try LXProfileOverrides.apply(oldJSON, profileID: 42, storedJSON: store.encode())
        let migratedGroups = try XCTUnwrap(try parsed(migrated)["outbounds"] as? [[String: Any]])
        let migratedSmart = try XCTUnwrap(migratedGroups.first { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag })
        XCTAssertEqual(migratedSmart["outbounds"] as? [String], ["Country","w"])
        XCTAssertEqual(try LXProfileOverrides.apply(migrated, profileID: 42, storedJSON: store.encode()), migrated)
    }

    func testModeOverrideRejectsLeakedNativeAdaptiveFields() throws {
        let source = """
        {"outbounds":[
          {"type":"urltest","tag":"Auto","outbounds":["a","b"],"mode":"least_test",
           "tolerance":20,"tolerance_percent":25,"min_hold":"30s",
           "priority_outbounds":["a"],"passive_guard":true,
           "balancer":{"pool":2,"pool_tolerance":175}},
          {"type":"vless","tag":"a"},{"type":"vless","tag":"b"}
        ]}
        """
        for mode in ["failover", "round_robin"] {
            var store = LXOverridesStore()
            var settings = LXProfileSettings()
            settings.urlTestDefault.mode = mode
            store.profiles["42"] = settings
            let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
            let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
            let group = groups[0]
            XCTAssertEqual(group["mode"] as? String, mode)
            for field in ["tolerance", "tolerance_percent", "min_hold", "priority_outbounds"] {
                XCTAssertNil(group[field], "\(mode) leaked \(field)")
            }
            if mode == "failover" {
                XCTAssertNil(group["balancer"])
                XCTAssertEqual(group["passive_guard"] as? Bool, true)
            } else {
                XCTAssertNotNil(group["balancer"])
                XCTAssertNil(group["passive_guard"])
            }
        }
    }

    func testInheritedModeNormalizationWhenOtherOverrideChangesProfile() throws {
        let source = """
        {"outbounds":[
          {"type":"urltest","tag":"Failover","outbounds":["a"],"mode":"failover",
           "tolerance_percent":20,"min_hold":"30s","balancer":{"pool":2},"custom_extra":"keep"},
          {"type":"urltest","tag":"RoundRobin","outbounds":["a"],"mode":"round_robin",
           "tolerance":20,"priority_outbounds":["a"],"passive_guard":true},
          {"type":"urltest","tag":"Least","outbounds":["a"],"mode":"least_test",
           "balancer":{"pool":2},"tolerance_percent":20},
          {"type":"vless","tag":"a"}
        ]}
        """
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.probeURLs = "https://health.example/ping"
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertNil(groups[0]["tolerance_percent"])
        XCTAssertNil(groups[0]["min_hold"])
        XCTAssertNil(groups[0]["balancer"])
        XCTAssertEqual(groups[0]["custom_extra"] as? String, "keep")
        XCTAssertNil(groups[1]["tolerance"])
        XCTAssertNil(groups[1]["priority_outbounds"])
        XCTAssertNil(groups[1]["passive_guard"])
        XCTAssertNil(groups[2]["balancer"])
        XCTAssertEqual(groups[2]["tolerance_percent"] as? Int, 20)
        for group in groups.prefix(3) {
            XCTAssertEqual(group["urls"] as? [String], ["https://health.example/ping"])
        }
    }

    func testDNSAndWGOnOffPreserveMTU() throws {
        var store = LXOverridesStore()
        var profile = LXProfileSettings()
        profile.dnsGroups["dns"] = "fastest"
        profile.wgIdle = "on"
        store.profiles["42"] = profile
        var root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        var lx = try XCTUnwrap(root["lx"] as? [String: Any])
        XCTAssertEqual(lx["mtu_align"] as? String, "clamp")
        XCTAssertEqual(((lx["wg"] as? [String: Any])?["idle"] as? [String: Any])?["suspend"] as? String, "30s")
        profile.wgIdle = "off"
        store.profiles["42"] = profile
        root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        lx = try XCTUnwrap(root["lx"] as? [String: Any])
        XCTAssertNil(lx["wg"])
        XCTAssertEqual(lx["mtu_align"] as? String, "clamp")
        let dns = try XCTUnwrap(root["dns"] as? [String: Any])
        XCTAssertEqual((dns["servers"] as? [[String: Any]])?.first?["mode"] as? String, "fastest")
    }

    func testGlobalOverrideAndPerGroupException() throws {
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.urlTestDefault.mode = "failover"
        var gemini = LXURLTestOverride()
        gemini.mode = "least_test"
        settings.urlTests["Gemini"] = gemini
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertEqual(groups[0]["mode"] as? String, "failover")
        XCTAssertNil(groups[0]["balancer"])
        XCTAssertEqual(groups[1]["mode"] as? String, "least_test")
        XCTAssertEqual(groups[1]["interrupt_exist_connections"] as? Bool, nil)
    }

    func testExplicitProfileOptOutOfGlobal() throws {
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.urlTestDefault.mode = "least_test"
        var exclude = LXURLTestOverride()
        exclude.mode = "profile"
        settings.urlTests["Auto"] = exclude
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertEqual(groups[0]["mode"] as? String, "round_robin")
        XCTAssertNotNil(groups[0]["balancer"])
        XCTAssertEqual(groups[1]["mode"] as? String, "least_test")
    }

    func testGlobalRoundRobinParametersInheritedByGroups() throws {
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.urlTestDefault.mode = "round_robin"
        settings.urlTestDefault.pool = 4
        settings.urlTestDefault.poolTolerance = 175
        settings.urlTestDefault.sticky = false
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        for group in groups.prefix(2) {
            XCTAssertEqual(group["mode"] as? String, "round_robin")
            let balancer = try XCTUnwrap(group["balancer"] as? [String: Any])
            XCTAssertEqual(balancer["pool"] as? Int, 4)
            XCTAssertEqual(balancer["pool_tolerance"] as? Int, 175)
            XCTAssertEqual(balancer["sticky_hash"] as? [String], ["none"])
        }
    }

    func testLegacySavedSettingsDecodeAndRemainScoped() throws {
        let legacy = """
        {"profiles":{"42":{"urlTests":{"Auto":{"mode":"failover","pool":3,"poolTolerance":0,"sticky":true}},"dnsGroups":{},"wgIdle":"profile"}}}
        """
        let store = try LXOverridesStore.decode(legacy)
        XCTAssertEqual(store.profiles["42"]?.urlTestDefault.mode, "profile")
        let output = try LXProfileOverrides.apply(config, profileID: 42, storedJSON: legacy)
        let root = try parsed(output)
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertEqual(groups[0]["mode"] as? String, "failover")
        XCTAssertEqual(groups[1]["mode"] as? String, "failover")
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 43, storedJSON: legacy), config)
        XCTAssertNoThrow(try LXOverridesStore.decode(store.encode()))
    }


    func testSmartThreeTierChainAndLegacyMigration() throws {
        let source = #"""
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые","Ru 🔗 Авто","Авто · База → Белые"],"default":"Авто · База → Белые"},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["a"]},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["w"]},
          {"type":"urltest","tag":"Ru 🔗 Авто","outbounds":["c"]},
          {"type":"vless","tag":"a"},
          {"type":"vless","tag":"w"},
          {"type":"vless","tag":"c","detour":"ru"},
          {"type":"vless","tag":"ru"},
          {"type":"urltest","tag":"Авто · База → Белые","outbounds":["a","w"],"priority_outbounds":["a"],"mode":"least_test"}
        ]}
        """#
        let output = try LXProfileOverrides.apply(source, profileID: 42, storedJSON: "")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let smart = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag })
        XCTAssertEqual(smart["outbounds"] as? [String], ["a", "c", "w"])
        XCTAssertEqual(smart["priority_outbounds"] as? [String], ["a"])
        XCTAssertEqual(smart["secondary_priority_outbounds"] as? [String], ["c"])
        XCTAssertEqual(smart["tag"] as? String, "Авто · Умный")
        XCTAssertFalse(outbounds.contains { ($0["tag"] as? String) == "Авто · База → Белые" })
        let strategy = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Стратегия" })
        XCTAssertEqual(strategy["default"] as? String, "Авто · Умный")
        XCTAssertEqual(strategy["outbounds"] as? [String], ["Авто · Базовая", "Авто · Белые", "Ru 🔗 Авто", "Авто · Умный"])
        let result = try LXProfileOverrides.apply(output, profileID: 42, storedJSON: "")
        XCTAssertEqual(result, output)
    }

    func testWhiteFallbackInjectionAndBackwardCompatibility() throws {
        let source = """
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые"],"default":"Авто · Базовая"},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["a"],"mode":"failover","interval":"5s"},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["w"],"mode":"failover"},
          {"type":"vless","tag":"a"}, {"type":"vless","tag":"w"}
        ],"route":{"final":"Стратегия"}}
        """
        XCTAssertTrue(LXProfileOverrides.supportsWhiteFallback(source))
        // No settings or extra Apply action required: the group is available on first start.
        let transformed = try LXProfileOverrides.apply(source, profileID: 42, storedJSON: "")
        let root = try parsed(transformed)
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let reserve = try XCTUnwrap(outbounds.first(where: { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag }))
        XCTAssertEqual(reserve["priority_outbounds"] as? [String], ["a"])
        XCTAssertEqual(reserve["outbounds"] as? [String], ["a", "w"])
        XCTAssertEqual(reserve["interval"] as? String, "5s")
        XCTAssertEqual(reserve["interrupt_exist_connections"] as? Bool, false)
        let selector = try XCTUnwrap(outbounds.first(where: { ($0["tag"] as? String) == "Стратегия" }))
        XCTAssertEqual((selector["outbounds"] as? [String])?.last, LXProfileOverrides.preferredFallbackTag)
        XCTAssertEqual(selector["default"] as? String, "Авто · Базовая")
        XCTAssertEqual((root["route"] as? [String: Any])?["final"] as? String, "Стратегия")
        // Old per-profile toggle is ignored: both prior enabled and disabled
        // preferences produce the same effective group, with no duplicate.
        let legacyOn = #"{"profiles":{"42":{"whiteFallbackEnabled":true}}}"#
        let legacyOff = #"{"profiles":{"42":{"whiteFallbackEnabled":false}}}"#
        let withLegacyOn = try LXProfileOverrides.apply(source, profileID: 42, storedJSON: legacyOn)
        let withLegacyOff = try LXProfileOverrides.apply(source, profileID: 42, storedJSON: legacyOff)
        XCTAssertEqual(try parsed(withLegacyOn)["outbounds"] as? [[String: Any]] != nil, true)
        XCTAssertEqual(try parsed(withLegacyOff)["outbounds"] as? [[String: Any]] != nil, true)
        let onOutbounds = try XCTUnwrap(parsed(withLegacyOn)["outbounds"] as? [[String: Any]])
        let offOutbounds = try XCTUnwrap(parsed(withLegacyOff)["outbounds"] as? [[String: Any]])
        XCTAssertEqual(onOutbounds.filter { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag }.count, 1)
        XCTAssertEqual(offOutbounds.filter { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag }.count, 1)
        XCTAssertEqual(try LXProfileOverrides.apply(source, profileID: 12, storedJSON: ""), transformed)
    }

    func testSmartFallbackFlattensNestedURLTestGroupsAndDeduplicatesTiers() throws {
        let source = """
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые"]},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["base-a","Базовая подгруппа"],"url":"https://base.example/health","interval":"5s"},
          {"type":"urltest","tag":"Базовая подгруппа","outbounds":["base-b","base-c"],"url":"https://nested.example/health"},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["white-a","base-a"],"url":"https://white.example/health"},
          {"type":"vless","tag":"base-a"}, {"type":"vless","tag":"base-b"},
          {"type":"vless","tag":"base-c"}, {"type":"vless","tag":"white-a"}
        ],"route":{"final":"Стратегия"}}
        """
        XCTAssertTrue(LXProfileOverrides.supportsWhiteFallback(source))
        let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: ""))
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let smart = try XCTUnwrap(outbounds.first {
            ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag
        })
        XCTAssertEqual(smart["outbounds"] as? [String], ["base-a", "base-b", "base-c", "white-a"])
        XCTAssertEqual(smart["priority_outbounds"] as? [String], ["base-a", "base-b", "base-c"])
        XCTAssertEqual(smart["mode"] as? String, "least_test")
        XCTAssertEqual(smart["interval"] as? String, "5s")
        XCTAssertEqual(
            smart["urls"] as? [String],
            ["https://base.example/health", "https://nested.example/health", "https://white.example/health"]
        )
        // Source groups are retained, but Smart no longer nests them.
        XCTAssertEqual(
            outbounds.first(where: { ($0["tag"] as? String) == "Авто · Базовая" })?["outbounds"] as? [String],
            ["base-a", "Базовая подгруппа"]
        )
        XCTAssertEqual(
            outbounds.first(where: { ($0["tag"] as? String) == "Авто · Белые" })?["outbounds"] as? [String],
            ["white-a", "base-a"]
        )
    }

    func testSmartFallbackMigratesPreviousNestedGeneratedGroup() throws {
        let source = """
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые","Авто · База → Белые"]},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["a"]},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["w"]},
          {"type":"urltest","tag":"Авто · База → Белые","outbounds":["Авто · Базовая","Авто · Белые"],"mode":"least_test","priority_outbounds":["Авто · Базовая"]},
          {"type":"vless","tag":"a"}, {"type":"vless","tag":"w"}
        ],"route":{"final":"Стратегия"}}
        """
        var settings = LXProfileSettings()
        settings.urlTestDefault.mode = "round_robin"
        settings.urlTestDefault.pool = 2
        var store = LXOverridesStore()
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let smartGroups = outbounds.filter {
            ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag
        }
        XCTAssertEqual(smartGroups.count, 1)
        XCTAssertEqual(smartGroups.first?["outbounds"] as? [String], ["a", "w"])
        XCTAssertEqual(smartGroups.first?["priority_outbounds"] as? [String], ["a"])
        XCTAssertEqual(smartGroups.first?["mode"] as? String, "least_test")
        XCTAssertNil(smartGroups.first?["balancer"])
        XCTAssertEqual(outbounds.first(where: { ($0["tag"] as? String) == "Авто · Базовая" })?["mode"] as? String, "round_robin")
        let selector = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Стратегия" })
        XCTAssertEqual(
            (selector["outbounds"] as? [String])?.filter { $0 == LXProfileOverrides.preferredFallbackTag }.count,
            1
        )
    }

    func testWhiteFallbackRequiresBothGroupsAndRootSelector() throws {
        XCTAssertFalse(LXProfileOverrides.supportsWhiteFallback(config))
        // Unrelated profiles remain byte-identical, even without saved settings.
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 42, storedJSON: ""), config)
    }
    func testInspectorAndInvalidOptions() throws {
        let summary = try LXProfileOverrides.inspect(config)
        XCTAssertEqual(summary.urlTests.map(\.tag), ["Auto", "Gemini"])
        XCTAssertEqual(summary.dnsGroups.map(\.tag), ["dns"])
        XCTAssertEqual(summary.wireGuardCount, 1)
        XCTAssertEqual(summary.chainCount, 1)
        XCTAssertEqual(summary.xhttpCount, 1)
        XCTAssertEqual(summary.encryptedVlessCount, 1)
        var store = LXOverridesStore()
        var profile = LXProfileSettings()
        var item = LXURLTestOverride()
        item.mode = "round_robin"
        item.pool = -1
        profile.urlTests["Auto"] = item
        store.profiles["42"] = profile
        XCTAssertThrowsError(try LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        XCTAssertThrowsError(try LXProfileOverrides.apply("invalid json", profileID: 42, storedJSON: store.encode()))
    }
    func testAdaptiveHealthOverridesOnlyLeastTestAndKeepSource() throws {
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        var auto = LXURLTestOverride()
        auto.mode = "least_test"
        settings.urlTests["Auto"] = auto
        settings.adaptiveTolerancePercent = 30
        settings.minHoldSeconds = 30
        settings.probeURLs = "https://example.org/generate_204, https://example.net/health"
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        XCTAssertEqual(groups[0]["mode"] as? String, "least_test")
        XCTAssertEqual(groups[0]["tolerance_percent"] as? Int, 30)
        XCTAssertEqual(groups[0]["min_hold"] as? String, "30s")
        XCTAssertEqual(groups[0]["urls"] as? [String], ["https://example.org/generate_204", "https://example.net/health"])
        XCTAssertNil(groups[0]["url"])
        XCTAssertNil(groups[1]["tolerance_percent"])
        XCTAssertNil(groups[1]["min_hold"])
        XCTAssertEqual(groups[1]["mode"] as? String, "failover")
        XCTAssertEqual(groups[1]["urls"] as? [String], ["https://example.org/generate_204", "https://example.net/health"])
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 41, storedJSON: store.encode()), config)
    }

    func testAdaptiveHealthInvalidURLAndBackwardCompatibility() throws {
        let oldJSON = #"{"profiles":{"42":{"urlTests":{},"dnsGroups":{},"wgIdle":"profile"}}}"#
        let oldStore = try LXOverridesStore.decode(oldJSON)
        XCTAssertEqual(oldStore.profiles["42"]?.adaptiveTolerancePercent, 0)
        XCTAssertEqual(oldStore.profiles["42"]?.minHoldSeconds, 0)
        XCTAssertEqual(oldStore.profiles["42"]?.probeURLs, "")
        for urls in ["https://example.org,https://example.org",
                     "ftp://example.org",
                     "http://a,http://b,http://c,http://d"] {
            var settings = LXProfileSettings()
            settings.probeURLs = urls
            var store = LXOverridesStore()
            store.profiles["42"] = settings
            XCTAssertThrowsError(try LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        }
    }

    func testGeneratedSmartFallbackReceivesAdaptiveHealthOverrides() throws {
        let source = """
        {"outbounds":[
          {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые"]},
          {"type":"urltest","tag":"Авто · Базовая","outbounds":["a"],"mode":"failover"},
          {"type":"urltest","tag":"Авто · Белые","outbounds":["b"],"mode":"failover"},
          {"type":"vless","tag":"a"}, {"type":"vless","tag":"b"}
        ],"route":{"final":"Стратегия"}}
        """
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.adaptiveTolerancePercent = 30
        settings.minHoldSeconds = 30
        settings.probeURLs = "https://example.org/health,https://example.net/health"
        store.profiles["42"] = settings
        let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let smart = try XCTUnwrap(outbounds.first(where: { ($0["tag"] as? String) == LXProfileOverrides.preferredFallbackTag }))
        XCTAssertEqual(smart["mode"] as? String, "least_test")
        XCTAssertEqual(smart["outbounds"] as? [String], ["a", "b"])
        XCTAssertEqual(smart["priority_outbounds"] as? [String], ["a"])
        XCTAssertEqual(smart["tolerance_percent"] as? Int, 30)
        XCTAssertEqual(smart["min_hold"] as? String, "30s")
        XCTAssertEqual(smart["urls"] as? [String], ["https://example.org/health", "https://example.net/health"])
        XCTAssertEqual(outbounds.first(where: { ($0["tag"] as? String) == "Авто · Базовая" })?["mode"] as? String, "failover")
    }

    func testPassiveGuardOptInSkipsRoundRobinAndPersistsPerProfile() throws {
        let oldJSON = #"{"profiles":{"42":{"urlTests":{},"dnsGroups":{},"wgIdle":"profile"}}}"#
        XCTAssertEqual(try LXOverridesStore.decode(oldJSON).profiles["42"]?.passiveGuardEnabled, false)
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 42, storedJSON: ""), config)

        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.passiveGuardEnabled = true
        store.profiles["42"] = settings
        let applied = try parsed(LXProfileOverrides.apply(config, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(applied["outbounds"] as? [[String: Any]])
        XCTAssertNil(groups[0]["passive_guard"]) // round_robin rejects guard
        XCTAssertEqual(groups[1]["passive_guard"] as? Bool, true) // failover
        XCTAssertEqual(try LXProfileOverrides.apply(config, profileID: 41, storedJSON: store.encode()), config)
    }

    func testGeneratedSmartFallbackReceivesPassiveGuardWhenEnabled() throws {
        let source = """
        {"outbounds":[
            {"type":"selector","tag":"Стратегия","outbounds":["Авто · Базовая","Авто · Белые"]},
            {"type":"urltest","tag":"Авто · Базовая","outbounds":["a"],"mode":"least_test"},
            {"type":"urltest","tag":"Авто · Белые","outbounds":["b"],"mode":"failover"},
            {"type":"vless","tag":"a"}, {"type":"vless","tag":"b"}
        ],"route":{"final":"Стратегия"}}
        """
        var store = LXOverridesStore()
        var settings = LXProfileSettings()
        settings.passiveGuardEnabled = true
        store.profiles["42"] = settings
        let applied = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
        let groups = try XCTUnwrap(applied["outbounds"] as? [[String: Any]])
        for tag in ["Авто · Базовая", "Авто · Белые", LXProfileOverrides.preferredFallbackTag] {
            XCTAssertEqual(
                groups.first(where: { ($0["tag"] as? String) == tag })?["passive_guard"] as? Bool,
                true
            )
        }
    }


    func testDashboardResiliencePresetPreservesOtherProfileOverrides() throws {
        var store = LXOverridesStore()
        var current = LXProfileSettings()
        current.geminiChainsEnabled = true
        current.probeURLs = "https://example.org/health"
        current.urlTestDefault.mode = "failover"
        var customGroup = LXURLTestOverride()
        customGroup.mode = "least_test"
        current.urlTests["Gemini"] = customGroup
        current.dnsGroups["dns"] = "stable"
        store.profiles["42"] = current

        var otherProfile = LXProfileSettings()
        otherProfile.applyResiliencePreset("antiblock")
        store.profiles["77"] = otherProfile

        current.applyResiliencePreset("balance")
        store.profiles["42"] = current
        let saved = try LXOverridesStore.decode(store.encode())

        XCTAssertEqual(saved.profiles["42"]?.resiliencePreset, "balance")
        XCTAssertEqual(saved.profiles["42"]?.adaptiveTolerancePercent, 20)
        XCTAssertEqual(saved.profiles["42"]?.minHoldSeconds, 30)
        XCTAssertEqual(saved.profiles["42"]?.passiveGuardEnabled, false)
        XCTAssertEqual(saved.profiles["42"]?.geminiChainsEnabled, true)
        XCTAssertEqual(saved.profiles["42"]?.probeURLs, "https://example.org/health")
        XCTAssertEqual(saved.profiles["42"]?.urlTestDefault.mode, "failover")
        XCTAssertEqual(saved.profiles["42"]?.urlTests["Gemini"]?.mode, "least_test")
        XCTAssertEqual(saved.profiles["42"]?.dnsGroups["dns"], "stable")
        XCTAssertEqual(saved.profiles["77"], otherProfile)

        current.applyResiliencePreset("economy") // Stable label, legacy storage ID.
        XCTAssertEqual(current.adaptiveTolerancePercent, 0)
        XCTAssertEqual(current.minHoldSeconds, 60)
        XCTAssertEqual(current.passiveGuardEnabled, false)

        current.applyResiliencePreset("antiblock")
        XCTAssertEqual(current.adaptiveTolerancePercent, 35)
        XCTAssertEqual(current.minHoldSeconds, 10)
        XCTAssertEqual(current.passiveGuardEnabled, true)
    }



    func testLegacyFalsePoliciesInheritSourceConfiguration() throws {
        let source = """
        {"outbounds":[
          {"type":"urltest","tag":"Auto","outbounds":["a"],"mode":"least_test","tolerance_percent":25,"min_hold":"20s","passive_guard":true},
          {"type":"urltest","tag":"Gemini+","outbounds":["a"]},
          {"type":"selector","tag":"Gemini","outbounds":["Gemini • Chain • A"]},
          {"type":"chain","tag":"Gemini • Chain • A","outbounds":["a","a"]},
          {"type":"vless","tag":"a"}
        ]}
        """
        let legacy = #"{"profiles":{"42":{"adaptiveTolerancePercent":0,"minHoldSeconds":0,"passiveGuardEnabled":false,"geminiChainsEnabled":false}}}"#
        let settings = try XCTUnwrap(LXOverridesStore.decode(legacy).profiles["42"])
        XCTAssertNil(settings.adaptiveToleranceOverride)
        XCTAssertNil(settings.minHoldOverride)
        XCTAssertNil(settings.passiveGuardOverride)
        XCTAssertNil(settings.geminiChainsOverride)
        XCTAssertEqual(try LXProfileOverrides.apply(source, profileID: 42, storedJSON: legacy), source)
    }

    func testExplicitOffPoliciesArePersistedAndRemoveSourceFields() throws {
        let source = """
        {"outbounds":[
          {"type":"urltest","tag":"Auto","outbounds":["a"],"mode":"least_test","tolerance_percent":25,"min_hold":"20s","passive_guard":true},
          {"type":"selector","tag":"Стратегия","outbounds":["Auto"]},
          {"type":"urltest","tag":"Gemini+","outbounds":["a"]},
          {"type":"selector","tag":"Gemini","outbounds":["Gemini • Chain • A"]},
          {"type":"chain","tag":"Gemini • Chain • A","outbounds":["a","a"]},
          {"type":"vless","tag":"a"}
        ],"route":{"final":"Стратегия"}}
        """
        var settings = LXProfileSettings()
        settings.adaptiveToleranceOverride = false
        settings.minHoldOverride = false
        settings.passiveGuardOverride = false
        settings.geminiChainsOverride = false
        var store = LXOverridesStore()
        store.profiles["42"] = settings
        let saved = try LXOverridesStore.decode(store.encode()).profiles["42"]
        XCTAssertEqual(saved?.adaptiveToleranceOverride, false)
        XCTAssertEqual(saved?.minHoldOverride, false)
        XCTAssertEqual(saved?.passiveGuardOverride, false)
        XCTAssertEqual(saved?.geminiChainsOverride, false)

        let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
        let outbounds = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        let auto = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Auto" })
        XCTAssertNil(auto["tolerance_percent"])
        XCTAssertNil(auto["min_hold"])
        XCTAssertNil(auto["passive_guard"])
        let geminiRoot = try XCTUnwrap(outbounds.first { ($0["tag"] as? String) == "Gemini" })
        XCTAssertFalse((geminiRoot["outbounds"] as? [String] ?? []).contains("Gemini • Chain • A"))
        XCTAssertFalse(outbounds.contains { ($0["tag"] as? String) == "Gemini • Chain • A" })
    }

    func testModeSwitchStripsIncompatibleURLTestOptions() throws {
        let source = """
        {"outbounds":[
          {"type":"urltest","tag":"Auto","outbounds":["a"],"mode":"least_test",
           "tolerance":50,"tolerance_percent":25,"min_hold":"20s",
           "priority_outbounds":["a"],"passive_guard":true},
          {"type":"vless","tag":"a"}
        ]}
        """
        for mode in ["failover", "round_robin"] {
            var settings = LXProfileSettings()
            var override = LXURLTestOverride()
            override.mode = mode
            settings.urlTests["Auto"] = override
            var store = LXOverridesStore()
            store.profiles["42"] = settings
            let root = try parsed(LXProfileOverrides.apply(source, profileID: 42, storedJSON: store.encode()))
            let group = try XCTUnwrap((root["outbounds"] as? [[String: Any]])?.first)
            XCTAssertEqual(group["mode"] as? String, mode)
            for key in ["tolerance", "tolerance_percent", "min_hold", "priority_outbounds"] {
                XCTAssertNil(group[key], "\(mode) must remove incompatible \(key)")
            }
            if mode == "round_robin" {
                XCTAssertNil(group["passive_guard"])
                XCTAssertNotNil(group["balancer"])
            } else {
                XCTAssertEqual(group["passive_guard"] as? Bool, true)
                XCTAssertNil(group["balancer"])
            }
        }
    }

    func testDesiredSnapshotRejectsStaleRollbackWhenOnlyNonConfigOptionChanged() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(ExtensionStartOptions.snapshotFileName)

        let original: [String: NSObject] = [
            "configContent": NSString(string: "same-config"),
            "systemProxyEnabled": NSNumber(value: false),
        ]
        let newer: [String: NSObject] = [
            "configContent": NSString(string: "same-config"),
            "systemProxyEnabled": NSNumber(value: true),
        ]

        try ExtensionStartOptions.writeSnapshot(original, to: url, expectedCurrent: nil)
        try ExtensionStartOptions.writeSnapshot(newer, to: url, expectedCurrent: original)

        XCTAssertThrowsError(
            try ExtensionStartOptions.writeSnapshot(original, to: url, expectedCurrent: original)
        )

        let stored = try XCTUnwrap(ExtensionStartOptions.readSnapshot(from: url))
        XCTAssertEqual(stored["systemProxyEnabled"] as? Bool, true)
    }

    func testDesiredSnapshotAllowsIdempotentCommitButRejectsMissingExpectedSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(ExtensionStartOptions.snapshotFileName)

        let candidate: [String: NSObject] = [
            "configContent": NSString(string: "same-config"),
            "includeAllNetworks": NSNumber(value: false),
        ]

        try ExtensionStartOptions.writeSnapshot(candidate, to: url, expectedCurrent: nil)
        // Repeating the same commit is safe even if the original expected
        // snapshot has already been replaced by this exact candidate.
        try ExtensionStartOptions.writeSnapshot(candidate, to: url, expectedCurrent: nil)

        let missingURL = directory.appendingPathComponent("missing.plist")
        XCTAssertThrowsError(
            try ExtensionStartOptions.writeSnapshot(candidate, to: missingURL, expectedCurrent: candidate)
        )
    }
    private var studioFixture: String {
        """
        {"outbounds":[{"type":"direct","tag":"direct"},{"type":"vless","tag":"one","server":"one.example","server_port":443},{"type":"vless","tag":"two","server":"two.example","server_port":443},{"type":"selector","tag":"Auto","outbounds":["one","two"]}],"route":{"final":"Auto","rules":[{"domain_suffix":["example.org"],"action":"route","outbound":"Auto"},{"ip_cidr":["10.7.0.1/32"],"action":"reject"}]},"dns":{"servers":[{"type":"local","tag":"local"},{"type":"https","tag":"secure","server":"1.1.1.1"}],"final":"local","rules":[{"domain_suffix":["example.org"],"server":"local"}]},"endpoints":[{"type":"tailscale","tag":"tailscale"}],"future":{"keep":null,"flag":false,"zero":0,"ordered":[2,1]}}
        """
    }

    func testStudioNoOpAndProfileIsolation() throws {
        XCTAssertEqual(try LXStudioConfiguration.apply(studioFixture, edits: []), studioFixture)
        let field = try XCTUnwrap(LXStudioConfiguration.fields(studioFixture).first { $0.title == "Маршрут по умолчанию" })
        let edit = try XCTUnwrap(field.edit(value: ["direct"]))
        var store = LXOverridesStore()
        store.studioEdits = ["42": [edit]]
        let raw = try store.encode()
        XCTAssertEqual(try LXProfileOverrides.apply(studioFixture, profileID: 99, storedJSON: raw), studioFixture)
        let applied = try parsed(LXProfileOverrides.apply(studioFixture, profileID: 42, storedJSON: raw))
        XCTAssertEqual((applied["route"] as? [String: Any])?["final"] as? String, "direct")
        XCTAssertEqual(applied["future"] as? NSDictionary, try parsed(studioFixture)["future"] as? NSDictionary)
    }

    func testStudioRuleIdentitySurvivesReorderButNotChangedCondition() throws {
        let field = try XCTUnwrap(LXStudioConfiguration.fields(studioFixture).first { $0.section == "Маршрутизация" && $0.title == "Правило 1" })
        let edit = try XCTUnwrap(field.edit(value: ["direct"]))
        var root = try parsed(studioFixture)
        var route = try XCTUnwrap(root["route"] as? [String: Any])
        var rules = try XCTUnwrap(route["rules"] as? [[String: Any]])
        rules.swapAt(0, 1)
        route["rules"] = rules; root["route"] = route
        let reordered = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        let result = try parsed(LXStudioConfiguration.apply(reordered, edits: [edit]))
        let resultRules = try XCTUnwrap((result["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        XCTAssertEqual(resultRules[0]["action"] as? String, "reject")
        XCTAssertEqual(resultRules[1]["outbound"] as? String, "direct")
        rules[1]["domain_suffix"] = ["different.example"]
        route["rules"] = rules; root["route"] = route
        let changed = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        XCTAssertThrowsError(try LXStudioConfiguration.apply(changed, edits: [edit]))
    }

    func testStudioPoolDeltaRebasesAndRejectsChangedSelectedLeaf() throws {
        let field = try XCTUnwrap(LXStudioConfiguration.fields(studioFixture).first { $0.section == "Группы" && $0.title == "Auto" })
        let edit = try XCTUnwrap(field.edit(value: ["two"]))
        var root = try parsed(studioFixture)
        var outs = try XCTUnwrap(root["outbounds"] as? [[String: Any]])
        outs.insert(["type":"vless","tag":"three","server":"three.example","server_port":443], at: 3)
        outs[4]["outbounds"] = ["one","two","three"]; root["outbounds"] = outs
        let refreshed = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        let result = try parsed(LXStudioConfiguration.apply(refreshed, edits: [edit]))
        let group = try XCTUnwrap((result["outbounds"] as? [[String: Any]])?.last)
        XCTAssertEqual(group["outbounds"] as? [String], ["two","three"])
        let route = try XCTUnwrap(LXStudioConfiguration.fields(studioFixture).first { $0.title == "Маршрут по умолчанию" })
        let selectLeaf = try XCTUnwrap(route.edit(value: ["one"]))
        outs[1]["server"] = "replacement.example"; root["outbounds"] = outs
        let replacement = String(decoding: try JSONSerialization.data(withJSONObject: root), as: UTF8.self)
        XCTAssertThrowsError(try LXStudioConfiguration.apply(replacement, edits: [selectLeaf]))
    }

    func testStudioDNSAndTailscalePreserveUnrelatedFields() throws {
        let fields = try LXStudioConfiguration.fields(studioFixture)
        let dns = try XCTUnwrap(fields.first { $0.title == "Резервный DNS" })
        let tail = try XCTUnwrap(fields.first { $0.section == "Локальные сети" })
        let edits = try [XCTUnwrap(dns.edit(value: ["secure"])), XCTUnwrap(tail.edit(value: ["Auto"]))]
        let result = try parsed(LXStudioConfiguration.apply(studioFixture, edits: edits))
        XCTAssertEqual((result["dns"] as? [String: Any])?["final"] as? String, "secure")
        XCTAssertEqual((result["endpoints"] as? [[String: Any]])?.first?["detour"] as? String, "Auto")
        XCTAssertEqual(result["route"] as? NSDictionary, try parsed(studioFixture)["route"] as? NSDictionary)
        XCTAssertEqual(result["outbounds"] as? NSArray, try parsed(studioFixture)["outbounds"] as? NSArray)
    }


    func testTrafficProfilesFromAcceptedJSONAndNoOp() throws {
        let profiles = try LXStudioTrafficProfiles.profiles(studioFixture)
        let shared = try XCTUnwrap(profiles.first { $0.title == "example.org" })
        XCTAssertEqual(shared.uses.count, 2)
        XCTAssertEqual(profiles.count, 2)
        XCTAssertNil(try shared.edit(values: Dictionary(uniqueKeysWithValues: shared.fields.map { ($0.id, $0.values) })))
        XCTAssertEqual(try LXStudioConfiguration.apply(studioFixture, edits: []), studioFixture)
    }

    func testTrafficProfileEditUpdatesSharedConditionsAndPreservesActions() throws {
        let shared = try XCTUnwrap(LXStudioTrafficProfiles.profiles(studioFixture).first { $0.title == "example.org" })
        let field = try XCTUnwrap(shared.fields.first { $0.key == "domain_suffix" })
        let edit = try XCTUnwrap(shared.edit(values: [field.id: ["new.example", "second.example"]]))
        let routeField = try XCTUnwrap(LXStudioConfiguration.fields(studioFixture).first { $0.section == "Маршрутизация" && $0.title == "Правило 1" })
        let routeEdit = try XCTUnwrap(routeField.edit(value: ["direct"]))
        let applied = try parsed(LXStudioConfiguration.apply(studioFixture, edits: [edit, routeEdit]))
        let route = try XCTUnwrap((applied["route"] as? [String: Any])?["rules"] as? [[String: Any]])
        let dns = try XCTUnwrap((applied["dns"] as? [String: Any])?["rules"] as? [[String: Any]])
        XCTAssertEqual(route[0]["domain_suffix"] as? [String], ["new.example", "second.example"])
        XCTAssertEqual(dns[0]["domain_suffix"] as? [String], ["new.example", "second.example"])
        XCTAssertEqual(route[0]["outbound"] as? String, "direct")
        XCTAssertEqual(route[1]["action"] as? String, "reject")
        XCTAssertEqual(dns[0]["server"] as? String, "local")
        XCTAssertEqual(applied["future"] as? NSDictionary, try parsed(studioFixture)["future"] as? NSDictionary)
    }

    func testTrafficProfileNestedLogicAndTypes() throws {
        let source = """
        {"route":{"rules":[{"type":"logical","mode":"and","rules":[{"rule_set":["telegram","apple"]},{"type":"logical","mode":"or","rules":[{"port":[443,8443],"invert":false},{"domain_suffix":["google.com"]}]}],"action":"route","outbound":"proxy"}]}}
        """
        let profile = try XCTUnwrap(LXStudioTrafficProfiles.profiles(source).first)
        let port = try XCTUnwrap(profile.fields.first { $0.key == "port" })
        let invert = try XCTUnwrap(profile.fields.first { $0.key == "invert" })
        let logic = try XCTUnwrap(profile.fields.first { $0.key == "mode" && $0.path.isEmpty })
        let edit = try XCTUnwrap(profile.edit(values: [port.id: ["80"], invert.id: ["true"], logic.id: ["or"]]))
        let applied = try parsed(LXStudioConfiguration.apply(source, edits: [edit]))
        let outer = try XCTUnwrap(((applied["route"] as? [String: Any])?["rules"] as? [[String: Any]])?.first)
        let children = try XCTUnwrap(outer["rules"] as? [[String: Any]])
        let nested = try XCTUnwrap(children[1]["rules"] as? [[String: Any]])
        XCTAssertEqual(outer["mode"] as? String, "or")
        XCTAssertEqual(children[0]["rule_set"] as? [String], ["telegram","apple"])
        XCTAssertEqual(children[1]["mode"] as? String, "or")
        XCTAssertEqual(nested[0]["port"] as? [Int], [80])
        XCTAssertEqual(nested[0]["invert"] as? Bool, true)
        XCTAssertEqual(nested[1]["domain_suffix"] as? [String], ["google.com"])
        XCTAssertEqual(outer["outbound"] as? String, "proxy")
        XCTAssertThrowsError(try profile.edit(values: [port.id: ["not-a-number"]]))
    }

    func testTrafficProfileRejectsChangedMatchOnRefresh() throws {
        let profile = try XCTUnwrap(LXStudioTrafficProfiles.profiles(studioFixture).first { $0.title == "example.org" })
        let field = try XCTUnwrap(profile.fields.first { $0.key == "domain_suffix" })
        let edit = try XCTUnwrap(profile.edit(values: [field.id: ["new.example"]]))
        let changed = studioFixture.replacingOccurrences(of: "example.org", with: "different.example")
        XCTAssertThrowsError(try LXStudioConfiguration.apply(changed, edits: [edit]))
    }

    func testTrafficPresentationNamesDoNotMergeDifferentServices() throws {
        let json = """
        {"route":{"rules":[
          {"rule_set":["apple-domains"],"outbound":"direct"},
          {"domain_suffix":["icloud.com"],"outbound":"proxy"},
          {"domain_suffix":["google.com"],"outbound":"proxy"},
          {"domain":["mail.google.com"],"outbound":"direct"},
          {"domain":["ai.google.dev"],"outbound":"proxy"},
          {"domain_suffix":["googlevideo.com","youtube.com","ytimg.com"],"outbound":"proxy"},
          {"rule_set":["telegram-ips"],"outbound":"proxy"},
          {"rule_set":["corp-1-domains"],"outbound":"direct"},
          {"rule_set":["corp-2-domains"],"outbound":"direct"}
        ]}}
        """
        let profiles = try LXStudioTrafficProfiles.profiles(json)
        XCTAssertEqual(profiles.map { $0.presentation.title }, ["Apple","Apple","Google","Gmail","Gemini","YouTube","Telegram","Corp 1","Corp 2"])
        XCTAssertEqual(profiles[0].presentation.key, profiles[1].presentation.key)
        XCTAssertNotEqual(profiles[0].id, profiles[1].id)
        XCTAssertNotEqual(profiles[2].presentation.key, profiles[3].presentation.key)
        XCTAssertEqual(try LXStudioConfiguration.apply(json, edits: []), json)
    }

    func testTrafficPresentationStableServiceKeyAndTechnicalNames() throws {
        let first = """
        {"route":{"rules":[{"rule_set":["apple-domains"],"outbound":"direct"},{"protocol":"dns","action":"hijack-dns"},{"ip_is_private":true,"outbound":"direct"},{"ip_cidr":["10.1.0.0/16"],"outbound":"direct"}]}}
        """
        let profiles = try LXStudioTrafficProfiles.profiles(first)
        XCTAssertEqual(profiles.map { $0.presentation.title }, ["Apple","DNS","Локальные сети","Локальные сети"])
        XCTAssertTrue(profiles.dropFirst().allSatisfy { $0.presentation.technical })
        let second = first.replacingOccurrences(of: "apple-domains", with: "apple-ips")
        let updated = try LXStudioTrafficProfiles.profiles(second)
        XCTAssertEqual(profiles[0].presentation.key, updated[0].presentation.key)
        XCTAssertNotEqual(profiles[0].id, updated[0].id)
        XCTAssertEqual(try LXStudioConfiguration.apply(second, edits: []), second)
    }

    func testTrafficPresentationUsesGeneratorIdentities() throws {
        let json = """
        {"route":{"rules":[
          {"rule_set":["blocked-ru-domains"],"outbound":"proxy"},
          {"rule_set":["ru-domains"],"outbound":"direct"},
          {"rule_set":["whitelist-domains"],"outbound":"direct"},
          {"ip_cidr":["172.28.0.0/16"],"outbound":"corporate-vpn"},
          {"ip_cidr":["172.16.0.0/16"],"outbound":"cd-vpn"},
          {"ip_cidr":["100.64.0.0/10"],"outbound":"tailscale"},
          {"ip_cidr":["173.194.48.132/32"],"outbound":"proxy"},
          {"ip_cidr":["10.7.0.1/32"],"action":"reject"},
          {"domain":["ai.google.dev","aisandbox-pa.googleapis.com"],"outbound":"proxy"},
          {"domain_suffix":["google.com","gemini.google.com"],"outbound":"proxy"}
        ]}}
        """
        let profiles = try LXStudioTrafficProfiles.profiles(json)
        XCTAssertEqual(profiles.map { $0.presentation.title }, ["Заблокированные ресурсы","Россия","Белые списки","Corp 1","Corp 2","Tailscale","YouTube","LocalDev","Gemini","Google"])
        XCTAssertEqual(try LXStudioConfiguration.apply(json, edits: []), json)
    }
}
