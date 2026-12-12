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
    static func detail(_ value: Any, key: String = "") -> String {
        if let object = value as? [String: Any] {
            let keys = ["type","format","action","url","domain","domain_suffix","ip_cidr","port","port_range","rule_set","server","outbound"]
            return keys.compactMap { k in object[k].map { k + ": " + StudioDocumentFormatter.summary($0,key:k) } }.prefix(4).joined(separator:" · ")
        }
        return StudioDocumentFormatter.summary(value,key:key)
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

@MainActor
private struct StudioGraphAddView: View {
    @Environment(\.dismiss) private var dismiss
    let needsKey: Bool
    let existing: Set<String>
    let onAdd: (String, StudioGraphValue) -> Void
    @State private var key = ""
    @State private var kind = "string"
    private var valid: Bool { !needsKey || (!key.isEmpty && !existing.contains(key) && !["__proto__","constructor","prototype"].contains(key)) }
    var body: some View {
        NavigationView {
            Form {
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
            }.navigationTitle("Добавление")
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Отмена") { dismiss() } } }
        }.navigationViewStyle(.stack)
    }
}

/// A recursive native editor: arrays preserve order, nested logical rules are
/// editable, scalar types are preserved. No raw JSON text is required.
@MainActor
struct StudioGraphValueEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let field: String
    let onSave: (StudioGraphValue) -> Void
    let onCommit: ((StudioGraphValue) async throws -> Void)?
    @State private var saving = false
    @State private var draft: StudioGraphValue
    @State private var text: String
    @State private var adding = false
    @State private var error: String?
    @State private var search = ""
    init(title: String, field: String = "", value: StudioGraphValue, onCommit: ((StudioGraphValue) async throws -> Void)? = nil, onSave: @escaping (StudioGraphValue) -> Void = { _ in }) {
        self.title = title; self.field = field; self.onSave = onSave; self.onCommit = onCommit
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
    private func row(_ value: Any, title: String, key: String = "") -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(title)
            let detail = StudioGraphValue.detail(value,key:key)
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(4) }
        }
    }
    var body: some View {
        Form {
            if let object = draft.object {
                Section("Параметры · \(object.count)") {
                    ForEach(object.keys.sorted(),id:\.self) { key in
                        if let value = object[key], search.isEmpty || key.localizedCaseInsensitiveContains(search) || StudioGraphValue.detail(value,key:key).localizedCaseInsensitiveContains(search),
                           let child = try? StudioGraphValue(value) {
                            NavigationLink {
                                AnyView(StudioGraphValueEditor(title:StudioHumanFields.label(key),field:key,value:child) { update(key:key,value:$0) })
                            } label: { row(value,title:StudioHumanFields.label(key),key:key) }
                            .swipeActions { Button(role:.destructive) { update(key:key,value:nil) } label: { Label("Удалить",systemImage:"trash") } }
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
                                NavigationLink {
                                    AnyView(StudioGraphValueEditor(title:name,field:field,value:child) { update(index:index,value:$0) })
                                } label: { row(value,title:name,key:field) }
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
        .sheet(isPresented:$adding) {
            StudioGraphAddView(needsKey:draft.object != nil,existing:Set(draft.object?.keys.map{$0} ?? [])) { key,value in
                if draft.object != nil { update(key:key,value:value) }
                else if var array = draft.array { array.append(value.value); assign(array) }
            }
        }
    }
}



/// Editable matcher tree. IDs are local to the edit session; no synthetic
/// identifiers or presentation metadata are emitted into sing-box.
private struct StudioMatchDraft: Identifiable {
    let id = UUID()
    var raw: [String:Any]
    var fields: [String:String]
    var children: [StudioMatchDraft]
    var logical: Bool
    var mode: String
    var inverted: Bool
    init(_ raw: [String:Any]) {
        self.raw=raw
        logical=raw["type"] as? String == "logical"
        mode=raw["mode"] as? String ?? "and"
        inverted=raw["invert"] as? Bool ?? false
        children=(raw["rules"] as? [[String:Any]] ?? []).map(StudioMatchDraft.init)
        fields=[:]
        for key in LXStudioRouteProjection.editableMatchFields {
            if let value=raw[key] {
                fields[key]=(value as? [Any] ?? [value]).map{String(describing:$0)}.joined(separator:"\n")
            }
        }
    }
    mutating func wrap() {
        let old=self
        self=StudioMatchDraft(["type":"logical","mode":"and"])
        children=[old]
    }
    func compiled() throws -> [String:Any] {
        var next=raw
        if inverted != (raw["invert"] as? Bool ?? false) { next["invert"]=inverted }
        if logical {
            guard !children.isEmpty else { throw invalid("Добавьте условие в логическую группу.") }
            next["type"]="logical"; next["mode"]=mode
            next["rules"]=try children.map { try $0.compiled() }
        } else {
            for key in LXStudioRouteProjection.editableMatchFields {
                guard let text=fields[key] else { next.removeValue(forKey:key);continue }
                if let original=raw[key],text==(original as? [Any] ?? [original]).map({String(describing:$0)}).joined(separator:"\n") { continue }
                let values=text.components(separatedBy:.newlines).map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{ !$0.isEmpty }
                guard !values.isEmpty else { throw invalid("Заполните условие «"+StudioHumanFields.label(key)+"».") }
                if key=="port" {
                    let numbers=values.compactMap(Int.init)
                    guard numbers.count==values.count,numbers.allSatisfy({ (1...65535).contains($0) }) else { throw invalid("Порт должен быть числом от 1 до 65535.") }
                    next[key]=raw[key] is NSNumber && numbers.count==1 ? numbers[0] as Any : numbers as Any
                } else if key=="domain_regex" {
                    for pattern in values { _ = try NSRegularExpression(pattern:pattern) }
                    next[key]=raw[key] is String && values.count==1 ? values[0] as Any : values as Any
                } else {
                    next[key]=raw[key] is String && values.count==1 ? values[0] as Any : values as Any
                }
            }
        }
        return next
    }
    private func invalid(_ message:String) -> NSError {
        NSError(domain:"ConfigStudio",code:219,userInfo:[NSLocalizedDescriptionKey:message])
    }
}
@MainActor
private struct StudioMatchTreeView: View {
    @Binding var node: StudioMatchDraft
    let depth:Int
    let ruleSets:[String]
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            if node.logical {
                Picker("Совпадение",selection:$node.mode) { Text("Все (AND)").tag("and");Text("Любое (OR)").tag("or") }
                    .pickerStyle(.segmented)
                ForEach($node.children) { $child in
                    VStack(alignment:.leading,spacing:6) {
                        AnyView(StudioMatchTreeView(node:$child,depth:depth+1,ruleSets:ruleSets))
                        Button(role:.destructive) { node.children.removeAll{$0.id==child.id} } label:{Label("Удалить условие",systemImage:"minus.circle")}
                    }.padding(9).background(Color.secondary.opacity(0.06)).cornerRadius(8)
                }
                if depth < 12 {
                    Button { node.children.append(StudioMatchDraft([:])) } label:{Label("Условие",systemImage:"plus")}
                    Button { node.children.append(StudioMatchDraft(["type":"logical","mode":"and","rules":[[String:Any]()]])) } label:{Label("Вложенная группа",systemImage:"plus")}
                }
            } else {
                ForEach(node.fields.keys.sorted(),id:\.self) { key in
                    VStack(alignment:.leading,spacing:4) {
                        HStack {
                            Text(StudioHumanFields.label(key)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button(role:.destructive) { node.fields.removeValue(forKey:key) } label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless)
                        }
                        TextEditor(text:Binding(get:{node.fields[key] ?? ""},set:{node.fields[key]=$0}))
                            .frame(minHeight:60).textInputAutocapitalization(.never).autocorrectionDisabled()
                        if key=="rule_set" {
                            Menu("Выбрать набор") {
                                ForEach(ruleSets,id:\.self) { tag in
                                    Button(tag) {
                                        var current=(node.fields[key] ?? "").components(separatedBy:.newlines).filter{ !$0.isEmpty }
                                        if !current.contains(tag){current.append(tag)}
                                        node.fields[key]=current.joined(separator:"\n")
                                    }
                                }
                            }
                        }
                    }
                }
                Menu("Добавить условие") {
                    ForEach(LXStudioRouteProjection.editableMatchFields.subtracting(["source_ip_cidr","protocol"]).sorted().filter{node.fields[$0]==nil},id:\.self) { key in
                        Button(StudioHumanFields.label(key)){node.fields[key]=""}
                    }
                }
                if depth<12 { Button("Объединить в логическую группу"){node.wrap()} }
            }
            Toggle("Инвертировать (NOT)",isOn:$node.inverted)
        }.buttonStyle(.borderless)
    }
}
@MainActor
private struct StudioRouteRuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title:String
    let targets:[String]
    let endpoints:Set<String>
    let ruleSets:[String]
    let onSave:(StudioGraphValue)->Void
    private let originalAction:String?
    @State private var match:StudioMatchDraft
    @State private var action:String
    @State private var target:String
    @State private var error:String?
    init(title:String,value:StudioGraphValue,targets:[String],endpoints:Set<String>,ruleSets:[String],onSave:@escaping(StudioGraphValue)->Void){
        self.title=title;self.targets=targets;self.endpoints=endpoints;self.ruleSets=ruleSets;self.onSave=onSave
        let raw=value.object ?? [:]
        originalAction=raw["action"] as? String
        _match=State(initialValue:StudioMatchDraft(raw.filter{!["action","outbound"].contains($0.key)}))
        _action=State(initialValue:raw["action"] as? String ?? "route")
        _target=State(initialValue:raw["outbound"] as? String ?? targets.first ?? "")
    }
    var body:some View {
        Form {
            Section("Назначение") {
                Picker("Действие",selection:$action){Text("Маршрут").tag("route");Text("Блокировать").tag("reject")}
                if action=="route" { Picker("Через",selection:$target){ForEach(Array(Set(targets+[target])).sorted(),id:\.self){Text($0).tag($0)}} }
                Text("Редактируется целое исполняемое правило. Условия исходного правила и их порядок сохраняются, пока вы их явно не измените.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Условия") {StudioMatchTreeView(node:$match,depth:0,ruleSets:ruleSets)}
            if let error {Text(error).foregroundStyle(.red).font(.footnote)}
            Section {
                Button("Готово"){
                    do {
                        var result=try match.compiled()
                        if originalAction != nil || action != "route" {result["action"]=action}
                        if action=="route"{result["outbound"]=target}
                        try LXStudioRouteProjection.validateOrdinaryRule(result,available:Set(targets),endpoints:endpoints)
                        onSave(try StudioGraphValue(result));dismiss()
                    } catch {self.error=error.localizedDescription}
                }
                Button("Отменить",role:.cancel){dismiss()}
            }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct StudioSettingsCollection: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let path: [String]
    let onCommit: ((StudioGraphValue) async throws -> Void)?
    let onSave: (StudioGraphValue) -> Void
    @State private var draft: StudioGraphValue
    @State private var original: StudioGraphValue
    @State private var search = ""
    @State private var error: String?
    @State private var busy = false
    @State private var editing: Record?
    @State private var pendingSplit: Split?
    @State private var linkedDNS:LXStudioDNSProjection.Cascade?
    private struct Record: Identifiable {
        let id: Int
        let value: StudioGraphValue
        let title: String
        let writable: Bool
    }
    private struct Split {
        let index: Int
        let tag: String
        let target: String
    }
    init(title: String, path: [String], root: StudioGraphValue,
         onCommit: ((StudioGraphValue) async throws -> Void)? = nil,
         onSave: @escaping (StudioGraphValue) -> Void = { _ in }) {
        self.title = title; self.path = path; self.onCommit = onCommit; self.onSave = onSave
        _draft = State(initialValue: root); _original = State(initialValue: root)
    }
    static func supports(_ path: [String]) -> Bool {
        [["route","rules"],["route","rule_set"],["dns","servers"],["dns","rules"],["outbounds"]].contains(path)
    }
    private var routing: Bool { path == ["route","rules"] }
    private var availableSets:[String] { (draft.child(["route","rule_set"]) as? [[String:Any]] ?? []).compactMap{$0["tag"] as? String}.sorted() }
    private var canAddRule:Bool { routing && LXStudioRouteProjection.systemBoundary(records) != nil && !targets.isEmpty }
    private var dnsRules: Bool { path == ["dns","rules"] }
    private var ruleSets: Bool { path == ["route","rule_set"] }
    private var topology: Bool { path == ["outbounds"] }
    private var records: [Any] { draft.child(path) as? [Any] ?? [] }
    private var endpoints: Set<String> {
        Set((draft.child(["endpoints"]) as? [[String:Any]] ?? []).compactMap { $0["tag"] as? String })
    }
    private var targets: [String] {
        let objects = (draft.child(["outbounds"]) as? [[String:Any]] ?? [])
        return Array(Set(objects.compactMap { item -> String? in
            guard let tag = item["tag"] as? String,
                  !["dns","block"].contains(item["type"] as? String ?? "") else { return nil }
            return tag
        })).sorted()
    }
    private var resolvers: [String] {
        Array(Set((draft.child(["dns","servers"]) as? [[String:Any]] ?? []).compactMap { $0["tag"] as? String })).sorted()
    }
    private func replace(_ values: [Any]) {
        do { draft = try draft.replacing(path, with: StudioGraphValue(values)); error = nil }
        catch { self.error = "Не удалось изменить черновик." }
    }
    private func replaceRecord(_ index: Int, _ value: StudioGraphValue) {
        var next = records
        guard next.indices.contains(index) else { return }
        next[index] = value.value
        replace(next)
    }
    private func name(_ tag: String) -> String {
        switch tag {
        case "apple-domains": return "Apple"
        case "telegram-domains": return "Telegram · домены"
        case "telegram-ip": return "Telegram · IP"
        case "youtube-domains": return "YouTube"
        case "google-domains": return "Google · домены"
        case "google-ip": return "Google · IP"
        case "direct-ip": return "Прямой доступ · IP"
        case "whitelist-domains": return "Белый список · домены"
        case "ru-domains": return "Российские ресурсы"
        default: return tag
        }
    }
    private func conditionTitle(_ rule: [String:Any], index: Int) -> String {
        let sets = LXStudioRouteProjection.ruleSets(rule)
        if !sets.isEmpty { return sets.map(name).joined(separator: ", ") }
        if let action = rule["action"] as? String, action != "route" { return StudioHumanFields.action(action) }
        for key in ["domain","domain_suffix","ip_cidr","clash_mode","protocol"] {
            if let value = rule[key] {
                return StudioDocumentFormatter.summary(value,key:key)
            }
        }
        return "Правило \(index + 1)"
    }
    private func match(_ title: String, _ detail: String) -> Bool {
        search.isEmpty || title.localizedCaseInsensitiveContains(search) || detail.localizedCaseInsensitiveContains(search)
    }
    private func retarget(_ index: Int, set: String?, target: String) {
        do { replace(try LXStudioRouteProjection.retarget(records,index:index,ruleSet:set,target:target,available:Set(targets),endpoints:endpoints)) }
        catch { self.error = error.localizedDescription }
    }
    private func showRecord(_ index: Int, _ rule: [String:Any], _ title: String, writable: Bool) {
        if let value = try? StudioGraphValue(rule) { editing = Record(id:index,value:value,title:title,writable:writable) }
    }
    private func editRoute(_ index:Int) -> Bool { !LXStudioRouteProjection.isProtected(records,index:index,endpoints:endpoints) }
    private func addRoute() {
        guard canAddRule, let target=targets.first, let value=try? StudioGraphValue(["action":"route","outbound":target,"domain":[String]()]) else{return}
        editing=Record(id:records.count,value:value,title:"Новое правило",writable:true)
    }
    private func moveRoute(_ index:Int,_ direction:Int) {
        do { replace(try LXStudioRouteProjection.move(records,index:index,direction:direction,endpoints:endpoints)) }
        catch {self.error=error.localizedDescription}
    }
    private func removeRoute(_ index:Int) {
        guard editRoute(index) else{return};var next=records;next.remove(at:index);replace(next)
    }
    private func routeRow(_ index: Int, _ rule: [String:Any], set: String?) -> some View {
        let title = set.map(name) ?? conditionTitle(rule,index:index)
        let target = rule["outbound"] as? String
        let locked = !editRoute(index)
        let detail = "№\(index + 1) · " + (set ?? StudioGraphValue.detail(rule))
        return Group {
            if match(title,detail + (target ?? "")) {
                HStack(spacing: 10) {
                    Button { showRecord(index,rule,conditionTitle(rule,index:index),writable:!locked) } label: {
                        VStack(alignment:.leading,spacing:3) {
                            Text(title).foregroundStyle(.primary)
                            Text(detail + (set != nil && LXStudioRouteProjection.ruleSets(rule).count>1 ? " · общие условия" : "")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                    }.buttonStyle(.plain)
                    if locked || target == nil {
                        VStack(alignment:.trailing,spacing:3) {
                            if locked { Image(systemName:"lock").font(.caption) }
                            Text(target ?? StudioHumanFields.action(rule["action"] as? String ?? "route")).font(.caption)
                        }.foregroundStyle(.secondary)
                    } else {
                        Menu {
                            ForEach(targets,id:\.self) { choice in
                                Button {
                                    if choice != target, let set, LXStudioRouteProjection.ruleSets(rule).count > 1 {
                                        pendingSplit = Split(index:index,tag:set,target:choice)
                                    } else { retarget(index,set:set,target:choice) }
                                } label: {
                                    if choice == target { Label(choice,systemImage:"checkmark") }
                                    else { Text(choice) }
                                }
                            }
                        } label: {
                            HStack(spacing:4) {
                                Text(target ?? "Нет").lineLimit(1)
                                Image(systemName:"chevron.down").font(.caption2)
                            }.font(.subheadline)
                        }.buttonStyle(.borderless)
                        .accessibilityLabel("Маршрут · " + title)
                    }
                }
                .contextMenu {
                    if !locked {
                        ForEach(LXStudioDNSProjection.linked(rule,rules:draft.child(["dns","rules"]) as? [Any] ?? [])){binding in
                            Button{linkedDNS=binding} label:{Label("DNS · "+dnsTitle(binding),systemImage:"globe")}
                        }
                        Button { moveRoute(index,-1) } label:{Label("Выше",systemImage:"arrow.up")}
                        Button { moveRoute(index,1) } label:{Label("Ниже",systemImage:"arrow.down")}
                        Button { if let value=try? StudioGraphValue(rule){editing=Record(id:records.count,value:value,title:"Копия правила",writable:true)} } label:{Label("Копировать",systemImage:"plus.square.on.square")}
                        Button(role:.destructive){ removeRoute(index) } label:{Label("Удалить целое правило",systemImage:"trash")}
                    }
                }
            }
        }
    }
    private func ordinaryRow(_ index: Int, _ record: [String:Any]) -> some View {
        let tag = record["tag"] as? String
        let title = tag.map { ruleSets ? name($0) : $0 } ?? conditionTitle(record,index:index)
        let detail = StudioGraphValue.detail(record)
        // Complex DNS evaluate/respond programs are displayed, not flattened.
        let writable = !dnsRules && (!topology || ["selector","urltest","chain"].contains(record["type"] as? String ?? ""))
        return Group {
            if match(title,detail) {
                Button { showRecord(index,record,title,writable:writable) } label: {
                    HStack {
                        VStack(alignment:.leading,spacing:4) {
                            Text(title).foregroundStyle(.primary)
                            if ruleSets, let url = record["url"] as? String {
                                Text(StudioDocumentFormatter.sanitized(url,key:"url") as? String ?? "•••").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            } else if !detail.isEmpty {
                                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        Image(systemName:writable ? "chevron.right" : "lock").foregroundStyle(.secondary).font(.caption)
                    }
                }.buttonStyle(.plain)
            }
        }
    }

    private func schemeBinding(_ binding: StudioDNSSchemeCatalog.Binding) -> some View {
        let rules = records
        let scope = binding.conditions
        // Only observed public rule-set scopes are writable here. Bootstrap,
        // corporate, MagicDNS and mode overrides retain their original paths.
        let sets = LXStudioRouteProjection.ruleSets(scope)
        let protectedNames = ["corp","tailscale","localdev","bootstrap","private","lan","sso"]
        let locked = sets.isEmpty || scope["preferred_by"] != nil || scope["clash_mode"] != nil ||
            sets.contains { tag in protectedNames.contains { key in tag.lowercased() == key || tag.lowercased().hasPrefix(key + "-") } }
        let title = sets.isEmpty ? binding.description : sets.map(name).joined(separator:", ")
        return NavigationLink {
            StudioSettingsDNSBinding(title:title,root:draft,indices:binding.ruleIndexes,servers:resolvers,writable:!locked) { value in draft = value }
        } label: {
            VStack(alignment:.leading,spacing:4) {
                Text(title)
                Text(binding.ruleIndexes.compactMap { index -> String? in
                    guard rules.indices.contains(index), let rule = rules[index] as? [String:Any] else { return nil }
                    return rule["server"] as? String
                }.joined(separator:" → ")).font(.caption).foregroundStyle(.secondary)
                if locked { Label("Системная схема",systemImage:"lock").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }
    private func dnsTitle(_ binding:LXStudioDNSProjection.Cascade)->String {
        switch binding.id {
        case "dns-eval-mode-direct":return "Direct DNS"
        case "dns-eval-mode-proxy":return "Proxy DNS"
        case "dns-eval-default-proxy":return "Остальные DNS-запросы"
        case "dns-eval-bootstrap":return "DNS имён узлов · bootstrap"
        default:return StudioDNSExplanation.conditionsDescription(binding.scope)
        }
    }
    @ViewBuilder private func dnsSections(_ document: StudioDocument) -> some View {
        let catalog = StudioDNSSchemeCatalog(document:document)
        let actual=LXStudioDNSProjection.cascades(records)
        let covered=Set(actual.flatMap(\.indices))
        Section("Реальные схемы и приоритеты") {
            ForEach(actual){binding in
                if match(dnsTitle(binding),binding.servers.joined(separator:" ")){
                    NavigationLink{
                        StudioDNSCascadeEditor(title:dnsTitle(binding),root:draft,binding:binding,available:resolvers){draft=$0}
                    }label:{
                        VStack(alignment:.leading,spacing:4){
                            Text(dnsTitle(binding))
                            Text(binding.servers.joined(separator:" → ")).font(.caption).foregroundStyle(.secondary)
                            if !binding.writable{Label("Системная схема",systemImage:"lock").font(.caption2)}
                        }
                    }
                }
            }
        }
        Section("Другие наблюдаемые схемы") {
            ForEach(catalog.schemes) { scheme in
                ForEach(scheme.bindings) { binding in
                    if Set(binding.ruleIndexes).isDisjoint(with:covered) && match(binding.description,scheme.serversInOrder.joined(separator:" ")) { schemeBinding(binding) }
                }
            }
        }
        Section("Обработка DNS") {
            Text("Всего записей: \(records.count) · нераспознанных: \(catalog.ungroupedRuleIndexes.count)")
                .font(.subheadline)
            DisclosureGroup("Технические записи") {
                ForEach(records.indices,id:\.self) { index in
                    if let rule = records[index] as? [String:Any] { ordinaryRow(index,rule) }
                }
            }
        }
    }
    @ViewBuilder private func topologySections(_ document: StudioDocument) -> some View {
        let catalog = StudioGroupCatalog(document:document)
        ForEach(StudioGroupCatalog.Kind.allCases,id:\.self) { kind in
            if kind != .smart && !catalog.items(kind).isEmpty {
                Section(kind.title) {
                    ForEach(catalog.items(kind)) { item in
                        if match(item.tag,item.members.joined(separator:" ")) {
                            HStack {
                                Button {
                                    showRecord(item.index,item.raw,item.tag,writable:["selector","urltest","chain"].contains(item.type))
                                } label: {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(item.tag).foregroundStyle(.primary)
                                        Text(kind == .chain ? item.chainHopsLabel : "\(item.members.count) участников")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.buttonStyle(.plain)
                                if item.type == "urltest", let mode = item.raw["mode"] as? String {
                                    Menu {
                                        // Only modes already present in accepted URLTest objects
                                        // are offered; do not infer kernel support from a UI label.
                                        ForEach(Array(Set(catalog.entries.compactMap { $0.type == "urltest" ? $0.raw["mode"] as? String : nil })).sorted(),id:\.self) { choice in
                                            Button {
                                                var next = item.raw; next["mode"] = choice
                                                if let value = try? StudioGraphValue(next) { replaceRecord(item.index,value) }
                                            } label: { if choice == mode { Label(choice,systemImage:"checkmark") } else { Text(choice) } }
                                        }
                                    } label: { Text(StudioHumanFields.mode(mode)).font(.caption) }.buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
        }
        Section {
            Text("Состав показан из действующего профиля. Фильтры исходного генератора нельзя достоверно восстановить из списка участников. Логические узлы и варианты подключений управляются в каталоге источников.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
    private var finalPath: [String] { [path[0],"final"] }
    private var finalTarget: String? { draft.child(finalPath) as? String }
    private func changeFinal(_ tag: String) {
        do { draft = try draft.replacing(finalPath,with:StudioGraphValue(tag)); error = nil }
        catch { self.error = error.localizedDescription }
    }
    var body: some View {
        Form {
            if routing || dnsRules {
                Section {
                    Menu {
                        ForEach(routing ? targets : resolvers,id:\.self) { tag in
                            Button { changeFinal(tag) } label: {
                                if tag == finalTarget { Label(tag,systemImage:"checkmark") } else { Text(tag) }
                            }
                        }
                    } label: {
                        HStack {
                            Text(routing ? "Маршрут по умолчанию" : "DNS при отсутствии правила").foregroundStyle(.primary)
                            Spacer()
                            Text(finalTarget ?? "Не задано")
                            Image(systemName:"chevron.down").font(.caption)
                        }
                    }
                }
            }
            if dnsRules, let document = try? StudioDocument(content:draft.json) {
                dnsSections(document)
            } else if topology, let document = try? StudioDocument(content:draft.json) {
                topologySections(document)
            } else {
            Section {
                ForEach(records.indices,id:\.self) { index in
                    if let record = records[index] as? [String:Any] {
                        if routing {
                            let sets = LXStudioRouteProjection.ruleSets(record)
                            if LXStudioRouteProjection.isSimpleSetRule(record) && sets.count > 1 {
                                ForEach(sets,id:\.self) { set in routeRow(index,record,set:set) }
                            } else { routeRow(index,record,set:nil) }
                        } else { ordinaryRow(index,record) }
                    } else {
                        Text("№\(index+1) · техническая запись").foregroundStyle(.secondary)
                    }
                }
                if canAddRule { Button(action:addRoute){Label("Добавить правило",systemImage:"plus")} }
            } header: {
                Text(routing || dnsRules ? "Порядок исполнения" : "Ресурсы")
            } footer: {
                Text(routing ? "Назначение меняется сразу в строке. Защищённые правила и сложные действия сохранены. Разделение общего списка требует подтверждения." : dnsRules ? "Показан исходный порядок DNS. Evaluate/respond и защищённые правила не преобразуются в простые назначения." : "Редактируются реальные ресурсы профиля, без создания дубликатов.")
            }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Section {
                Button(onCommit == nil ? "Готово" : "Сохранить") {
                    if let onCommit {
                        busy = true
                        Task {
                            defer { busy = false }
                            do { if draft != original { try await onCommit(draft) }; dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    } else { onSave(draft); dismiss() }
                }.disabled(busy)
                Button("Отменить",role:.cancel) { dismiss() }.disabled(busy)
                if busy { ProgressView() }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .searchable(text:$search,prompt:"Найти")
        .disabled(busy).navigationBarBackButtonHidden(busy)
        .sheet(item:$editing) { item in
            NavigationView {
                if routing && item.writable {
                    StudioRouteRuleEditor(title:item.title,value:item.value,targets:targets,endpoints:endpoints,ruleSets:availableSets) { value in
                        if item.id == records.count { replace(records+[value.value]) }
                        else if editRoute(item.id) { replaceRecord(item.id,value) }
                    }
                } else {
                    StudioSettingsRecord(title:item.title,value:item.value,path:path,writable:item.writable) { value in
                        replaceRecord(item.id,value)
                    }
                }
            }.navigationViewStyle(.stack)
        }
        .sheet(item:$linkedDNS){binding in
            NavigationView{StudioDNSCascadeEditor(title:dnsTitle(binding),root:draft,binding:binding,available:resolvers){draft=$0}}.navigationViewStyle(.stack)
        }
        .confirmationDialog("Изменить назначение только этого набора?",isPresented:Binding(get:{ pendingSplit != nil },set:{ if !$0 { pendingSplit = nil } }),titleVisibility:.visible) {
            Button("Разделить правило и изменить маршрут") {
                if let change = pendingSplit { retarget(change.index,set:change.tag,target:change.target) }
                pendingSplit = nil
            }
            Button("Отмена",role:.cancel) { pendingSplit = nil }
        } message: {
            Text("Набор получит отдельное правило непосредственно перед прежним общим правилом. Если списки пересекаются, новое назначение будет иметь приоритет.")
        }
    }
}



@MainActor
private struct StudioDNSCascadeEditor:View {
    @Environment(\.dismiss) private var dismiss
    let title:String
    let root:StudioGraphValue
    let binding:LXStudioDNSProjection.Cascade
    let available:[String]
    let onSave:(StudioGraphValue)->Void
    @State private var servers:[String]
    @State private var timeout:String
    @State private var error:String?
    init(title:String,root:StudioGraphValue,binding:LXStudioDNSProjection.Cascade,available:[String],onSave:@escaping(StudioGraphValue)->Void){
        self.title=title;self.root=root;self.binding=binding;self.available=available;self.onSave=onSave
        _servers=State(initialValue:binding.servers);_timeout=State(initialValue:binding.timeout)
    }
    var body:some View {
        Form {
            Section("Схема") {
                Text(binding.scope.isEmpty ? "Остальные DNS-запросы":StudioDNSExplanation.conditionsDescription(binding.scope))
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(servers.indices,id:\.self){index in
                    HStack{
                        Text(index==0 ? "Основной":index==1 ? "Резервный":"Аварийный")
                        Spacer()
                        Picker("Сервер",selection:Binding(get:{servers[index]},set:{servers[index]=$0})){
                            ForEach(Array(Set(available+[servers[index]])).sorted(),id:\.self){Text($0).tag($0)}
                        }.labelsHidden().disabled(!binding.writable)
                    }
                }
                if binding.writable {
                    if servers.count<3,let next=available.first(where:{!servers.contains($0)}){
                        Button("Добавить аварийный уровень"){servers.append(next)}
                    }
                    if servers.count>2 {Button("Удалить последний уровень",role:.destructive){servers.removeLast()}}
                    TextField("Тайм-аут",text:$timeout).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Text("Последовательный резерв: evaluate, принятие NOERROR/NXDOMAIN, затем следующий уровень. Параллельное избрание внутри DNS-группы настраивается в серверах.").font(.caption).foregroundStyle(.secondary)
            }
            if let error{Text(error).foregroundStyle(.red).font(.footnote)}
            Section{
                if binding.writable{Button("Готово"){
                    do{
                        let rules=root.child(["dns","rules"]) as? [Any] ?? []
                        let next=try LXStudioDNSProjection.replace(rules,id:binding.id,servers:servers,timeout:timeout,available:Set(available))
                        onSave(try root.replacing(["dns","rules"],with:StudioGraphValue(next)));dismiss()
                    }catch{self.error=error.localizedDescription}
                }}
                Button(binding.writable ? "Отменить":"Закрыть",role:.cancel){dismiss()}
            }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
private struct StudioSettingsDNSBinding: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let indices: [Int]
    let servers: [String]
    let writable: Bool
    let onSave: (StudioGraphValue) -> Void
    @State private var draft: StudioGraphValue
    @State private var error: String?
    init(title:String,root:StudioGraphValue,indices:[Int],servers:[String],writable:Bool,onSave:@escaping(StudioGraphValue)->Void) {
        self.title=title;self.indices=indices;self.servers=servers;self.writable=writable;self.onSave=onSave
        _draft=State(initialValue:root)
    }
    private var rules:[Any] { draft.child(["dns","rules"]) as? [Any] ?? [] }
    private func retarget(_ index:Int,_ server:String) {
        var next=rules
        guard writable,servers.contains(server),next.indices.contains(index),var rule=next[index] as? [String:Any],
              ["evaluate","route"].contains(rule["action"] as? String ?? "route"), rule["server"] is String else { return }
        rule["server"]=server;next[index]=rule
        do { draft=try draft.replacing(["dns","rules"],with:StudioGraphValue(next));error=nil }
        catch { self.error=error.localizedDescription }
    }
    var body:some View {
        Form {
            Section {
                Text("Изменения относятся только к выбранному применению DNS-схемы. Порядок, теги evaluate/respond, тайм-ауты и режимы RACE сохраняются.").font(.footnote).foregroundStyle(.secondary)
                if !writable { Label("Защищённое правило",systemImage:"lock").foregroundStyle(.secondary) }
            }
            Section("Последовательность DNS") {
                ForEach(indices,id:\.self) { index in
                    if rules.indices.contains(index),let rule=rules[index] as? [String:Any] {
                        VStack(alignment:.leading,spacing:4) {
                            HStack {
                                Text(StudioHumanFields.action(rule["action"] as? String ?? "route"))
                                Spacer()
                                if let target=rule["server"] as? String,["evaluate","route"].contains(rule["action"] as? String ?? "route"),writable {
                                    Menu {
                                        ForEach(servers,id:\.self) { tag in Button(tag) { retarget(index,tag) } }
                                    } label: { HStack { Text(target);Image(systemName:"chevron.down").font(.caption) } }
                                } else if let target=rule["server"] as? String { Text(target).foregroundStyle(.secondary) }
                            }
                            if let dependency=rule["match_response"] as? String { Text(dependency).font(.caption).foregroundStyle(.secondary) }
                            if let timeout=rule["timeout"] as? String { Text("Тайм-аут: "+timeout).font(.caption).foregroundStyle(.secondary) }
                            if rule["race"] as? Bool == true { Text("RACE").font(.caption) }
                            if rule["speculative"] as? Bool == true { Text("Предварительный запрос").font(.caption) }
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            Section {
                if writable { Button("Готово") { onSave(draft);dismiss() } }
                Button(writable ? "Отменить" : "Закрыть",role:.cancel) { dismiss() }
            }
        }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// A typed, flat form for normal settings. Unknown values stay in the original
/// record; only fields that the user actually changes are written back.
@MainActor
private struct StudioSettingsRecord: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let value: StudioGraphValue
    let path: [String]
    let writable: Bool
    let onSave: (StudioGraphValue) -> Void
    @State private var fields: [String:String] = [:]
    @State private var included: [String] = []
    @State private var error: String?
    private let conditions = ["domain","domain_suffix","domain_keyword","domain_regex","ip_cidr","source_ip_cidr","port","port_range","protocol","network","rule_set","clash_mode"]
    private var original: [String:Any] { value.object ?? [:] }
    private var route: Bool { path == ["route","rules"] }
    private var supported: [String] {
        if route { return conditions }
        if path == ["route","rule_set"] { return ["url","path","format","update_interval","download_detour","http_client"] }
        if path == ["dns","servers"] { return ["server","server_port","path","detour","domain_resolver","address","address_resolver","strategy","timeout","inet4_range","inet6_range","servers"] }
        if path == ["outbounds"] { return ["outbounds","default","interval","idle_timeout","tolerance","pool","pool_tolerance","min_hold","url","include","exclude"] }
        return []
    }
    private func text(_ key: String) -> String {
        guard let item = original[key] else { return "" }
        if let array = item as? [Any] { return array.map { String(describing:$0) }.joined(separator:"\n") }
        if let s = item as? String { return s }
        if let number = item as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { return number.stringValue }
        return ""
    }
    private func editable(_ key: String) -> Bool {
        guard let item = original[key] else { return true }
        if item is String { return true }
        if let n = item as? NSNumber { return CFGetTypeID(n) != CFBooleanGetTypeID() }
        if let a = item as? [Any] { return a.allSatisfy { $0 is String || ($0 as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } == true } }
        return false
    }
    private var canEdit: Bool { writable && (!route || (original["type"] as? String ?? "default") == "default") }
    private func save() {
        var next = original
        do {
            for key in supported where editable(key) {
                let initial = text(key)
                let current = fields[key] ?? ""
                if !included.contains(key) {
                    if original[key] != nil { next.removeValue(forKey:key) }
                    continue
                }
                if original[key] != nil && current == initial { continue }
                let lines = current.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }.filter { !$0.isEmpty }
                guard !lines.isEmpty else { throw NSError(domain:"ConfigStudio",code:212,userInfo:[NSLocalizedDescriptionKey:"Заполните «" + StudioHumanFields.label(key) + "» или удалите поле."]) }
                if key == "port" || key == "server_port" {
                    let numbers = lines.compactMap(Int.init)
                    guard numbers.count == lines.count, numbers.allSatisfy({ (1...65535).contains($0) }), key != "server_port" || numbers.count == 1 else {
                        throw NSError(domain:"ConfigStudio",code:213,userInfo:[NSLocalizedDescriptionKey:"Порт должен быть целым числом от 1 до 65535."])
                    }
                    next[key] = key == "server_port" || (original[key] is NSNumber && numbers.count == 1) ? numbers[0] as Any : numbers as Any
                } else if route || original[key] is [Any] || ["outbounds","servers","include","exclude"].contains(key) {
                    next[key] = original[key] is String && lines.count == 1 ? lines[0] as Any : lines as Any
                } else if let number = original[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                    guard lines.count == 1, let parsed = Int(lines[0]) else { throw NSError(domain:"ConfigStudio",code:216,userInfo:[NSLocalizedDescriptionKey:"Ожидается целое число."]) }
                    next[key] = parsed
                } else {
                    guard lines.count == 1 else { throw NSError(domain:"ConfigStudio",code:214,userInfo:[NSLocalizedDescriptionKey:"Ожидается одно значение."]) }
                    next[key] = lines[0]
                }
            }
            if route && !conditions.contains(where:{ next[$0] != nil }) {
                throw NSError(domain:"ConfigStudio",code:215,userInfo:[NSLocalizedDescriptionKey:"Нельзя превратить существующее правило в безусловное."])
            }
            onSave(try StudioGraphValue(next)); dismiss()
        } catch { self.error = error.localizedDescription }
    }
    var body: some View {
        Form {
            if route {
                Section("Действие") {
                    Text(StudioHumanFields.action(original["action"] as? String ?? "route"))
                    if let target = original["outbound"] as? String { Text(target) }
                    if let mode = original["mode"] as? String { Text(mode == "and" ? "Все (И)" : "Любое (ИЛИ)") }
                }
            }
            if canEdit {
                Section(route ? "Условия" : "Настройки") {
                    ForEach(included,id:\.self) { key in
                        VStack(alignment:.leading,spacing:4) {
                            HStack {
                                Text(StudioHumanFields.label(key)).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button(role:.destructive) { included.removeAll { $0 == key } } label: { Image(systemName:"minus.circle") }.buttonStyle(.borderless)
                            }
                            if route || original[key] is [Any] || ["outbounds","servers","include","exclude"].contains(key) {
                                TextEditor(text:Binding(get:{ fields[key] ?? "" },set:{ fields[key]=$0 }))
                                    .frame(minHeight:60).textInputAutocapitalization(.never).autocorrectionDisabled()
                            } else {
                                TextField(StudioHumanFields.label(key),text:Binding(get:{ fields[key] ?? "" },set:{ fields[key]=$0 }))
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                            }
                        }
                    }
                    Menu {
                        ForEach(supported.filter { !included.contains($0) && editable($0) },id:\.self) { key in
                            Button(StudioHumanFields.label(key)) { included.append(key); fields[key] = text(key) }
                        }
                    } label: { Label("Добавить параметр",systemImage:"plus") }
                }
            } else {
                Section { Text("Системное или сложное правило. Исходная семантика защищена; технические параметры доступны в экспертном режиме.").font(.footnote).foregroundStyle(.secondary) }
            }
            Section(canEdit ? "Остальные параметры (сохраняются)" : "Исходные параметры") {
                ForEach(original.keys.sorted().filter { !canEdit || !supported.contains($0) || !editable($0) },id:\.self) { key in
                    if let field = original[key] {
                        VStack(alignment:.leading,spacing:4) {
                            Text(StudioHumanFields.label(key))
                            Text(StudioDocumentFormatter.summary(field,key:key)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            Section {
                if canEdit { Button("Готово") { save() } }
                Button(canEdit ? "Отменить" : "Закрыть",role:.cancel) { dismiss() }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .onAppear {
            included = supported.filter { original[$0] != nil && editable($0) }
            fields = Dictionary(uniqueKeysWithValues:included.map { ($0,text($0)) })
        }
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
    private let sections: [([String],String,String)] = [
        (["route","rules"],"Маршрутизация","arrow.triangle.branch"),
        (["route","rule_set"],"Наборы правил","list.bullet.rectangle"),
        (["dns","servers"],"DNS-серверы и группы","network"),
        (["dns","rules"],"DNS · правила","globe"),
        (["outbounds"],"Группы, стратегии и цепочки","point.3.connected.trianglepath.dotted"),
        (["endpoints"],"Endpoints · корпоративные и Tailscale","building.2"),
        (["inbounds"],"Входы · TUN и локальные сети","arrow.down.to.line"),
        (["http_clients"],"HTTP-клиенты","network"),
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
            if StudioSettingsCollection.supports(path) {
                StudioSettingsCollection(title:name,path:path,root:draft) { draft = $0 }
            } else if let child=try? StudioGraphValue(value) {
                StudioGraphValueEditor(title:name,field:path.last ?? "",value:child) { update(path,$0) }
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
    var body: some View {
        Form {
            Section {
                Text("Фактические настройки сформированного профиля. Изменения заменяют значения, а не добавляют вторые правила. Все изменения применяются после проверки ядром.").font(.footnote).foregroundStyle(.secondary)
                if changed { Text("Есть несохранённые изменения").foregroundStyle(.orange).font(.caption) }
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
            }
            Section("Конфигурация") {
                ForEach(sections.indices,id:\.self) { i in
                    let item=sections[i]
                    if focus == nil || focus == item.0 { link(item.0,item.1,item.2) }
                }
                if focus == nil {
                    NavigationLink { StudioGraphValueEditor(title:"Эксперт · JSON",value:draft) { update([],$0) } }
                        label:{ Label("Экспертный редактор",systemImage:"curlybraces") }
                }
            }
            if profileTools {
                Section("Источники и инструменты") {
                    NavigationLink { CS01WorkspaceView() } label: { Label("Источники, узлы и шаблоны",systemImage:"square.stack.3d.up") }
                    NavigationLink { LocalGeneratorView() } label: { Label("Локальная генерация",systemImage:"slider.horizontal.3") }
                    NavigationLink { LXRuntimeSettingsView() } label: { Label("Стратегии и устойчивость LX",systemImage:"bolt.shield") }
                    // Legacy per-field editor is not a second primary settings path.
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
                    if StudioSettingsCollection.supports(focus) {
                        StudioSettingsCollection(title:title,path:focus,root:snapshot.current,onCommit:{ edited in
                            guard edited != snapshot.current else { return }
                            try await session.saveEffectiveGraph(baseline:snapshot.baseline,draft:edited.json,revision:snapshot.revision,source:snapshot.source)
                        })
                    } else {
                        StudioGraphValueEditor(title:title,field:focus.last ?? "",value:value,onCommit:{ edited in
                            guard edited != value else { return }
                            let draft=try snapshot.current.replacing(focus,with:edited)
                            try await session.saveEffectiveGraph(baseline:snapshot.baseline,draft:draft.json,revision:snapshot.revision,source:snapshot.source)
                        })
                    }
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
