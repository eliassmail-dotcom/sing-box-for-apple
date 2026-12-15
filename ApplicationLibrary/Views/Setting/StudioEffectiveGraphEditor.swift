#if os(iOS)
import CoreFoundation
import Foundation
import Libbox
import Library
import SwiftUI

/// The editable value is the original JSON value, not a reduced view model.
/// Every field, including unsupported future options, survives opening/saving.
struct StudioGraphValue: Equatable {
    let json: String
    init(_ value: Any) throws { json = try LXEffectiveGraph.encode(value) }
    init(json: String) throws { try self.init(LXEffectiveGraph.decode(json)) }
    var value: Any { (try? LXEffectiveGraph.decode(json)) ?? NSNull() }
    var object: [String: Any]? { value as? [String: Any] }
    var array: [Any]? { value as? [Any] }
    var kind: String {
        if object != nil { return "object" }
        if array != nil { return "array" }
        if value is String { return "string" }
        if let n = value as? NSNumber { return CFGetTypeID(n) == CFBooleanGetTypeID() ? "boolean" : "number" }
        return "null"
    }
    func child(_ path: [String]) -> Any? {
        var current: Any? = value
        for key in path { current = (current as? [String: Any])?[key] }
        return current
    }
    func replacing(_ path: [String], with next: StudioGraphValue) throws -> Self {
        func change(_ current: Any, _ rest: ArraySlice<String>) throws -> Any {
            guard let key = rest.first else { return next.value }
            guard var object = current as? [String: Any] else { throw NSError(domain: "ConfigStudio", code: 109) }
            object[key] = try change(object[key] ?? [String: Any](), rest.dropFirst())
            return object
        }
        return try Self(change(value,path[...]))
    }
    static func label(_ value: Any, fallback: String) -> String {
        guard let object = value as? [String: Any] else { return fallback }
        if let tag = object["tag"] as? String { return tag }
        if let target = object["outbound"] as? String ?? object["server"] as? String {
            return fallback + " → " + target
        }
        return fallback
    }
    static func conditionPreview(_ value: Any, key: String) -> String {
        guard !StudioDocumentFormatter.isSensitiveKey(key) else { return "••••••" }
        if let values = value as? [Any] {
            if values.contains(where: { $0 is [String: Any] || $0 is [Any] }) {
                return "\(values.count) элементов"
            }
            let prefix = values.prefix(4).map { StudioDocumentFormatter.summary($0,key:key) }.joined(separator:", ")
            return values.count > 4 ? prefix + " … (+\(values.count - 4))" : prefix
        }
        return StudioDocumentFormatter.summary(value,key:key)
    }
    static func detail(_ value: Any, key: String = "") -> String {
        guard !StudioDocumentFormatter.isSensitiveKey(key) else { return "••••••" }
        if let object = value as? [String: Any] {
            let keys = ["action","outbound","server","rule_set","domain","domain_suffix","domain_keyword","domain_regex","ip_cidr","source_ip_cidr","port","port_range","source_port","source_port_range","network","protocol","mode","invert","rules","strategy","type","format","url","detour"]
            return keys.compactMap { k in object[k].map { StudioHumanFields.label(k) + ": " + conditionPreview($0,key:k) } }.joined(separator:" · ")
        }
        return conditionPreview(value,key:key)
    }
    static func inlineStringField(_ key: String) -> Bool {
        !StudioDocumentFormatter.isSensitiveKey(key) && ["action","outbound","server","format","network","strategy","domain_strategy","domain","domain_suffix","domain_keyword","domain_regex","ip_cidr","source_ip_cidr","port_range","source_port_range","rule_set","protocol"].contains(key)
    }
    static func initial(_ kind: String) -> Any {
        switch kind {
        case "object": return [String: Any]()
        case "array": return [Any]()
        case "boolean": return false
        case "number": return 0
        case "null": return NSNull()
        default: return ""
        }
    }
}


/// Common field types and empty object templates are UI suggestions, not
/// hidden generator defaults. No destination or credential is fabricated.
enum StudioGraphSchema {
    struct Field: Identifiable {
        let key: String
        let kind: String
        var id: String { key }
    }

    static func fields(scope: String) -> [Field] {
        let condition: [(String, String)] = [
            ("domain", "array"), ("domain_suffix", "array"), ("domain_keyword", "array"),
            ("domain_regex", "array"), ("ip_cidr", "array"), ("source_ip_cidr", "array"),
            ("port", "array"), ("port_range", "array"), ("source_port", "array"),
            ("source_port_range", "array"), ("network", "array"), ("protocol", "array"),
            ("rule_set", "array"), ("inbound", "array"), ("clash_mode", "string"),
            ("ip_version", "number"), ("ip_is_private", "boolean"), ("invert", "boolean"),
            ("type", "string"), ("mode", "string"), ("rules", "array")
        ]
        let items: [(String, String)]
        if scope.hasPrefix("route.rules") || scope.hasPrefix("dns.rules") || scope.hasPrefix("route.rule_set.rules") {
            if scope == "route.rules" { items = [("action", "string"), ("outbound", "string")] + condition }
            else if scope == "dns.rules" { items = [("action", "string"), ("server", "string"), ("query_type", "array"), ("strategy", "string"), ("disable_cache", "boolean")] + condition }
            else { items = condition }
        } else {
            switch scope {
            case "route.rule_set":
                items = [("tag", "string"), ("type", "string"), ("format", "string"), ("url", "string"), ("path", "string"), ("http_client", "object"), ("initial_path", "string"), ("update_interval", "string"), ("rules", "array")]
            case "outbounds", "endpoints", "inbounds", "dns.servers", "http_clients":
                items = [("tag", "string"), ("type", "string"), ("server", "string"), ("server_port", "number"), ("address", "array"), ("detour", "string"), ("domain_resolver", "object"), ("tls", "object"), ("transport", "object"), ("outbounds", "array"), ("default", "string"), ("mode", "string"), ("interval", "string"), ("url", "string"), ("tolerance", "number"), ("jitter_weight", "number"), ("listen_port", "number"), ("mtu", "number")]
            case "route":
                items = [("rules", "array"), ("rule_set", "array"), ("final", "string"), ("default_domain_resolver", "object"), ("auto_detect_interface", "boolean"), ("default_http_client", "string")]
            case "dns":
                items = [("servers", "array"), ("rules", "array"), ("final", "string"), ("strategy", "string"), ("cache_capacity", "number"), ("independent_cache", "boolean"), ("reverse_mapping", "boolean")]
            default: items = []
            }
        }
        return items.map { Field(key: $0.0, kind: $0.1) }
    }

    static func templates(scope: String) -> [(String, [String: Any])] {
        switch scope {
        case "route.rules":
            return [("Маршрутизация", ["action": "route", "outbound": ""]),
                    ("Логическое правило", ["type": "logical", "mode": "and", "rules": [Any](), "action": "route", "outbound": ""]),
                    ("Блокировка", ["action": "reject"])]
        case "dns.rules":
            return [("DNS-маршрутизация", ["action": "route", "server": ""]),
                    ("Логическое DNS-правило", ["type": "logical", "mode": "and", "rules": [Any](), "action": "route", "server": ""])]
        case "route.rule_set":
            return [("Удалённый SRS", ["type": "remote", "tag": "", "format": "binary", "url": ""]),
                    ("Локальный набор", ["type": "local", "tag": "", "format": "binary", "path": ""]),
                    ("Встроенный набор", ["type": "inline", "tag": "", "rules": [Any]()])]
        case "dns.servers":
            return ["https", "tls", "udp", "tcp", "quic", "h3", "fakeip", "local"].map { ($0, ["type": $0, "tag": ""]) }
        case "outbounds":
            return ["selector", "urltest", "chain", "direct", "vless", "trojan", "shadowsocks", "hysteria2", "tuic", "socks", "http"].map { type in
                var value: [String: Any] = ["type": type, "tag": ""]
                if ["selector", "urltest", "chain"].contains(type) { value["outbounds"] = [String]() }
                return (StudioHumanFields.kind(type), value)
            }
        case "endpoints":
            return ["wireguard", "openconnect", "openvpn", "tailscale"].map { ($0, ["type": $0, "tag": ""]) }
        case "inbounds":
            return ["tun", "mixed", "socks", "http"].map { ($0, ["type": $0, "tag": ""]) }
        case "http_clients":
            return [("HTTP-клиент", ["tag": ""])]
        default:
            if scope.hasSuffix(".rules") { return [("Условия", [:]), ("Логическая группа", ["type": "logical", "mode": "and", "rules": [Any]()])] }
            return []
        }
    }

    static func elementKind(scope: String) -> String {
        let field = scope.split(separator: ".").last.map(String.init) ?? ""
        return ["port", "source_port"].contains(field) ? "number" : "string"
    }

    static func orderedKeys(_ object: [String: Any]) -> [String] {
        let priority = ["tag", "type", "action", "mode", "format", "url", "path", "server", "server_port", "outbound", "protocol", "network", "domain", "domain_suffix", "domain_keyword", "domain_regex", "ip_cidr", "port", "rule_set", "rules", "update_interval", "initial_path", "http_client", "invert"]
        return priority.filter { object[$0] != nil } + object.keys.filter { !priority.contains($0) }.sorted()
    }

    // Only known incompatible SRS variant keys are removed on an explicit
    // source-type change. Unknown options remain visible and core-validated.
    static func ruleSetChangingType(_ object: [String: Any], to type: String) -> [String: Any] {
        guard ["remote", "local", "inline"].contains(type) else { return object }
        let variants = ["url", "initial_path", "http_client", "update_interval", "download_detour", "path", "rules", "format"]
        let allowed: Set<String> = type == "remote" ? ["url", "initial_path", "http_client", "update_interval", "download_detour", "format"] : type == "local" ? ["path", "format"] : ["rules"]
        var next = object
        next["type"] = type
        for key in variants where !allowed.contains(key) { next.removeValue(forKey: key) }
        if type == "remote" && next["url"] == nil { next["url"] = "" }
        if type == "local" && next["path"] == nil { next["path"] = "" }
        if type == "inline" && next["rules"] == nil { next["rules"] = [Any]() }
        return next
    }

    static func choices(field: String, scope: String) -> [String] {
        switch field {
        case "type":
            switch scope {
            case "route.rule_set": return ["inline", "local", "remote"]
            case "dns.servers": return ["https", "tls", "udp", "tcp", "quic", "h3", "fakeip", "local"]
            default: return []
            }
        case "action":
            if scope.hasPrefix("route.rules") { return ["route", "route-options", "reject", "hijack-dns", "sniff", "resolve", "bypass"] }
            if scope.hasPrefix("dns.rules") { return ["route", "route-options", "evaluate", "respond", "predefined", "reject"] }
            return []
        case "mode":
            if scope.hasPrefix("route.rules") || scope.hasPrefix("dns.rules") || scope.hasPrefix("route.rule_set.rules") { return ["and", "or"] }
            return []
        case "format": return scope == "route.rule_set" ? ["", "source", "binary"] : []
        case "strategy": return scope.hasPrefix("dns") ? ["prefer_ipv4", "prefer_ipv6", "ipv4_only", "ipv6_only"] : []
        default: return []
        }
    }
}

@MainActor
private struct StudioGraphAddView: View {
    @Environment(\.dismiss) private var dismiss
    let needsKey: Bool
    let existing: Set<String>
    let scope: String
    let onAdd: (String, StudioGraphValue) -> Void
    @State private var key = ""
    @State private var kind: String
    init(needsKey: Bool, existing: Set<String>, scope: String, onAdd: @escaping (String, StudioGraphValue) -> Void) {
        self.needsKey = needsKey; self.existing = existing; self.scope = scope; self.onAdd = onAdd
        _kind = State(initialValue: needsKey ? "string" : StudioGraphSchema.elementKind(scope: scope))
    }
    private var valid: Bool { !needsKey || (!key.isEmpty && !existing.contains(key) && !["__proto__","constructor","prototype"].contains(key)) }
    var body: some View {
        NavigationView {
            Form {
                if needsKey {
                    let available = StudioGraphSchema.fields(scope: scope).filter { !existing.contains($0.key) }
                    if !available.isEmpty {
                        Section("Параметры") {
                            ForEach(available) { field in
                                Button(StudioHumanFields.label(field.key)) {
                                    if let value = try? StudioGraphValue(StudioGraphValue.initial(field.kind)) {
                                        onAdd(field.key, value); dismiss()
                                    }
                                }
                            }
                        }
                    }
                } else {
                    let presets = StudioGraphSchema.templates(scope: scope)
                    if !presets.isEmpty {
                        Section("Создать") {
                            ForEach(presets.indices, id: \.self) { index in
                                Button(presets[index].0) {
                                    if let value = try? StudioGraphValue(presets[index].1) {
                                        onAdd("", value); dismiss()
                                    }
                                }
                            }
                        }
                    }
                }
                Section("Произвольное значение") {
                if needsKey { TextField("Имя параметра",text:$key).textInputAutocapitalization(.never).autocorrectionDisabled() }
                Picker("Тип значения",selection:$kind) {
                    Text("Строка").tag("string")
                    Text("Число").tag("number")
                    Text("Да / нет").tag("boolean")
                    Text("Список").tag("array")
                    Text("Объект / правило").tag("object")
                    Text("Null").tag("null")
                }
                Button("Добавить") {
                    if let value = try? StudioGraphValue(StudioGraphValue.initial(kind)) { onAdd(key,value); dismiss() }
                }.disabled(!valid)
                }
            }.navigationTitle("Добавление")
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Отмена") { dismiss() } } }
        }.navigationViewStyle(.stack)
    }
}


// Primitive lists are fields, not independent screens. Keep each original
// value's JSON type; edit only the selected element.
@MainActor
private struct StudioInlineListField: View {
    let field: String
    let scope: String
    let values: [Any]
    let onChange: ([Any]) -> Void
    @State private var expanded = false
    private func replace(_ index: Int,_ value: Any) {
        guard values.indices.contains(index) else { return }
        var next = values; next[index] = value; onChange(next)
    }
    private func remove(_ index: Int) {
        guard values.indices.contains(index) else { return }
        var next = values; next.remove(at:index); onChange(next)
    }
    @ViewBuilder private var rows: some View {
        ForEach(values.indices,id:\.self) { index in
            HStack {
                if values[index] is String {
                    TextField("Значение",text:Binding(
                        get:{ values[index] as? String ?? "" },
                        set:{ replace(index,$0) }))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else if let number = values[index] as? NSNumber {
                    if StudioHumanFields.isBoolean(number) {
                        Toggle("Значение",isOn:Binding(get:{ number.boolValue },set:{ replace(index,$0) }))
                    } else if ["f","d"].contains(String(cString:number.objCType)) {
                        TextField("Число",value:Binding<Double>(get:{ number.doubleValue },set:{ if $0.isFinite { replace(index,$0) } }),format:.number.grouping(.never))
                            .keyboardType(.numbersAndPunctuation)
                    } else {
                        TextField("Число",value:Binding<Int64>(get:{ number.int64Value },set:{ replace(index,$0) }),format:.number.grouping(.never))
                            .keyboardType(.numbersAndPunctuation)
                    }
                } else {
                    Text("Не задано").foregroundStyle(.secondary)
                }
                Button(role:.destructive) { remove(index) } label: { Image(systemName:"minus.circle") }
                    .buttonStyle(.borderless).accessibilityLabel("Удалить значение")
            }
        }
        Button {
            let kind = StudioGraphSchema.elementKind(scope:scope)
            onChange(values + [StudioGraphValue.initial(kind)])
        } label: { Label("Добавить значение",systemImage:"plus.circle") }.buttonStyle(.borderless)
    }
    var body: some View {
        if values.count > 8 {
            DisclosureGroup(isExpanded:$expanded) {
                rows
            } label: { Text(StudioHumanFields.label(field) + " · \(values.count)") }
        } else {
            VStack(alignment:.leading,spacing:8) {
                Text(StudioHumanFields.label(field)).font(.caption).foregroundStyle(.secondary)
                rows
            }
        }
    }
}

@MainActor
private struct StudioInlineDNSHijackConditions: View {
    let conditions: [[String:Any]]
    let onChange: ([[String:Any]]) -> Void
    static func supports(_ conditions: [[String:Any]]) -> Bool {
        !conditions.isEmpty && conditions.allSatisfy { rule in
            rule.keys.allSatisfy { ["protocol","port"].contains($0) } && !rule.isEmpty &&
            rule.values.allSatisfy { value in
                if let list = value as? [Any] { return list.allSatisfy { $0 is String || $0 is NSNumber } }
                return value is String || value is NSNumber
            }
        }
    }
    private func change(_ index: Int,_ key: String,_ value: Any) {
        guard conditions.indices.contains(index) else { return }
        var next = conditions; next[index][key] = value; onChange(next)
    }
    var body: some View {
        ForEach(conditions.indices,id:\.self) { index in
            ForEach(StudioGraphSchema.orderedKeys(conditions[index]),id:\.self) { key in
                if let value = conditions[index][key] {
                    StudioInlineListField(field:key,scope:"route.rules."+key,values:(value as? [Any]) ?? [value]) { next in
                        // Preserve scalar encoding where it remains possible.
                        if !(value is [Any]), next.count == 1 { change(index,key,next[0]) }
                        else { change(index,key,next) }
                    }
                }
            }
        }
    }
}

/// A recursive native editor: arrays preserve order, nested logical rules are
/// editable, scalar types are preserved. No raw JSON text is required.
@MainActor
struct StudioGraphValueEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let field: String
    let scope: String
    let onSave: (StudioGraphValue) -> Void
    let onCommit: ((StudioGraphValue) async throws -> Void)?
    let referenceChoices: [String:[String]]
    @State private var saving = false
    @State private var draft: StudioGraphValue
    @State private var text: String
    @State private var adding = false
    @State private var error: String?
    @State private var search = ""
    @State private var pendingRuleSetType: String?
    @State private var confirmRuleSetType = false
    init(title: String, field: String = "", scope: String? = nil, value: StudioGraphValue, referenceChoices: [String:[String]] = [:], onCommit: ((StudioGraphValue) async throws -> Void)? = nil, onSave: @escaping (StudioGraphValue) -> Void = { _ in }) {
        self.title = title; self.field = field; self.scope = scope ?? field; self.onSave = onSave; self.onCommit = onCommit; self.referenceChoices = referenceChoices
        _draft = State(initialValue:value)
        _text = State(initialValue:(value.value as? String) ?? value.json)
    }
    private func assign(_ value: Any) {
        do { draft = try StudioGraphValue(value); error = nil }
        catch { self.error = "Некорректное значение" }
    }
    private func update(key: String, value: StudioGraphValue?) {
        guard var object = draft.object else { return }
        object[key] = value?.value; assign(object)
    }
    private func update(index: Int, value: StudioGraphValue) {
        guard var array = draft.array, array.indices.contains(index) else { return }
        array[index] = value.value; assign(array)
    }
    private func save() {
        do {
            let result: StudioGraphValue
            switch draft.kind {
            case "string": result = try StudioGraphValue(text)
            case "number":
                result = try StudioGraphValue(json:text)
                guard result.kind == "number" else { throw NSError(domain:"ConfigStudio",code:109) }
            default: result = draft
            }
            if let onCommit {
                saving = true
                Task {
                    defer { saving = false }
                    do { try await onCommit(result); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
            } else { onSave(result); dismiss() }
        } catch { self.error = "Введите корректное число." }
    }
    private func changeString(_ key: String, _ value: String) {
        if scope == "route.rule_set" && key == "type", let object = draft.object {
            let current = object["type"] as? String ?? "inline"
            guard current != value else { return }
            let next = StudioGraphSchema.ruleSetChangingType(object, to: value)
            if object.keys.contains(where: { next[$0] == nil }) {
                pendingRuleSetType = value; confirmRuleSetType = true
            } else { assign(next) }
        } else if scope == "route.rule_set" && key == "format" && value.isEmpty { update(key:key,value:nil) }
        else if let next = try? StudioGraphValue(value) { update(key:key,value:next) }
    }
    private func choices(_ key: String) -> [String] {
        let predefined = StudioGraphSchema.choices(field:key,scope:scope)
        if !predefined.isEmpty { return predefined }
        if key == "outbound" || key == "detour" || (scope == "route" && key == "final") { return referenceChoices["outbound"] ?? [] }
        if (scope == "dns.rules" && key == "server") || (scope == "dns" && key == "final") { return referenceChoices["dns"] ?? [] }
        if key == "rule_set" && scope != "route" { return referenceChoices["rule_set"] ?? [] }
        return []
    }
    private func scalarBinding(_ key: String) -> Binding<String> {
        Binding(get: { draft.object?[key] as? String ?? "" }, set: { changeString(key, $0) })
    }
    @ViewBuilder private func numberField(_ key: String, _ number: NSNumber) -> some View {
        if ["f", "d"].contains(String(cString: number.objCType)) {
            TextField(StudioHumanFields.label(key), value: Binding<Double>(
                get: { (draft.object?[key] as? NSNumber)?.doubleValue ?? number.doubleValue },
                set: { if $0.isFinite, let next = try? StudioGraphValue($0) { update(key:key,value:next) } }), format: .number.grouping(.never))
                .keyboardType(.numbersAndPunctuation)
        } else {
            TextField(StudioHumanFields.label(key), value: Binding<Int64>(
                get: { (draft.object?[key] as? NSNumber)?.int64Value ?? number.int64Value },
                set: { if let next = try? StudioGraphValue($0) { update(key:key,value:next) } }), format: .number.grouping(.never))
                .keyboardType(.numbersAndPunctuation)
        }
    }
    private func row(_ value: Any, title: String, key: String = "") -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title)
            let detail = StudioGraphValue.detail(value,key:key)
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true) }
        }
    }
    var body: some View {
        Form {
            if let stored = draft.object {
                let object: [String: Any] = {
                    var shown = stored
                    if scope == "route.rule_set" {
                        if shown["type"] == nil || (shown["type"] as? String) == "" { shown["type"] = "inline" }
                        let type = shown["type"] as? String
                        if type == "remote" && shown["url"] == nil { shown["url"] = "" }
                        if type == "local" && shown["path"] == nil { shown["path"] = "" }
                        if (type == "local" || type == "remote") && shown["format"] == nil { shown["format"] = "" }
                    }
                    return shown
                }()
                Section(scope == "route.rule_set" ? "Источник набора правил" : "Настройки") {
                    ForEach(StudioGraphSchema.orderedKeys(object),id:\.self) { key in
                        if let value = object[key], search.isEmpty || key.localizedCaseInsensitiveContains(search) || StudioGraphValue.detail(value,key:key).localizedCaseInsensitiveContains(search),
                           let child = try? StudioGraphValue(value) {
                            Group {
                                if child.kind == "boolean" && !StudioDocumentFormatter.isSensitiveKey(key) {
                                    Toggle(StudioHumanFields.label(key),isOn:Binding(
                                        get: { draft.object?[key] as? Bool ?? false },
                                        set: { if let next = try? StudioGraphValue($0) { update(key:key,value:next) } }))
                                } else if child.kind == "string", !choices(key).isEmpty,
                                          let current = value as? String {
                                    let choices = choices(key)
                                    Picker(StudioHumanFields.label(key), selection: Binding(
                                        get: { (draft.object?[key] as? String).flatMap { $0.isEmpty && key == "type" ? nil : $0 } ?? current },
                                        set: { changeString(key, $0) })) {
                                        ForEach(choices.contains(current) ? choices : [current] + choices, id: \.self) { choice in
                                            Text(key == "format" && choice.isEmpty ? "Автоматически" : StudioHumanFields.display(choice, key: key)).tag(choice)
                                        }
                                    }.pickerStyle(.menu)
                                } else if child.kind == "number", let number = value as? NSNumber, !StudioDocumentFormatter.isSensitiveKey(key) {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(StudioHumanFields.label(key)).font(.caption).foregroundStyle(.secondary)
                                        numberField(key, number)
                                    }
                                } else if child.kind == "string" {
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(StudioHumanFields.label(key)).font(.caption).foregroundStyle(.secondary)
                                        if StudioDocumentFormatter.isSensitiveKey(key) || (key == "url" && ((value as? String)?.contains("?") == true || (value as? String)?.contains("@") == true)) {
                                            SecureField(StudioHumanFields.label(key),text:scalarBinding(key)).textInputAutocapitalization(.never).autocorrectionDisabled()
                                        } else {
                                            TextField(StudioHumanFields.label(key),text:scalarBinding(key)).textInputAutocapitalization(.never).autocorrectionDisabled()
                                        }
                                    }
                                } else if child.kind == "array", let items = child.array,
                                          !["rules","servers","endpoints","inbounds","http_clients"].contains(key), !(key == "rule_set" && scope == "route"),
                                          items.allSatisfy({ $0 is String || $0 is NSNumber || $0 is NSNull }),
                                          !StudioDocumentFormatter.isSensitiveKey(key) {
                                    StudioInlineListField(field:key,scope:scope+"."+key,values:items) { next in
                                        if let value = try? StudioGraphValue(next) { update(key:key,value:value) }
                                    }
                                } else if key == "rules", (object["action"] as? String) == "hijack-dns",
                                          let rules = child.array as? [[String:Any]], StudioInlineDNSHijackConditions.supports(rules) {
                                    VStack(alignment:.leading,spacing:8) {
                                        Text("Условия перехвата").font(.headline)
                                        StudioInlineDNSHijackConditions(conditions:rules) { next in
                                            if let value = try? StudioGraphValue(next) { update(key:key,value:value) }
                                        }
                                        NavigationLink {
                                            StudioGraphValueEditor(title:"Все условия",field:key,scope:scope+"."+key,value:child,referenceChoices:referenceChoices) { update(key:key,value:$0) }
                                        } label: { Text("Расширенные условия").font(.subheadline) }
                                    }
                                } else {
                                    NavigationLink {
                                        AnyView(StudioGraphValueEditor(title:StudioHumanFields.label(key),field:key,scope:scope.isEmpty ? key : scope+"."+key,value:child,referenceChoices:referenceChoices) { update(key:key,value:$0) })
                                    } label: { row(value,title:StudioHumanFields.label(key),key:key) }
                                }
                            }.swipeActions { Button(role:.destructive) { update(key:key,value:nil) } label: { Label("Удалить",systemImage:"trash") } }
                        }
                    }
                    Button { adding = true } label: { Label("Добавить параметр",systemImage:"plus") }
                }
            } else if let array = draft.array {
                Section("Элементы · \(array.count)") {
                    ForEach(Array(array.indices),id:\.self) { index in
                        let value = array[index]
                        let name = StudioGraphValue.label(value,fallback:"№\(index+1)")
                        if search.isEmpty || name.localizedCaseInsensitiveContains(search) || StudioGraphValue.detail(value).localizedCaseInsensitiveContains(search) {
                            if let child = try? StudioGraphValue(value) {
                                if child.kind == "string", !StudioDocumentFormatter.isSensitiveKey(field) {
                                    TextField(name,text:Binding(
                                        get: { guard let items = draft.array, items.indices.contains(index) else { return "" }; return items[index] as? String ?? "" },
                                        set: { if let next = try? StudioGraphValue($0) { update(index:index,value:next) } }))
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                } else {
                                    NavigationLink {
                                        AnyView(StudioGraphValueEditor(title:name,field:field,scope:scope,value:child,referenceChoices:referenceChoices) { update(index:index,value:$0) })
                                    } label: { row(value,title:name,key:field) }
                                }
                            }
                        }
                    }
                    .onDelete { indices in
                        guard search.isEmpty else { return }
                        var next = array; next.remove(atOffsets:indices); assign(next)
                    }
                    .onMove { from,to in
                        guard search.isEmpty else { return }
                        var next = array; next.move(fromOffsets:from,toOffset:to); assign(next)
                    }
                    Button { adding = true } label: { Label("Добавить элемент",systemImage:"plus") }
                }
            } else {
                Section("Значение") {
                    if draft.kind == "boolean" {
                        Toggle("Включено",isOn:Binding(get:{ draft.value as? Bool ?? false },set:{ assign($0) }))
                    } else if draft.kind == "null" {
                        Text("Null · не задано").foregroundStyle(.secondary)
                    } else if StudioDocumentFormatter.isSensitiveKey(field) {
                        SecureField("Значение",text:$text).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        TextField("Значение",text:$text).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Section {
                Button(onCommit == nil ? "Готово" : "Сохранить") { save() }.disabled(saving)
                if saving { ProgressView() }
                Button("Отменить",role:.cancel) { dismiss() }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .disabled(saving)
        .navigationBarBackButtonHidden(saving)
        .searchable(text:$search,prompt:"Найти")
        .toolbar { if draft.array != nil && search.isEmpty { ToolbarItem(placement:.navigationBarTrailing) { EditButton() } } }
        .confirmationDialog("Изменить тип источника?", isPresented:$confirmRuleSetType,titleVisibility:.visible) {
            Button("Изменить тип",role:.destructive) {
                if let type = pendingRuleSetType, let object = draft.object { assign(StudioGraphSchema.ruleSetChangingType(object,to:type)) }
                pendingRuleSetType=nil
            }
            Button("Отмена",role:.cancel) { pendingRuleSetType=nil }
        } message: { Text("Параметры прежнего типа, несовместимые с новым, будут удалены из черновика. Действующий профиль не изменится до сохранения.") }
        .sheet(isPresented:$adding) {
            StudioGraphAddView(needsKey:draft.object != nil,existing:Set(draft.object?.keys.map{$0} ?? []),scope:scope) { key,value in
                if draft.object != nil { update(key:key,value:value) }
                else if var array = draft.array { array.append(value.value); assign(array) }
            }
        }
    }
}


/// B111: a projection of actual route rules. The index is the identity within
/// this draft; grouping never reorders or synthesizes rules. A logical rule
/// may reference several rule sets and is shown exactly once.
struct StudioDestinationProjection {
    struct Group: Identifiable {
        let id: String
        let title: String
        let target: String
        var indices: [Int]
        var ruleSets: [String]
    }

    static func references(_ rule: [String: Any]) -> [String] {
        let direct = (rule["rule_set"] as? [String]) ?? (rule["rule_set"] as? String).map { [$0] } ?? []
        let nested = (rule["rules"] as? [[String: Any]] ?? []).flatMap { references($0) }
        var seen = Set<String>()
        return (direct + nested).filter { seen.insert($0).inserted }
    }

    // Presentation only. Classify explicit rule-set tags and literal domain
    // conditions, never synthesize matches, redirect traffic or guess from IPs.
    static func serviceTitle(_ rule: [String: Any]) -> String? {
        var names = Set<String>()
        func values(_ node: [String: Any], _ key: String) -> [String] {
            (node[key] as? [String]) ?? (node[key] as? String).map { [$0] } ?? []
        }
        let mappings: [(String, [String], [String])] = [
            ("Apple", ["apple", "icloud"], ["apple.com", "icloud.com", "icloud-content.com", "apple-dns.net", "mzstatic.com", "me.com"]),
            ("Telegram", ["telegram"], ["telegram.org", "t.me", "telegram.me", "telegra.ph", "telegram.dog"]),
            ("Gemini", ["gemini", "googleai"], ["gemini.google.com", "aistudio.google.com", "ai.google.dev", "generativelanguage.googleapis.com", "makersuite.google.com", "notebooklm.google", "notebooklm.google.com", "bard.google.com"]),
            ("YouTube", ["youtube"], ["youtube.com", "youtu.be", "googlevideo.com", "ytimg.com", "youtubei.googleapis.com"]),
            ("Google", ["google"], ["google.com", "googleapis.com", "gstatic.com", "googleusercontent.com", "google.dev"]),
            ("Tailscale", ["tailscale"], ["tailscale.com", "ts.net"]),
            ("OpenAI", ["openai"], ["openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com"]),
            ("Россия", ["russia", "ru"], []),
            ("LocalDev", ["localdev", "localdevvpn"], [])
        ]
        for raw in references(rule) {
            let tokens = Set(raw.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
            for (name, tags, _) in mappings where !tokens.isDisjoint(with: tags) { names.insert(name) }
        }
        func visit(_ node: [String: Any]) {
            for raw in values(node, "domain") + values(node, "domain_suffix") {
                let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                // Prefer the most specific known suffix so Gemini is not
                // relabelled as generic Google.
                let matches = mappings.flatMap { name, _, suffixes in suffixes.filter { host == $0 || host.hasSuffix("." + $0) }.map { (name, $0.count) } }
                if let match = matches.max(by: { $0.1 < $1.1 }) { names.insert(match.0) }
            }
            for child in node["rules"] as? [[String: Any]] ?? [] { visit(child) }
        }
        visit(rule)
        let targets = [rule["outbound"] as? String, rule["server"] as? String].compactMap { $0?.lowercased() }
        if targets.contains("corporate-vpn") || targets.contains("corp-dns-online") || targets.contains("corp-dns-dynamic") { names.insert("Corp 1") }
        if targets.contains("cd-vpn") { names.insert("Corp 2") }
        if targets.contains("tailscale") || targets.contains("tailscale-dns") { names.insert("Tailscale") }
        return names.isEmpty ? nil : names.sorted().joined(separator: " + ")
    }

    static func linkedDNSIndices(_ group: Group, rules: [Any]) -> [Int] {
        let known = Set(group.ruleSets)
        return rules.indices.filter { index in
            guard let rule = rules[index] as? [String: Any] else { return false }
            if !known.isDisjoint(with: references(rule)) { return true }
            return serviceTitle(rule) == group.title
        }
    }

    static func groups(_ rules: [Any]) -> [Group] {
        var result: [Group] = []
        var indices: [String: Int] = [:]
        for (index, value) in rules.enumerated() {
            let rule = value as? [String: Any] ?? [:]
            let target = rule["outbound"] as? String ?? rule["action"] as? String ?? "route"
            let sets = references(rule)
            let service = serviceTitle(rule)
            let title = service ?? (sets.isEmpty ? target : sets.joined(separator: " + "))
            // A service label only groups the presentation; actual ordered
            // rule indices and different destinations are never merged.
            let parts = service.map { ["service", target, $0] } ?? (["raw", target] + sets.sorted())
            let key = (try? LXEffectiveGraph.encode(parts)) ?? String(index)
            if let position = indices[key] {
                result[position].indices.append(index)
                for tag in sets where !result[position].ruleSets.contains(tag) { result[position].ruleSets.append(tag) }
            } else {
                indices[key] = result.count
                result.append(Group(id: key, title: title, target: target, indices: [index], ruleSets: sets))
            }
        }
        return result
    }
}

@MainActor
struct StudioEffectiveGraphEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onCommit: (String) async throws -> Void
    let focus: [String]?
    let profileTools: Bool
    let onReload: (() -> Void)?
    @State private var draft: StudioGraphValue
    @State private var original: StudioGraphValue
    @State private var busy = false
    @State private var error: String?
    @State private var showDiscard = false
    init(title:String,value:StudioGraphValue,focus:[String]? = nil,profileTools: Bool = false,onReload: (() -> Void)? = nil,onCommit:@escaping (String) async throws -> Void) {
        self.title=title; self.focus=focus; self.profileTools=profileTools; self.onReload=onReload; self.onCommit=onCommit
        _draft=State(initialValue:value); _original=State(initialValue:value)
    }
    private var changed: Bool { draft != original }
    private var referenceChoices: [String:[String]] {
        func tags(_ path: [String]) -> [String] {
            (draft.child(path) as? [[String:Any]] ?? []).flatMap { item in
                (item["tag"] as? [String]) ?? (item["tag"] as? String).map { [$0] } ?? []
            }.filter { !$0.isEmpty }
        }
        func unique(_ tags: [String]) -> [String] {
            var seen = Set<String>(); return tags.filter { seen.insert($0).inserted }
        }
        return ["outbound":unique(tags(["outbounds"])+tags(["endpoints"])), "dns":unique(tags(["dns","servers"])), "rule_set":unique(tags(["route","rule_set"]))]
    }
    private let sections: [([String],String,String)] = [
        (["route","rule_set"],"Наборы правил","list.bullet.rectangle"),
        (["route","rules"],"Маршрутизация · правила","arrow.triangle.branch"),
        (["dns","servers"],"DNS-серверы и группы","network"),
        (["dns","rules"],"DNS · правила","globe"),
        (["outbounds"],"Выходы, группы, стратегии и цепочки","point.3.connected.trianglepath.dotted"),
        (["endpoints"],"Endpoints · корпоративные и Tailscale","building.2"),
        (["inbounds"],"Входы · TUN и локальные сети","arrow.down.to.line"),
        (["http_clients"],"HTTP-клиенты","network"),
        (["route"],"Все параметры маршрутизации","map"),
        (["dns"],"Все параметры DNS","globe"),
        (["experimental"],"API и кэш","gearshape"),
        (["lx"],"Параметры LX","bolt.horizontal")
    ]
    private func update(_ path:[String],_ value:StudioGraphValue) {
        do { draft=try draft.replacing(path,with:value);error=nil }
        catch { self.error="Не удалось изменить черновик." }
    }
    private func link(_ path:[String],_ name:String,_ icon:String) -> some View {
        let value=draft.child(path) ?? (path.last == "rules" || path.last == "rule_set" || path.last == "servers" || ["outbounds","endpoints","inbounds","http_clients"].contains(path.last ?? "") ? [Any]() as Any : [String:Any]() as Any)
        return NavigationLink {
            if let child=try? StudioGraphValue(value) {
                StudioGraphValueEditor(title:name,field:path.last ?? "",scope:path.joined(separator:"."),value:child,referenceChoices:referenceChoices) { update(path,$0) }
            }
        } label: {
            HStack {
                Label(name,systemImage:icon)
                Spacer()
                if let list=value as? [Any] { Text("\(list.count)").foregroundStyle(.secondary) }
                else if draft.child(path) == nil { Text("Не задано").foregroundStyle(.secondary) }
            }
        }
    }
    private var routeRules: [Any] { draft.child(["route", "rules"]) as? [Any] ?? [] }
    private var ruleSets: [Any] { draft.child(["route", "rule_set"]) as? [Any] ?? [] }
    private var dnsRules: [Any] { draft.child(["dns", "rules"]) as? [Any] ?? [] }
    private func replaceItem(_ path: [String], index: Int, with value: StudioGraphValue) {
        guard var items = draft.child(path) as? [Any], items.indices.contains(index) else { return }
        items[index] = value.value
        do { update(path, try StudioGraphValue(items)) }
        catch { self.error = "Не удалось изменить объект." }
    }
    private func ruleLink(_ index: Int) -> some View {
        let rule = routeRules[index] as? [String: Any] ?? [:]
        let action = rule["action"] as? String ?? "route"
        let name = StudioHumanFields.action(action)
        return NavigationLink {
            if let child = try? StudioGraphValue(routeRules[index]) {
                StudioGraphValueEditor(title:name,field:"rules",scope:"route.rules",value:child,referenceChoices:referenceChoices) { replaceItem(["route","rules"],index:index,with:$0) }
            }
        } label: {
            VStack(alignment:.leading,spacing:4) {
                Text(name)
                Text("Правило №\(index+1)").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var processingIndices: [Int] {
        routeRules.indices.filter { index in
            let rule = routeRules[index] as? [String: Any] ?? [:]
            return ["sniff","hijack-dns","resolve","route-options"].contains(rule["action"] as? String ?? "")
        }
    }
    private var routingSection: some View {
        Form {
            Section("Направления") {
                ForEach(StudioDestinationProjection.groups(routeRules).filter { group in
                    !group.indices.allSatisfy { processingIndices.contains($0) }
                }) { group in
                    if group.indices.count == 1 && group.ruleSets.isEmpty && StudioDestinationProjection.linkedDNSIndices(group,rules:dnsRules).isEmpty,
                       let index = group.indices.first {
                        NavigationLink {
                            if let child = try? StudioGraphValue(routeRules[index]) {
                                StudioGraphValueEditor(title:group.title,field:"rules",scope:"route.rules",value:child,referenceChoices:referenceChoices) { replaceItem(["route","rules"],index:index,with:$0) }
                            }
                        } label: { Text(group.title) }
                    } else { destination(group) }
                }
                if let final = draft.child(["route","final"]) as? String {
                    let targets = referenceChoices["outbound"] ?? []
                    Picker("Остальной трафик",selection:Binding(
                        get:{ draft.child(["route","final"]) as? String ?? final },
                        set:{ if let value = try? StudioGraphValue($0) { update(["route","final"],value) } })) {
                            ForEach(targets.contains(final) ? targets : [final]+targets,id:\.self) { target in Text(target).tag(target) }
                        }.pickerStyle(.menu)
                }
            }
            Section("Обработка трафика") {
                ForEach(processingIndices,id:\.self) { index in ruleLink(index) }
            }
            Section("Порядок и расширенные параметры") {
                link(["route","rules"],"Все правила по порядку","list.number")
                link(["route"],"Параметры маршрутизатора","gearshape")
            }
        }.navigationTitle("Маршрутизация").navigationBarTitleDisplayMode(.inline)
    }
    private var outboundItems: [Any] { draft.child(["outbounds"]) as? [Any] ?? [] }
    private func isGroup(_ value: Any) -> Bool {
        let type = (value as? [String:Any])?["type"] as? String ?? ""
        return ["selector","urltest","chain"].contains(type)
    }
    private func outboundCatalog(groups: Bool) -> some View {
        Form {
            Section(groups ? "Группы и цепочки" : "Узлы и маршруты") {
                ForEach(outboundItems.indices.filter { isGroup(outboundItems[$0]) == groups },id:\.self) { index in
                    let item = outboundItems[index]
                    let tag = StudioGraphValue.label(item,fallback:"Без названия")
                    if let value = try? StudioGraphValue(item) {
                        NavigationLink {
                            StudioGraphValueEditor(title:tag,field:"outbounds",scope:"outbounds",value:value,referenceChoices:referenceChoices) { replaceItem(["outbounds"],index:index,with:$0) }
                        } label: {
                            VStack(alignment:.leading,spacing:4) {
                                Text(tag)
                                if let type = (item as? [String:Any])?["type"] as? String { Text(StudioHumanFields.kind(type)).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
            Section("Добавить") {
                let templates = StudioGraphSchema.templates(scope:"outbounds").filter { isGroup($0.1) == groups }
                ForEach(templates.indices,id:\.self) { index in
                    let template = templates[index]
                    NavigationLink {
                        if let value = try? StudioGraphValue(template.1) {
                            StudioGraphValueEditor(title:template.0,field:"outbounds",scope:"outbounds",value:value,referenceChoices:referenceChoices) { new in
                                if let next = try? StudioGraphValue(outboundItems+[new.value]) { update(["outbounds"],next) }
                            }
                        }
                    } label: { Label(template.0,systemImage:"plus.circle") }
                }
            }
            Section("Расширенные настройки") {
                link(["outbounds"],"Все выходы по порядку","list.number")
            }
        }.navigationTitle(groups ? "Группы и стратегии" : "Узлы и подключения").navigationBarTitleDisplayMode(.inline)
    }
    private var dnsSection: some View {
        Form {
            Section("DNS") {
                link(["dns","servers"],"Серверы и группы","server.rack")
                link(["dns","rules"],"Правила DNS","list.bullet")
                link(["dns"],"Параметры DNS","gearshape")
            }
        }.navigationTitle("DNS").navigationBarTitleDisplayMode(.inline)
    }
    private func destination(_ group: StudioDestinationProjection.Group) -> some View {
        NavigationLink {
            List {
                Section("Действующие правила · порядок в конфигурации") {
                    ForEach(group.indices, id: \.self) { index in
                        if routeRules.indices.contains(index), let child = try? StudioGraphValue(routeRules[index]) {
                            NavigationLink {
                                StudioGraphValueEditor(title: "Правило №\(index + 1)", field: "rules", scope: "route.rules", value: child, referenceChoices:referenceChoices) {
                                    replaceItem(["route", "rules"], index: index, with: $0)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("№\(index + 1)")
                                    Text(StudioGraphValue.detail(child.value)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                let dnsIndices = StudioDestinationProjection.linkedDNSIndices(group, rules: dnsRules)
                if !dnsIndices.isEmpty {
                    Section("Связанные DNS-правила") {
                        ForEach(dnsIndices, id: \.self) { index in
                            if let child = try? StudioGraphValue(dnsRules[index]) {
                                NavigationLink {
                                    StudioGraphValueEditor(title: "DNS №\(index + 1)", field: "rules", scope: "dns.rules", value: child, referenceChoices:referenceChoices) {
                                        replaceItem(["dns", "rules"], index: index, with: $0)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("DNS №\(index + 1)")
                                        Text(StudioGraphValue.detail(child.value)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !group.ruleSets.isEmpty {
                    Section("Связанные наборы правил") {
                        ForEach(group.ruleSets, id: \.self) { tag in
                            let matches = ruleSets.indices.filter { (ruleSets[$0] as? [String: Any])?["tag"] as? String == tag }
                            if matches.isEmpty {
                                Label(tag, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                            }
                            ForEach(matches, id: \.self) { index in
                                if let child = try? StudioGraphValue(ruleSets[index]) {
                                    NavigationLink {
                                        StudioGraphValueEditor(title: tag, field: "rule_set", scope: "route.rule_set", value: child, referenceChoices:referenceChoices) {
                                            replaceItem(["route", "rule_set"], index: index, with: $0)
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(tag)
                                            Text(StudioGraphValue.detail(child.value)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(group.title).navigationBarTitleDisplayMode(.inline)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(group.title)
                Text("\(group.target) · \(group.indices.count) правил").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    var body: some View {
        Form {
            Section {
                Text("Фактические настройки сформированного профиля. Изменения заменяют значения, а не добавляют вторые правила. Все изменения применяются после проверки ядром.").font(.footnote).foregroundStyle(.secondary)
                if changed { Text("Есть несохранённые изменения").foregroundStyle(.orange).font(.caption) }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }
            if focus == nil {
                Section("Настройки профиля") {
                    NavigationLink { outboundCatalog(groups:false) } label: { Label("Узлы и подключения",systemImage:"server.rack") }
                    NavigationLink { outboundCatalog(groups:true) } label: { Label("Группы и стратегии",systemImage:"point.3.connected.trianglepath.dotted") }
                    NavigationLink { routingSection } label: { Label("Маршрутизация",systemImage:"arrow.triangle.branch") }
                    link(["route","rule_set"],"Наборы правил","list.bullet.rectangle")
                    NavigationLink { dnsSection } label: { Label("DNS",systemImage:"globe") }
                    link(["endpoints"],"Дополнительные VPN","shield")
                    link(["inbounds"],"Сетевые интерфейсы и TUN","arrow.down.to.line")
                    link(["lx"],"Параметры ядра","bolt.horizontal")
                }
                Section("Расширенные настройки") {
                    link(["http_clients"],"HTTP-клиенты","network")
                    link(["experimental"],"API и кэш","gearshape")
                    NavigationLink { StudioGraphValueEditor(title:"Экспертный редактор",value:draft,referenceChoices:referenceChoices) { update([],$0) } }
                        label:{ Label("Все поля конфигурации",systemImage:"curlybraces") }
                }
            } else {
                Section("Настройки") {
                    ForEach(sections.indices,id:\.self) { i in
                        let item=sections[i]
                        if focus == item.0 { link(item.0,item.1,item.2) }
                    }
                }
            }
            if profileTools {
                Section("Источники и инструменты") {
                    NavigationLink { CS01WorkspaceView() } label: { Label("Источники и узлы",systemImage:"square.stack.3d.up") }
                    NavigationLink { LocalGeneratorView() } label: { Label("Локальная генерация",systemImage:"slider.horizontal.3") }
                    NavigationLink { LXRuntimeSettingsView() } label: { Label("Стратегии и устойчивость LX",systemImage:"bolt.shield") }
                    NavigationLink { StudioProfileSettingsView() } label: { Label("Прежние быстрые настройки",systemImage:"gearshape") }
                    NavigationLink { StudioTechnicalConfigView() } label: { Label("Конфигурация и состояние ядра",systemImage:"curlybraces") }
                }.disabled(changed || busy)
            }
            Section {
                Button("Сохранить конфигурацию") {
                    guard !busy else { return }
                    if !changed { dismiss(); return }
                    busy=true
                    Task {
                        defer { busy=false }
                        do { try await onCommit(draft.json); original=draft; dismiss() }
                        catch { self.error=error.localizedDescription }
                    }
                }.disabled(busy)
                if changed { Button("Отменить изменения",role:.destructive) { showDiscard=true }.disabled(busy) }
                if busy { ProgressView() }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(busy || changed)
        .toolbar { if let onReload { ToolbarItem(placement:.navigationBarTrailing) { Button(action:onReload) { Image(systemName:"arrow.clockwise") }.disabled(busy || changed).accessibilityLabel("Перечитать профиль") } } }
        .disabled(busy)
        .confirmationDialog("Отменить изменения?",isPresented:$showDiscard,titleVisibility:.visible) {
            Button("Отменить изменения",role:.destructive) { draft=original;error=nil;dismiss() }
            Button("Продолжить редактирование",role:.cancel) {}
        }
    }
}
@MainActor
struct StudioEffectiveSourceView: View {
    @ObservedObject var session: CS01Session
    var focus: [String]? = nil
    private struct Snapshot {
        let baseline: String
        let current: StudioGraphValue
        let revision: Int
        let source: UUID
    }
    @State private var snapshot: Snapshot?
    @State private var error: String?
    var body: some View {
        Group {
            if let snapshot {
                if let focus, let value=try? StudioGraphValue(snapshot.current.child(focus) ?? [Any]()) {
                    let title=focus == ["route","rule_set"] ? "Наборы правил" : focus == ["route","rules"] ? "Маршрутизация" : focus == ["dns","servers"] ? "DNS-серверы" : "DNS-правила"
                    StudioGraphValueEditor(title:title,field:focus.last ?? "",scope:focus.joined(separator:"."),value:value,onCommit:{ edited in
                        guard edited != value else { return }
                        let draft=try snapshot.current.replacing(focus,with:edited)
                        try await session.saveEffectiveGraph(baseline:snapshot.baseline,draft:draft.json,revision:snapshot.revision,source:snapshot.source)
                    })
                } else {
                    StudioEffectiveGraphEditor(title:"Конфигурация источника",value:snapshot.current) { draft in
                        try await session.saveEffectiveGraph(baseline:snapshot.baseline,draft:draft,revision:snapshot.revision,source:snapshot.source)
                    }
                }
            } else if let error {
                VStack(spacing:12) { Text(error).font(.footnote); Button("Перечитать") { Task { await load() } } }.padding()
            } else { ProgressView("Читаем конфигурацию…") }
        }.task { if snapshot == nil { await load() } }
    }
    private func load() async {
        error=nil
        do {
            let graph=try await session.effectiveGraph()
            snapshot=try Snapshot(baseline:graph.baseline,current:StudioGraphValue(json:graph.current),revision:graph.revision,source:graph.source)
        } catch { self.error=error.localizedDescription }
    }
}

@MainActor
struct StudioEffectiveProfileView: View {
    @EnvironmentObject private var environments: ExtensionEnvironments
    private struct Snapshot {
        let id: Int64
        let revision = UUID()
        let name: String
        let source: String
        let previous: String
        let baseline: String
        let current: StudioGraphValue
    }
    @State private var snapshot: Snapshot?
    @State private var error: String?
    @State private var loading=false
    var body: some View {
        Group {
            if let snapshot {
                StudioEffectiveGraphEditor(title:"Настройки · "+snapshot.name,value:snapshot.current,profileTools:true,onReload:{ self.snapshot=nil; Task { await load() } }) { draft in
                    try await apply(snapshot,draft)
                }.id(snapshot.revision)
            } else {
                Form {
                    if loading { ProgressView("Читаем профиль…") }
                    if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                    Button("Перечитать профиль") { Task { await load() } }.disabled(loading)
                    NavigationLink { CS01WorkspaceView() } label: { Label("Источники и узлы",systemImage:"square.stack.3d.up") }
                    NavigationLink { LocalGeneratorView() } label: { Label("Локальная генерация",systemImage:"slider.horizontal.3") }
                    NavigationLink { StudioProfileSettingsView() } label: { Label("Прежние настройки",systemImage:"gearshape") }
                }.navigationTitle("Настройки профиля")
            }
        }.task { if snapshot == nil { await load() } }
    }
    private func load() async {
        guard !loading else { return }
        loading=true;error=nil
        defer { loading=false }
        do {
            let id=await SharedPreferences.selectedProfileID.get()
            guard let profile=try await ProfileManager.get(id) else { throw NSError(domain:"ConfigStudio",code:110,userInfo:[NSLocalizedDescriptionKey:"Выберите VPN-профиль."]) }
            let source=try await profile.readAsync(), previous=await SharedPreferences.lxOverridesJSON.get()
            var store=try LXOverridesStore.decode(previous)
            store.graphEdits=nil
            let baseline=try LXProfileOverrides.apply(source,profileID:id,storedJSON:store.encode())
            let current=try LXProfileOverrides.apply(source,profileID:id,storedJSON:previous)
            guard await SharedPreferences.selectedProfileID.get() == id else { throw NSError(domain:"ConfigStudio",code:111,userInfo:[NSLocalizedDescriptionKey:"Профиль изменился."]) }
            snapshot=try Snapshot(id:id,name:profile.name,source:source,previous:previous,baseline:baseline,current:StudioGraphValue(json:current))
        } catch { self.error=error.localizedDescription }
    }
    private func apply(_ snapshot: Snapshot,_ draft: String) async throws {
        let id=snapshot.id, previous=snapshot.previous
        func stale() -> NSError { NSError(domain:"ConfigStudio",code:112,userInfo:[NSLocalizedDescriptionKey:"Профиль или настройки изменились. Перечитайте профиль."]) }
        guard environments.remoteServer == nil,await SharedPreferences.selectedProfileID.get() == id,
              let profile=try await ProfileManager.get(id),try await profile.readAsync() == snapshot.source,
              await SharedPreferences.lxOverridesJSON.get() == previous else { throw stale() }
        var store=try LXOverridesStore.decode(previous), all=store.graphEdits ?? [:]
        let edits=try LXEffectiveGraph.edits(from:snapshot.baseline,to:draft)
        if edits.isEmpty { all.removeValue(forKey:String(id)) } else { all[String(id)]=edits }
        store.graphEdits=all.isEmpty ? nil : all
        let desired=try store.encode()
        let candidate=try LXProfileOverrides.apply(snapshot.source,profileID:id,storedJSON:desired)
        guard try LXEffectiveGraph.edits(from:candidate,to:draft).isEmpty else { throw stale() }
        try await BlockingIO.run {
            var validationError: NSError?
            LibboxCheckConfig(candidate,&validationError)
            if let validationError { throw validationError }
        }
        guard await SharedPreferences.selectedProfileID.get() == id,try await profile.readAsync() == snapshot.source,
              await SharedPreferences.lxOverridesJSON.get() == previous else { throw stale() }
        await SharedPreferences.lxOverridesJSON.set(desired)
        do {
            guard await SharedPreferences.lxOverridesJSON.get() == desired else { throw stale() }
            try await profile.onProfileUpdated()
            guard await SharedPreferences.selectedProfileID.get() == id else { throw stale() }
        } catch {
            let failure=error
            guard await SharedPreferences.lxOverridesJSON.get() == desired else { throw failure }
            await SharedPreferences.lxOverridesJSON.set(previous)
            do { try await profile.onProfileUpdated() }
            catch { throw NSError(domain:"ConfigStudio",code:113,userInfo:[NSLocalizedDescriptionKey:"Не удалось применить настройки и полностью восстановить VPN."]) }
            throw failure
        }
        NotificationCenter.default.post(name:.lxResilienceSettingsChanged,object:nil)
        environments.profileUpdate.send()
    }
}
#endif
