#if os(iOS)
import Foundation
import CryptoKit
import WebKit
import Libbox
import Library

/// Executes the pinned alpha.61 generator in
/// a network-disabled ephemeral WebKit context. Only native URLSession fetches
/// the source subscription. No token, subscription or generated JSON is logged.
@MainActor
public final class LocalGeneratorEngine: NSObject, WKNavigationDelegate {
    public struct Result: Decodable {
        public let ok: Bool
        public let json: String?
        public let nodeCount: Int?
        public let sourceNodeCount: Int?
        public let error: String?
        let catalog: [CS01Row]?
        let profiles: [CS01ProviderProfile]?
        let generationError: String?
        let privateDocuments: CS01PrivateDocuments?
    }

    public enum GeneratorError: LocalizedError {
        case invalidInput(String)
        case javascriptUnavailable
        case generation(String)
        case httpUnavailable

        public var errorDescription: String? {
            switch self {
            case let .invalidInput(message): message
            case .javascriptUnavailable: "Изолированный JS-движок не смог обработать генератор."
            case let .generation(code): "Генератор отклонил настройки или подписку: \(code)"
            case .httpUnavailable: "Источник подписки временно недоступен"
            }
        }
    }

    private var webView: WKWebView?
    private var pageContinuation: CheckedContinuation<Void, Error>?
    private var pageTimeoutTask: Task<Void, Never>?
    private var generationInProgress = false
    private var pageReady = false

    // Constrain the response *during* streaming, not only after URLSession
    // has already allocated the entire HTTP body.
    static func appendLimitedSubscriptionByte(
        _ byte: UInt8, to data: inout Data, limit: Int = 2 * 1024 * 1024
    ) throws {
        guard data.count < limit else {
            throw GeneratorError.invalidInput("Подписка превышает лимит 2 МБ")
        }
        data.append(byte)
    }

    public static func parseVariables(_ input: String) throws -> [String: String] {
        guard input.utf8.count <= 120_000 else {
            throw GeneratorError.invalidInput("Переменные окружения слишком длинные")
        }
        var result: [String: String] = [:]
        for (index, line) in input.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard let equals = trimmed.firstIndex(of: "=") else {
                throw GeneratorError.invalidInput("Строка \(index + 1): ожидается KEY=VALUE")
            }
            let key = String(trimmed[..<equals]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: equals)...])
            guard !key.isEmpty,
                  key.first?.isLetter == true || key.first == "_",
                  key.utf8.allSatisfy({ c in
                      (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 95
                  }) else {
                throw GeneratorError.invalidInput("Строка \(index + 1): неверное имя переменной")
            }
            guard result[key] == nil else {
                throw GeneratorError.invalidInput("Повторяется переменная \(key)")
            }
            result[key] = value
        }
        return result
    }

    // Validate the real graph separately from catalog processing. The iOS
    // Libbox cannot attest Windows-only profile options; leave that state unknown.
    static func validateGraph(_ json: String, query: [String:String]) async throws -> Bool? {
        guard query["platform"] != "windows" else { return nil }
        do {
            try await BlockingIO.run {
                var error: NSError?
                LibboxCheckConfig(try LXProfileOverrides.normalizeWireGuardIdleForLX36(json), &error)
                if let error { throw error }
            }
            return true
        } catch {
            // Core errors can contain private endpoints or credentials.
            throw GeneratorError.generation("CORE_CONFIG_VALIDATION_FAILED")
        }
    }

    /// The body is already fetched by URLSession, or pasted by the user.
    public func generate(
        variables: [String: String], subscription: String,
        query: [String: String]
    ) async throws -> Result {
        try await execute(variables: variables, subscription: subscription, query: query)
    }

    func execute(variables: [String: String], subscription: String, query: [String: String], policy: CS01Policy = .init(), preview: Bool = false, inspect: Bool = false, captureDocuments: Bool = false) async throws -> Result {
        let body = subscription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty && body.utf8.count <= 2 * 1024 * 1024 else {
            throw GeneratorError.invalidInput("Пустая подписка или превышен лимит 2 МБ")
        }
        guard !generationInProgress else {
            throw GeneratorError.generation("GENERATOR_BUSY")
        }
        generationInProgress = true
        // Decode and verify the bundled script BEFORE starting WebKit.
        // A corrupted bundle must not create an orphaned WebContent process.
        defer {
            generationInProgress = false
            pageTimeoutTask?.cancel()
            pageTimeoutTask = nil
        }
        let script = try LocalGeneratorBundle.javascript()
        try Task.checkCancellation()
        // Never embed untrusted input into executable JavaScript source.
        // The payload is UTF-8 JSON, then Base64-encoded and decoded in WebKit.
        let policyData = try JSONEncoder().encode(policy)
        guard policyData.count <= 1_000_000 else { throw GeneratorError.invalidInput("Слишком много настроек подписки") }
        let input: [String: Any] = [
            "env": variables, "raw": subscription, "query": query,
            "policy": try JSONSerialization.jsonObject(with: policyData), "mode": inspect ? "inspect" : preview ? "preview" : "generate",
            "captureDocuments": captureDocuments && preview && !inspect,
        ]
        let settingsData = try JSONSerialization.data(withJSONObject: ["env": variables, "query": query])
        guard settingsData.count <= 120_000 else {
            throw GeneratorError.invalidInput("Параметры генератора превышают лимит")
        }
        let inputData = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys])
        let encoded = inputData.base64EncodedString()
        // A WebContent process can terminate between tests or previews. A pure
        // compiler invocation has no external effects; recover once on a fresh
        // isolated page. Policy rejections, cancellation and busy errors are
        // never retried or converted to successful output.
        for attempt in 0...1 {
            try Task.checkCancellation()
            do {
                return try await evaluate(script: script, encoded: encoded, preview: preview, inspect: inspect)
            } catch GeneratorError.javascriptUnavailable {
                discardPage()
                try Task.checkCancellation()
                if attempt == 1 { throw GeneratorError.javascriptUnavailable }
            }
        }
        throw GeneratorError.javascriptUnavailable
    }

    private func evaluate(script: String, encoded: String, preview: Bool, inspect: Bool) async throws -> Result {
        // Reuse the same isolated page for sequential catalog previews and generation.
        // A fresh page per keystroke creates unnecessary WebContent processes.
        if !pageReady || webView == nil {
            do {
                try await preparePage()
                pageReady = true
            } catch {
                discardPage()
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                throw GeneratorError.javascriptUnavailable
            }
        }
        guard let webView else { throw GeneratorError.javascriptUnavailable }
        do {
            // The compiler IIFE is re-evaluated on each invocation; no policy
            // or subscription is retained in its closure between calls.
            try Task.checkCancellation()
            _ = try await webView.evaluateJavaScript(script)
            let execute = "globalThis.__localYcGenerator(new TextDecoder().decode(Uint8Array.from(atob('" + encoded + "'), c => c.charCodeAt(0))))"
            guard let rawResult = try await webView.evaluateJavaScript(execute) as? String,
                  let response = rawResult.data(using: .utf8) else {
                throw GeneratorError.javascriptUnavailable
            }
            try Task.checkCancellation()
            let result = try JSONDecoder().decode(Result.self, from: response)
            guard result.ok, (preview || inspect) ? result.catalog != nil : !(result.json ?? "").isEmpty else {
                throw GeneratorError.generation(result.error ?? "UNCLASSIFIED_FAILURE")
            }
            return result
        } catch let error as GeneratorError {
            if case .javascriptUnavailable = error { discardPage() }
            throw error
        } catch is CancellationError {
            discardPage()
            throw CancellationError()
        } catch {
            discardPage()
            // Raw WKJavaScriptExceptionMessage may contain parts of the script or
            // user data. Never send it to UI logs, crash reporters, or alerts.
            throw GeneratorError.javascriptUnavailable
        }
    }

    private func discardPage() {
        pageReady = false
        finishPage(error: GeneratorError.javascriptUnavailable)
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
    }

    private func preparePage() async throws {
        discardPage()
        let settings = WKWebViewConfiguration()
        settings.websiteDataStore = .nonPersistent()
        settings.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: settings)
        self.webView = webView
        webView.navigationDelegate = self
        // Script runs via the native evaluateJavaScript bridge. The WebView
        // itself cannot access network, disk, forms, images, or any endpoint.
        let html = """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy"
              content="default-src 'none'; connect-src 'none'; img-src 'none'; frame-src 'none'; form-action 'none'; script-src 'unsafe-eval' 'unsafe-inline'">
        </head><body></body></html>
        """
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                pageContinuation = continuation
                pageTimeoutTask?.cancel()
                pageTimeoutTask = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: 20_000_000_000)
                    } catch {
                        return
                    }
                    self?.finishPage(error: GeneratorError.javascriptUnavailable)
                }
                webView.loadHTMLString(html, baseURL: nil)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finishPage(error: CancellationError())
            }
        }
    }

    /// Resume a checked continuation at most once, regardless of which
    /// navigation callback, cancellation or timeout wins the race.
    private func finishPage(error: Error? = nil) {
        let pending = pageContinuation
        pageContinuation = nil
        pageTimeoutTask?.cancel()
        pageTimeoutTask = nil
        guard let pending else { return }
        if let error {
            pending.resume(throwing: error)
        } else {
            pending.resume()
        }
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        finishPage()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        finishPage(error: GeneratorError.javascriptUnavailable)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        finishPage(error: GeneratorError.javascriptUnavailable)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        discardPage()
    }


    public struct GeneratedSubscription {
        public let result: Result
        public let origin: String
        let sourceBody: String
        let savedAt: Date
        let stale: Bool
    }

    private struct CachedSubscription: Codable {
        let key: String
        let savedAt: Date
        let body: String
    }

    /// Secrets and cached raw nodes remain in the app's protected local storage.
    /// Never synchronize them to iCloud or send them to a cloud fallback.
    public static func privateStorageURL(_ filename: String) throws -> URL {
        var directory = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("LocalGeneratorV2", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent(filename)
    }

    private static func safeHeader(_ value: String?, limit: Int = 128) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf16.count <= limit,
              !trimmed.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else { return nil }
        return trimmed
    }

    static func sourceHeaders(_ mode: String, variables: [String: String]) -> [String: String] {
        var headers = ["User-Agent": "sing-box-LX", "Accept": "application/json,text/plain,*/*"]
        guard mode == "happ" else { return headers }
        headers["User-Agent"] = safeHeader(variables["SUBSCRIPTION_HAPP_USER_AGENT"]) ?? "Happ/6.4.0"
        headers["X-Device-Os"] = "iOS"
        headers["X-Device-Locale"] = safeHeader(variables["SUBSCRIPTION_HAPP_LOCALE"], limit: 32) ?? "ru"
        for (name, key) in [
            ("X-Hwid", "SUBSCRIPTION_HAPP_HWID"),
            ("X-Ver-Os", "SUBSCRIPTION_HAPP_OS_VERSION"),
            ("X-Device-Model", "SUBSCRIPTION_HAPP_DEVICE_MODEL"),
        ] {
            if let value = safeHeader(variables[key]) { headers[name] = value }
        }
        return headers
    }

    static func cacheKey(_ url: String, variables: [String: String]) throws -> String {
        let payload: [String: Any] = [
            "url": url,
            "client": (variables["SUBSCRIPTION_CLIENT"] ?? "happ").lowercased(),
            "happ": sourceHeaders("happ", variables: variables),
        ]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func isSourceFailure(_ error: Error) -> Bool {
        if error is URLError { return true }
        guard let failure = error as? GeneratorError else { return false }
        switch failure {
        case .httpUnavailable, .invalidInput: return true
        case let .generation(code): return code == "SUBSCRIPTION_NO_USABLE_NODES"
        case .javascriptUnavailable: return false
        }
    }

    /// Download Happ first (as the cloud compiler does), fall back to legacy
    /// only for an upstream response/format failure, not for invalid config.
    /// A bounded exact-source last-known-good cache handles network failures.
    public func generateFromURL(
        _ rawURL: String, variables: [String: String], query: [String: String]
    ) async throws -> GeneratedSubscription {
        try await loadSource(rawURL, variables: variables, query: query, preview: false)
    }

    func loadSource(_ rawURL: String, variables: [String: String], query: [String: String], preview: Bool, storedOnly: Bool = false, sourceID: UUID? = nil, freshOnly: Bool = false) async throws -> GeneratedSubscription {
        let client = (variables["SUBSCRIPTION_CLIENT"] ?? "happ").lowercased()
        let key = try Self.cacheKey(rawURL, variables: variables)
        let snapshotURL = try sourceID.map { try Self.privateStorageURL("snapshot-\($0.uuidString).json") }
        func readSnapshot(_ file: URL) -> CachedSubscription? {
            guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= 5 * 1024 * 1024,
                  let data = try? Data(contentsOf: file),
                  let cache = try? JSONDecoder().decode(CachedSubscription.self, from: data),
                  Date().timeIntervalSince(cache.savedAt) >= 0 else { return nil }
            return cache
        }
        func acceptSnapshot(_ cache: CachedSubscription) throws {
            if let snapshotURL {
                try JSONEncoder().encode(cache).write(to: snapshotURL, options: [.atomic, .completeFileProtection])
            }
        }
        if !freshOnly, storedOnly, let snapshotURL, let snapshot = readSnapshot(snapshotURL) {
            let generated = try await execute(variables: variables, subscription: snapshot.body, query: query, preview: preview, captureDocuments: preview)
            return GeneratedSubscription(result: generated, origin: "Последняя принятая подписка", sourceBody: snapshot.body, savedAt: snapshot.savedAt, stale: snapshot.key != key)
        }
        let validURL = URL(string: rawURL).map { $0.scheme?.lowercased() == "https" && !($0.host ?? "").isEmpty && $0.user == nil && $0.password == nil } ?? false
        let validClient = ["happ", "legacy"].contains(client)
        if !validURL || !validClient {
            if !freshOnly, let snapshotURL, let snapshot = readSnapshot(snapshotURL) {
                let generated = try await execute(variables: variables, subscription: snapshot.body, query: query, preview: preview, captureDocuments: preview)
                return GeneratedSubscription(result: generated, origin: "Последняя принятая подписка", sourceBody: snapshot.body, savedAt: snapshot.savedAt, stale: true)
            }
            throw GeneratorError.invalidInput("Проверьте HTTPS URL и формат запроса подписки")
        }
        let modes = storedOnly ? [] : client == "legacy" ? ["legacy"] : ["happ", "legacy"]
        var sourceError: Error = GeneratorError.httpUnavailable
        for mode in modes {
            try Task.checkCancellation()
            do {
                let headers = Self.sourceHeaders(mode, variables: variables)
                let body = try await Self.fetchSubscription(
                    from: rawURL, headers: headers
                )
                let generated = try await execute(variables: variables, subscription: body, query: query, preview: preview, captureDocuments: preview)
                if preview, !(generated.catalog ?? []).contains(where: { $0.protocolName == "vless" && $0.technicallySupported && $0.server != "0.0.0.0" }) { throw GeneratorError.generation("SUBSCRIPTION_NO_USABLE_NODES") }
                let savedAt = Date()
                if !freshOnly { try acceptSnapshot(CachedSubscription(key: key, savedAt: savedAt, body: body)) }
                // A dashboard refresh stages all private state until validation.
                if !freshOnly, let cacheURL = try? Self.privateStorageURL(preview ? "source-\(key).json" : "source.json"),
                   let cache = try? JSONEncoder().encode(CachedSubscription(key: key, savedAt: savedAt, body: body)) {
                    try? cache.write(to: cacheURL, options: [.atomic, .completeFileProtection])
                }
                return GeneratedSubscription(result: generated, origin: mode == "happ" ? "Happ · напрямую" : "sing-box-LX · напрямую", sourceBody: body, savedAt: savedAt, stale: false)
            } catch {
                try Task.checkCancellation()
                if let urlError = error as? URLError, urlError.code == .cancelled { throw error }
                guard Self.isSourceFailure(error) else { throw error }
                sourceError = error
                // A transport outage affects both user agents, as in alpha.61.
                if error is URLError { break }
            }
        }
        if freshOnly { throw sourceError }
        if let snapshotURL, let snapshot = readSnapshot(snapshotURL) {
            let generated = try await execute(variables: variables, subscription: snapshot.body, query: query, preview: preview, captureDocuments: preview)
            return GeneratedSubscription(result: generated, origin: "Последняя принятая подписка", sourceBody: snapshot.body, savedAt: snapshot.savedAt, stale: true)
        }
        if let cacheURL = try? Self.privateStorageURL(preview ? "source-\(key).json" : "source.json"),
           let size = (try? cacheURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
           size <= 5 * 1024 * 1024,
           let data = try? Data(contentsOf: cacheURL),
           let cache = try? JSONDecoder().decode(CachedSubscription.self, from: data),
           cache.key == key, Date().timeIntervalSince(cache.savedAt) >= 0,
           (preview || Date().timeIntervalSince(cache.savedAt) < 30 * 60) {
            let generated = try await execute(variables: variables, subscription: cache.body, query: query, preview: preview, captureDocuments: preview)
            try acceptSnapshot(cache)
            return GeneratedSubscription(result: generated, origin: preview ? "Последняя успешная подписка" : "Последняя успешная подписка · кеш до 30 мин", sourceBody: cache.body, savedAt: cache.savedAt, stale: !storedOnly)
        }
        throw sourceError
    }

    static func aggregateSnapshotData(_ loaded: GeneratedSubscription) throws -> Data {
        guard !loaded.stale else { throw GeneratorError.httpUnavailable }
        let key = SHA256.hash(data:Data(loaded.sourceBody.utf8)).map{String(format:"%02x",$0)}.joined()
        return try JSONEncoder().encode(CachedSubscription(key:key,savedAt:loaded.savedAt,body:loaded.sourceBody))
    }

    static func freshSnapshotData(_ loaded: GeneratedSubscription, url: String, variables: [String:String]) throws -> Data {
        guard !loaded.stale else { throw GeneratorError.httpUnavailable }
        return try JSONEncoder().encode(CachedSubscription(key: cacheKey(url, variables: variables), savedAt: loaded.savedAt, body: loaded.sourceBody))
    }

    // Copy a B59 network snapshot without attempting to recover its URL or
    // credentials from the hash. An orphan remains an independent source.
    static func migrateLegacySnapshot(_ key: String, sourceID: UUID) throws -> String? {
        let old = try privateStorageURL("source-\(key).json")
        let target = try privateStorageURL("snapshot-\(sourceID.uuidString).json")
        guard FileManager.default.fileExists(atPath: old.path) else { return nil }
        let bytes = try Data(contentsOf: old)
        let snapshot = try JSONDecoder().decode(CachedSubscription.self, from: bytes)
        guard snapshot.key == key else { throw GeneratorError.generation("LEGACY_CACHE_KEY_MISMATCH") }
        if !FileManager.default.fileExists(atPath: target.path) {
            try bytes.write(to:target,options:[.atomic,.completeFileProtection])
        }
        return snapshot.body
    }

    // A pasted source has a UUID like a network source; edits are new
    // snapshots of that source, and an invalid edit never replaces it.
    func loadPasted(_ input: String, sourceID: UUID, variables: [String:String], query: [String:String], refresh: Bool) async throws -> GeneratedSubscription {
        let file = try Self.privateStorageURL("snapshot-\(sourceID.uuidString).json")
        let previous = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(CachedSubscription.self, from: $0) }
        let key = SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        if !refresh, let previous {
            let result = try await execute(variables: variables, subscription: previous.body, query: query, preview: true, captureDocuments: true)
            return GeneratedSubscription(result: result, origin: "Последняя принятая подписка", sourceBody: previous.body, savedAt: previous.savedAt, stale: previous.key != key)
        }
        do {
            let result = try await execute(variables: variables, subscription: input, query: query, preview: true, captureDocuments: true)
            guard (result.catalog ?? []).contains(where: { $0.technicallySupported && $0.protocolName == "vless" && $0.server != "0.0.0.0" }) else {
                throw GeneratorError.generation("SUBSCRIPTION_NO_USABLE_NODES")
            }
            let date = previous?.key == key ? previous!.savedAt : Date()
            try JSONEncoder().encode(CachedSubscription(key: key, savedAt: date, body: input)).write(to: file, options: [.atomic,.completeFileProtection])
            return GeneratedSubscription(result: result, origin: "Вставленный текст", sourceBody: input, savedAt: date, stale: false)
        } catch {
            try Task.checkCancellation()
            guard let previous else { throw error }
            let result = try await execute(variables: variables, subscription: previous.body, query: query, preview: true, captureDocuments: true)
            return GeneratedSubscription(result: result, origin: "Последняя принятая подписка", sourceBody: previous.body, savedAt: previous.savedAt, stale: true)
        }
    }

    // Fetch at most two members concurrently. The caller supplies independent
    // engines, so their isolated WebKit transactions cannot overlap on one
    // engine. Return in source order, or throw without any aggregate commit.
    static func orderedAggregateBodies(_ members: [UUID],
        load: @escaping @MainActor @Sendable (UUID) async throws -> String) async throws -> [String] {
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var results = [String?](repeating: nil, count: members.count)
            var next = 0
            for index in 0..<min(2,members.count) {
                let id = members[index]
                group.addTask { (index, try await load(id)) }
                next += 1
            }
            while let (index, body) = try await group.next() {
                results[index] = body
                if next < members.count {
                    let i = next, id = members[next]
                    next += 1
                    group.addTask { (i, try await load(id)) }
                }
            }
            try Task.checkCancellation()
            return try results.map {
                guard let body = $0 else { throw GeneratorError.httpUnavailable }
                return body
            }
        }
    }

    // Stage a combined response without updating any of the member stores.
    // All member downloads must succeed; no partly updated graph may commit.
    func aggregateInput(_ members: [UUID], settings: CS01Settings, variables: [String:String], query: [String:String], fresh: Bool) async throws -> String {
        guard (2...8).contains(members.count), Set(members).count == members.count else {
            throw GeneratorError.invalidInput("Выберите от 2 до 8 разных подписок.")
        }
        let sources = [settings.active] + settings.otherSources
        var entries: [[String:String]] = []
        if fresh {
            var resolved: [UUID: (url: String, pasted: String, env: [String:String])] = [:]
            for id in members {
                guard let source = sources.first(where: { $0.id == id }), source.aggregateSources == nil else {
                    throw GeneratorError.invalidInput("Один из источников отсутствует или сам является объединением.")
                }
                resolved[id] = (source.url, source.pasted, variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }.merging(source.fetch) { _, new in new })
            }
            let plan = resolved
            let bodies = try await Self.orderedAggregateBodies(members) { id in
                guard let source = plan[id] else { throw GeneratorError.httpUnavailable }
                if !source.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return source.pasted }
                let worker = LocalGeneratorEngine()
                let loaded = try await worker.loadSource(source.url.trimmingCharacters(in: .whitespacesAndNewlines),
                    variables: source.env, query: query, preview: true, sourceID: id, freshOnly: true)
                return loaded.sourceBody
            }
            entries = zip(members,bodies).map { ["id":$0.0.uuidString,"body":$0.1] }
        } else {
        for id in members {
            try Task.checkCancellation()
            guard let source = sources.first(where: { $0.id == id }), source.aggregateSources == nil else {
                throw GeneratorError.invalidInput("Один из источников отсутствует или сам является объединением.")
            }
            let env = variables.filter { !$0.key.hasPrefix("SUBSCRIPTION_") }.merging(source.fetch) { _, new in new }
            let body: String
            if !source.pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                body = source.pasted
            } else {
                let loaded = try await loadSource(source.url.trimmingCharacters(in: .whitespacesAndNewlines), variables: env, query: query, preview: true, storedOnly: !fresh, sourceID: source.id, freshOnly: fresh)
                body = loaded.sourceBody
            }
            entries.append(["id":id.uuidString,"body":body])
        }
        }
        let data = try JSONSerialization.data(withJSONObject: ["cs2_sources":entries], options:[.sortedKeys])
        guard data.count <= 2 * 1024 * 1024 else { throw GeneratorError.invalidInput("Объединённая подписка превышает 2 МБ.") }
        return String(decoding:data,as:UTF8.self)
    }

    /// This intentionally does not expose the URL or any response body to
    /// analytics, crash reports, console messages, or UIAlert errors.
    static func fetchSubscription(
        from rawURL: String, headers: [String: String]
    ) async throws -> String {
        guard let url = URL(string: rawURL),
              url.scheme?.lowercased() == "https", url.host != nil,
              url.user == nil, url.password == nil else {
            throw GeneratorError.invalidInput("Адрес подписки должен быть корректным HTTPS URL")
        }
        let redirects = HTTPSOnlyRedirectDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8.5
        config.timeoutIntervalForResource = 12
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: redirects, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 8.5)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        // AsyncBytes exposes the response headers before the body is collected
        // and cancels immediately once our strict limit is exceeded.
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeneratorError.invalidInput("Источник подписки вернул некорректный ответ")
        }
        guard (200...299).contains(http.statusCode) else {
            throw GeneratorError.httpUnavailable
        }
        let maxBytes = 2 * 1024 * 1024
        guard http.expectedContentLength <= Int64(maxBytes) else {
            throw GeneratorError.invalidInput("Подписка превышает лимит 2 МБ")
        }
        var data = Data()
        if http.expectedContentLength > 0 {
            data.reserveCapacity(Int(min(http.expectedContentLength, Int64(maxBytes))))
        }
        for try await byte in bytes {
            try appendLimitedSubscriptionByte(byte, to: &data, limit: maxBytes)
        }
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
            throw GeneratorError.invalidInput("Подписка пуста или не является UTF-8 текстом")
        }
        return text
    }

}

/// Limits redirects to 3 HTTPS destinations and rejects HTTP downgrades.
private final class HTTPSOnlyRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        count += 1
        let withinLimit = count <= 3
        lock.unlock()
        guard withinLimit, request.url?.scheme?.lowercased() == "https",
              request.url?.host != nil, request.url?.user == nil, request.url?.password == nil else {
            completionHandler(nil)
            return
        }
        var safeRequest = request
        let original = task.originalRequest?.url
        let target = request.url
        if original?.host?.lowercased() != target?.host?.lowercased() ||
            (original?.port ?? 443) != (target?.port ?? 443) {
            safeRequest.setValue(nil, forHTTPHeaderField: "X-Hwid")
        }
        completionHandler(safeRequest)
    }
}
#endif