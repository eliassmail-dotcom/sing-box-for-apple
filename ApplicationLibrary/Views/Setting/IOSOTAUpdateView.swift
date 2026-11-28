#if os(iOS)
import Foundation
import Library
import SwiftUI
import UIKit

struct IOSOTACredentials: Equatable {
    let endpoint: URL
    let token: String

    init?(link: String) {
        guard var components = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme == "https", components.host == "functions.yandexcloud.net",
              components.port == nil, components.user == nil, components.password == nil,
              components.query == nil,
              components.path.range(of: "^/[a-z0-9]+$", options: .regularExpression) != nil,
              let fragment = components.fragment,
              fragment.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { return nil }
        components.fragment = nil
        guard let endpoint = components.url else { return nil }
        self.endpoint = endpoint
        token = fragment
    }
}

struct IOSOTAFeed: Decodable, Equatable {
    let schema: Int
    let build: Int
    let version: String
    let bundle: String
    let team: String
    let group: String
    let sha256: String
    let size: Int
    let manifestURL: URL

    func valid(for credentials: IOSOTACredentials, bundleID: String, teamID: String, appGroup: String) -> Bool {
        guard schema == 1, build > 0, build <= 999_999_999,
              version.range(of: #"^\d+(\.\d+){1,3}$"#, options: .regularExpression) != nil,
              !bundleID.isEmpty, !teamID.isEmpty, !appGroup.isEmpty,
              bundle == bundleID, team == teamID, group == appGroup,
              sha256.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              size > 0, size <= 400_000_000,
              let c = URLComponents(url: manifestURL, resolvingAgainstBaseURL: false),
              c.scheme == "https", c.host == credentials.endpoint.host,
              c.port == nil, c.user == nil, c.password == nil, c.fragment == nil,
              c.path == credentials.endpoint.path,
              let q = c.queryItems, q.count == 2,
              q.first(where: { $0.name == "action" })?.value == "manifest",
              let grant = q.first(where: { $0.name == "grant" })?.value,
              grant.range(of: #"^ios-sign-(personal|friend)\.\d+\.\d{10}\.[a-f0-9]{64}$"#, options: .regularExpression) != nil else { return false }
        let parts = grant.split(separator: ".")
        return parts.count == 4 && Int(parts[1]) == build
    }

    var installationURL: URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = manifestURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "itms-services://?action=download-manifest&url=" + encoded)
    }
}

private final class OTARejectRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
public final class IOSOTAUpdateManager: ObservableObject {
    @Published public private(set) var configured = false
    @Published public private(set) var availableBuild: Int?
    @Published public private(set) var availableVersion = ""
    @Published public private(set) var busy = false
    @Published public private(set) var message: String?
    @Published public private(set) var dismissedBuild: Int?

    private var credentials: IOSOTACredentials?
    private var lastCheck: Date?
    private var revision = 0

    public init() {
        if let url = try? Self.storageURL(), let link = try? String(contentsOf: url, encoding: .utf8),
           let c = IOSOTACredentials(link: link) {
            credentials = c
            configured = true
        }
    }

    public var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    public var showsBanner: Bool {
        availableBuild != nil && availableBuild != dismissedBuild
    }

    public func dismissBanner() { dismissedBuild = availableBuild }

    private static func storageURL() throws -> URL {
        var dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true).appendingPathComponent("PrivateOTA", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir.appendingPathComponent("channel")
    }

    public func configure(_ link: String) {
        guard let c = IOSOTACredentials(link: link) else {
            message = "Некорректная персональная ссылка обновлений."
            return
        }
        do {
            let url = try Self.storageURL()
            try Data(link.trimmingCharacters(in: .whitespacesAndNewlines).utf8).write(to: url, options: [.atomic, .completeFileProtection])
            revision += 1
            credentials = c
            configured = true
            availableBuild = nil
            availableVersion = ""
            dismissedBuild = nil
            lastCheck = nil
            message = "Канал сохранён."
        } catch {
            message = "Не удалось сохранить канал."
        }
    }

    public func removeChannel() {
        do {
            let url = try Self.storageURL()
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            revision += 1
            credentials = nil
            configured = false
            availableBuild = nil
            availableVersion = ""
            dismissedBuild = nil
            lastCheck = nil
            message = "Канал удалён."
        } catch {
            message = "Не удалось удалить канал."
        }
    }

    public func check(force: Bool = false) async {
        guard configured, !busy else { return }
        if !force, let lastCheck, Date().timeIntervalSince(lastCheck) < 15 * 60 { return }
        busy = true
        let generation = revision
        defer { busy = false }
        do {
            _ = try await refresh(generation: generation)
        } catch {
            if generation == revision && force {
                message = "Не удалось проверить обновление или подпись канала не совпадает с приложением."
            }
        }
    }

    public func install() async {
        guard configured, !busy else { return }
        busy = true
        let generation = revision
        defer { busy = false }
        do {
            // Fetch again: the short-lived installation grant must be fresh.
            guard let feed = try await refresh(generation: generation),
                  let url = feed.installationURL, generation == revision else { return }
            let opened = await UIApplication.shared.open(url)
            if generation == revision {
                message = opened ? "Запрос установки передан iOS." : "iOS не открыла установщик."
            }
        } catch {
            if generation == revision {
                message = "Не удалось подготовить установку. Текущая версия не изменена."
            }
        }
    }

    private func refresh(generation: Int) async throws -> IOSOTAFeed? {
        guard let c = credentials else { return nil }
        var request = URLRequest(url: c.endpoint)
        request.setValue(c.token, forHTTPHeaderField: "X-YC-OTA-Token")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 20
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: OTARejectRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard generation == revision else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse,
              http.url == c.endpoint, http.statusCode == 200, data.count <= 8192 else { throw URLError(.badServerResponse) }
        let feed = try JSONDecoder().decode(IOSOTAFeed.self, from: data)
        guard feed.valid(for: c, bundleID: Bundle.main.bundleIdentifier ?? "",
                         teamID: AppConfiguration.teamID, appGroup: AppConfiguration.appGroupID),
              currentBuild > 0 else { throw URLError(.cannotDecodeContentData) }
        lastCheck = Date()
        if feed.build <= currentBuild {
            availableBuild = nil
            availableVersion = ""
            message = "Установлена актуальная версия."
            return nil
        }
        availableBuild = feed.build
        availableVersion = feed.version
        message = "Доступна сборка b\(feed.build)."
        return feed
    }
}

public struct IOSOTAUpdateView: View {
    @EnvironmentObject private var updates: IOSOTAUpdateManager
    @State private var link = ""
    public init() {}

    public var body: some View {
        Form {
            Section("Обновление приложения") {
                HStack {
                    Text("Установлена"); Spacer(); Text("b\(updates.currentBuild)").foregroundStyle(.secondary)
                }
                if let build = updates.availableBuild {
                    HStack {
                        Text("Доступна"); Spacer(); Text("\(updates.availableVersion) · b\(build)").foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await updates.install() }
                    } label: {
                        Label("Обновить приложение", systemImage: "arrow.down.circle.fill")
                    }
                    .disabled(updates.busy)
                }
                Button("Проверить обновления") {
                    Task { await updates.check(force: true) }
                }
                .disabled(!updates.configured || updates.busy)
                if let message = updates.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                SecureField("Персональная ссылка", text: $link)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Сохранить канал") {
                    updates.configure(link)
                    if updates.configured {
                        link = ""
                        Task { await updates.check(force: true) }
                    }
                }
                .disabled(link.isEmpty || updates.busy)
                if updates.configured {
                    Button("Удалить канал", role: .destructive) { updates.removeChannel() }
                        .disabled(updates.busy)
                }
            } header: {
                Text(updates.configured ? "Персональный канал подключён" : "Персональный канал не подключён")
            } footer: {
                Text("Ссылка выдаётся отдельно для каждого получателя. Сертификат не хранится в приложении. Установка выполняется штатным механизмом iOS с системным подтверждением.")
            }
        }
        .navigationTitle("Обновления")
        .task { await updates.check() }
    }
}
#endif
