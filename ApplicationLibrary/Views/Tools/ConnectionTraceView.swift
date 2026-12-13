#if os(iOS)
import Foundation
import Libbox
import Library
import SwiftUI

// A bounded, explicit test through the current router. No background probes,
// automatic service classifications, persistent traffic history or config writes.
enum ConnectionTraceInput {
    static let serviceTargets: [(name: String, url: String)] = [
        ("Gemini", "https://gemini.google.com/"),
        ("ChatGPT", "https://chatgpt.com/"),
        ("YouTube", "https://www.youtube.com/"),
        ("Telegram (Web)", "https://web.telegram.org/"),
        ("Apple", "https://www.apple.com/")
    ]

    static func validatedURL(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 2048,
              let components = URLComponents(string: text),
              ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.url != nil else { return nil }
        return text
    }
}

struct ConnectionTraceStage: Identifiable, Equatable, Sendable {
    let id: Int32
    let parent: Int32
    let kind: String
    let subject: String
    let duration: Int32
    let result: Int32
    let error: String
    let attributes: [String]
}

struct ConnectionTraceBuffer {
    private(set) var stages: [ConnectionTraceStage] = []
    private(set) var truncated = false
    let limit: Int

    init(limit: Int = 256) { self.limit = max(1, limit) }

    mutating func insert(_ stage: ConnectionTraceStage) {
        if let index = stages.firstIndex(where: { $0.id == stage.id }) {
            stages[index] = stage
        } else if stages.count < limit {
            stages.append(stage)
        } else {
            truncated = true
        }
    }
}

@MainActor
private final class ConnectionTraceModel: ObservableObject {
    @Published var input = ""
    @Published var depth = LibboxConnectionTestDepthRoute
    @Published var fresh = false
    @Published private(set) var running = false
    @Published private(set) var buffer = ConnectionTraceBuffer()
    @Published private(set) var summary = ""
    @Published private(set) var rootCause: Int32 = 0
    private var gate = DiagnosticRunGate()
    private var session: LibboxConnectionTestSession?

    var valid: Bool { ConnectionTraceInput.validatedURL(input) != nil }

    func start() {
        guard !running, let url = ConnectionTraceInput.validatedURL(input) else { return }
        let token = gate.begin()
        buffer = ConnectionTraceBuffer()
        summary = ""
        rootCause = 0
        running = true
        let depth = depth
        let fresh = fresh
        let handler = Handler(self, token: token)
        Task { [weak self] in
            do {
                let opened = try await Task.detached {
                    guard let request = LibboxNewConnectionTestRequest() else {
                        throw NSError(domain: "ConnectionTrace", code: 1)
                    }
                    request.setLink(url)
                    request.setDepth(depth)
                    request.setAppDNS(true)
                    request.setFresh(fresh)
                    request.setTimeout(15_000)
                    request.setMaxBytes(1024)
                    // Empty outbound is deliberate: inspect current routing.
                    return try CommandTarget.standaloneClient().startConnectionTest(request, handler: handler)
                }.value
                guard let self, self.gate.accepts(token) else {
                    Task.detached { try? opened.close() }
                    return
                }
                self.session = opened
            } catch {
                guard let self, self.gate.accepts(token) else { return }
                self.finish("Ошибка: " + error.localizedDescription, cause: 0)
            }
        }
    }

    func cancel() {
        let wasRunning = running
        gate.end()
        let current = session
        session = nil
        running = false
        if wasRunning { summary = "Проверка отменена" }
        if let current { Task.detached { try? current.close() } }
    }

    private func finish(_ message: String, cause: Int32) {
        gate.end()
        running = false
        session = nil
        rootCause = cause
        summary = message
    }

    private final class Handler: NSObject, LibboxConnectionTestHandlerProtocol, @unchecked Sendable {
        private weak var model: ConnectionTraceModel?
        private let token: UUID
        init(_ model: ConnectionTraceModel, token: UUID) {
            self.model = model
            self.token = token
        }

        func onStage(_ value: LibboxConnectionTestStage?) {
            guard let value else { return }
            var attrs: [String] = []
            if let iterator = value.attrs() {
                while iterator.hasNext(), attrs.count < 24 {
                    guard let attr = iterator.next() else { break }
                    attrs.append(String((attr.key() + ": " + attr.value()).prefix(512)))
                }
            }
            let row = ConnectionTraceStage(id: value.id_(), parent: value.parent(),
                kind: value.kind(), subject: String(value.subject().prefix(512)),
                duration: value.durationMs(), result: value.result(),
                error: String(value.errorMessage().prefix(512)), attributes: attrs)
            DispatchQueue.main.async { [self] in
                guard let model, model.gate.accepts(token) else { return }
                model.buffer.insert(row)
            }
        }

        func onResult(_ value: LibboxConnectionTestResult?) {
            guard let value else { return }
            let cause = value.rootCause()
            let status = value.httpStatus()
            let elapsed = value.elapsedMs()
            let error = value.errorMessage()
            let truncated = value.stagesTruncated()
            var findings: [String] = []
            if let iterator = value.findings() {
                while iterator.hasNext(), findings.count < 12 {
                    guard let finding = iterator.next() else { break }
                    findings.append(String(finding.code().prefix(128)))
                }
            }
            var message = error.isEmpty ? (cause == 0 ? "Трассировка завершена" : "Обнаружена ошибка на этапе #\(cause)") : "Ошибка: " + error
            message += " · \(elapsed) мс"
            if status > 0 { message += " · HTTP \(status)" }
            if truncated { message += " · часть этапов не вошла в отчёт" }
            if !findings.isEmpty { message += "\n" + findings.joined(separator: ", ") }
            let summary = message
            DispatchQueue.main.async { [self] in
                guard let model, model.gate.accepts(token) else { return }
                model.finish(summary, cause: cause)
            }
        }

        func onError(_ message: String?) {
            let summary = "Ошибка: " + (message ?? "соединение с ядром прервано")
            DispatchQueue.main.async { [self] in
                guard let model, model.gate.accepts(token) else { return }
                model.finish(summary, cause: 0)
            }
        }
    }
}

@MainActor
struct ConnectionTraceView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    @StateObject private var model = ConnectionTraceModel()

    var body: some View {
        FormView {
            Section("Проверка соединения") {
                Menu("Выбрать сервис") {
                    ForEach(ConnectionTraceInput.serviceTargets, id: \.name) { target in
                        Button(target.name) { model.input = target.url }
                    }
                }.disabled(model.running)
                TextField("https://example.com", text: $model.input)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .disabled(model.running)
                Picker("Глубина", selection: $model.depth) {
                    Text("DNS").tag(LibboxConnectionTestDepthDNS)
                    Text("Маршрут").tag(LibboxConnectionTestDepthRoute)
                    Text("Соединение").tag(LibboxConnectionTestDepthConnect)
                    Text("HTTP").tag(LibboxConnectionTestDepthHTTP)
                }.disabled(model.running)
                Toggle("Без DNS-кэша", isOn: $model.fresh).disabled(model.running)
                Text("Выбор сервиса заполняет только URL. Проверяется текущий DNS и маршрут к веб-адресу, а не все протоколы сервиса. Результат не доказывает отсутствие утечек за пределами ядра.")
                    .font(.caption).foregroundStyle(.secondary)
                if model.running {
                    Button("Отменить") { model.cancel() }
                } else {
                    Button("Проверить") { model.start() }
                        .disabled(!model.valid || !environments.serviceAvailable)
                }
                if !environments.serviceAvailable {
                    Text("Подключите VPN или выберите удалённое ядро.").font(.caption)
                }
            }
            if !model.summary.isEmpty || model.buffer.truncated {
                Section("Результат") {
                    Text(model.summary)
                    if model.buffer.truncated { Text("Достигнут лимит отображаемых этапов.") }
                }
            }
            if !model.buffer.stages.isEmpty {
                Section("Этапы DNS и маршрутизации") {
                    ForEach(model.buffer.stages) { stage in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("#\(stage.id) \(stage.kind) · \(stage.subject)")
                                .fontWeight(model.rootCause == stage.id ? .bold : .medium)
                            Text(stageStatus(stage) + " · \(stage.duration) мс" + (stage.parent > 0 ? " · родитель #\(stage.parent)" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                            if !stage.error.isEmpty { Text(stage.error).font(.caption).foregroundStyle(.red) }
                            ForEach(Array(stage.attributes.enumerated()), id: \.offset) { _, attr in
                                Text(attr).font(.caption.monospaced())
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Трассировка соединения")
        .onDisappear { model.cancel() }
        .onChangeCompat(of: environments.serviceAvailable) { available in
            if !available { model.cancel() }
        }
    }

    private func stageStatus(_ stage: ConnectionTraceStage) -> String {
        switch stage.result {
        case LibboxConnectionTestStageRunning: return "Выполняется"
        case LibboxConnectionTestStageOK: return "OK"
        case LibboxConnectionTestStageFailed: return "Ошибка"
        case LibboxConnectionTestStageSkipped: return "Пропущено"
        case LibboxConnectionTestStageReused: return "Повторное использование"
        case LibboxConnectionTestStageNoAck: return "Нет подтверждения"
        case LibboxConnectionTestStageNotEvaluated: return "Не проверено"
        default: return "Статус \(stage.result)"
        }
    }
}
#endif
