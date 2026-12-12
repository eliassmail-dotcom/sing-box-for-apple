import Foundation

/// A sparse, lossless revision of the *actual* emitted configuration. No
/// synthetic rule tags and no duplicated built-in rules. A missing value is
/// distinct from the JSON value null. Tagged arrays are addressed by identity,
/// not index; ordered untagged rule arrays are replaced as a unit.
public struct LXGraphPath: Codable, Equatable, Hashable, Sendable {
    public let key: String?
    public let tag: String?
    public let kind: String?
    public init(key: String) { self.key = key; self.tag = nil; self.kind = nil }
    public init(tag: String, kind: String) { self.key = nil; self.tag = tag; self.kind = kind }
}
public struct LXGraphEdit: Codable, Equatable, Hashable, Sendable {
    public let path: [LXGraphPath]
    public let expected: String?
    public let value: String?
}

public enum LXEffectiveGraph {
    private static let forbidden = Set(["__proto__", "constructor", "prototype"])
    private static func conflict() -> NSError {
        NSError(domain: "ConfigStudio", code: 109, userInfo: [NSLocalizedDescriptionKey: "Конфигурация источника изменилась или изменение неоднозначно. Перечитайте профиль и согласуйте изменения."])
    }
    public static func decode(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }
    public static func encode(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
    private static func equal(_ a: Any?, _ b: Any?) throws -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return try encode(a) == encode(b)
    }
    private static func tagged(_ list: [Any]) -> [(String, String, Any)]? {
        var seen = Set<String>()
        var result: [(String, String, Any)] = []
        for value in list {
            guard let item = value as? [String: Any], let tag = item["tag"] as? String,
                  !tag.isEmpty, seen.insert(tag).inserted else { return nil }
            result.append((tag, item["type"] as? String ?? "", value))
        }
        return result
    }
    public static func edits(from baseline: String, to draft: String) throws -> [LXGraphEdit] {
        guard let old = try decode(baseline) as? [String: Any],
              let new = try decode(draft) as? [String: Any] else { throw conflict() }
        var result: [LXGraphEdit] = []
        func emit(_ path: [LXGraphPath], _ a: Any?, _ b: Any?) throws {
            guard !path.isEmpty, path.count <= 32, result.count < 2048 else { throw conflict() }
            result.append(.init(path: path, expected: try a.map(encode), value: try b.map(encode)))
        }
        func walk(_ path: [LXGraphPath], _ a: Any?, _ b: Any?) throws {
            if try equal(a,b) { return }
            if let a = a as? [String: Any], let b = b as? [String: Any] {
                for key in Set(a.keys).union(b.keys).sorted() {
                    guard !forbidden.contains(key) else { throw conflict() }
                    try walk(path + [.init(key: key)], a[key], b[key])
                }
                return
            }
            if let a = a as? [Any], let b = b as? [Any],
               let x = tagged(a), let y = tagged(b) {
                let oldTags = x.map { $0.0 }, newTags = y.map { $0.0 }
                let oldSet = Set(oldTags), newSet = Set(newTags)
                let retained = oldTags.filter { newSet.contains($0) }
                let added = newTags.filter { !oldSet.contains($0) }
                if newTags == retained + added {
                    let oldMap = Dictionary(uniqueKeysWithValues: x.map { ($0.0, ($0.1,$0.2)) })
                    let newMap = Dictionary(uniqueKeysWithValues: y.map { ($0.0, ($0.1,$0.2)) })
                    for (tag, kind, value) in x {
                        let p = path + [.init(tag: tag, kind: kind)]
                        guard let next = newMap[tag] else { try emit(p, value, nil); continue }
                        // A provider leaf must not silently become another connection
                        // with a reused name. Check its complete old object.
                        let leaf = ["outbounds","endpoints"].contains(path.first?.key ?? "") &&
                            !["selector","urltest","chain","direct","block","dns"].contains(kind)
                        if next.0 != kind || leaf {
                            if try !equal(value,next.1) { try emit(p,value,next.1) }
                        } else { try walk(p, value, next.1) }
                    }
                    for (tag, kind, value) in y where oldMap[tag] == nil {
                        try emit(path + [.init(tag: tag,kind: kind)], nil, value)
                    }
                    return
                }
            }
            try emit(path,a,b)
        }
        try walk([],old,new)
        return result
    }

    /// A conservative three-way merge for an ordered untagged rule program.
    /// Supports independent replacements, and one explicit split of a pure
    /// OR rule_set rule. Never guesses a source identity or changes its order.
    /// Existing serialized edits remain wire-compatible with older releases.
    private static func rebaseMembershipOfRules(_ before: [Any], _ after: [Any], _ current: [Any]) throws -> [Any]? {
        let b=try before.map(encode), a=try after.map(encode), c=try current.map(encode)
        let old=Dictionary(grouping:b.indices,by:{b[$0]}), new=Dictionary(grouping:a.indices,by:{a[$0]})
        let now=Dictionary(grouping:c.indices,by:{c[$0]})
        // Only pure insertions/deletions; do not identify modified or moved
        // rules by index. Duplicates are intrinsically ambiguous.
        guard old.values.allSatisfy({$0.count==1}),new.values.allSatisfy({$0.count==1}) else{return nil}
        let retained=b.filter{new[$0] != nil}
        guard retained == a.filter({old[$0] != nil}), !retained.isEmpty else{return nil}
        let removed=b.filter{new[$0]==nil},added=a.filter{old[$0]==nil}
        guard removed.isEmpty || added.isEmpty else{return nil}
        var result=current
        if added.isEmpty {
            guard !removed.isEmpty else{return nil}
            for key in removed {
                guard now[key]?.count==1 else{return nil}
            }
            let indices=Set(removed.compactMap{now[$0]?.first})
            return current.enumerated().filter{!indices.contains($0.offset)}.map(\.element)
        }
        guard !added.isEmpty,added.allSatisfy({now[$0]==nil}) else{return nil}
        // All insertion gaps must still be exactly bounded by the adjacent
        // original rules. A new upstream rule in that gap requires review.
        var insertions:[(Int,[Any])]=[]
        var cursor=0
        while cursor<a.count {
            if old[a[cursor]] != nil {cursor+=1;continue}
            let start=cursor
            while cursor<a.count && old[a[cursor]]==nil {cursor+=1}
            let left=start>0 ? a[start-1] : nil
            let right=cursor<a.count ? a[cursor] : nil
            let l:Int,r:Int
            if let left {guard let p=now[left],p.count==1 else{return nil};l=p[0]}else{l = -1}
            if let right {guard let p=now[right],p.count==1 else{return nil};r=p[0]}else{r=c.count}
            guard r==l+1 else{return nil}
            insertions.append((r,Array(after[start..<cursor])))
        }
        let positions=insertions.map(\.0)
        guard Set(positions).count==positions.count,positions==positions.sorted() else{return nil}
        for (index,values) in insertions.reversed(){result.insert(contentsOf:values,at:index)}
        return result
    }

    private static func rebaseRules(_ before: [Any], _ after: [Any], _ current: [Any],
                                    layer: String) throws -> [Any]? {
        guard before.count <= 4096, after.count <= 4096, current.count <= 4096,
              before.allSatisfy({ $0 is [String: Any] }), after.allSatisfy({ $0 is [String: Any] }),
              current.allSatisfy({ $0 is [String: Any] }) else { return nil }
        let b = try before.map(encode), a = try after.map(encode), c = try current.map(encode)
        if b.count != a.count, let membership=try rebaseMembershipOfRules(before,after,current){return membership}
        var operations: [(Int, [Any], [String])] = []
        if b.count == a.count {
            let oldPositions = Dictionary(grouping: b.indices, by: { b[$0] })
            let newPositions = Dictionary(grouping: a.indices, by: { a[$0] })
            for i in b.indices where b[i] != a[i] {
                // A reordered existing rule is not a replacement.
                guard oldPositions[b[i]]?.count == 1, newPositions[a[i]]?.count == 1,
                      oldPositions[a[i]] == nil, newPositions[b[i]] == nil else { return nil }
                operations.append((i,[after[i]],[a[i]]))
            }
        } else if layer == "route", a.count == b.count + 1 {
            var start = 0
            while start < b.count && b[start] == a[start] { start += 1 }
            guard start < b.count, start + 1 < a.count,
                  Array(b.dropFirst(start+1)) == Array(a.dropFirst(start+2)),
                  let original = before[start] as? [String:Any],
                  let selected = after[start] as? [String:Any],
                  let target = selected["outbound"] as? String,
                  let tag = LXStudioRouteProjection.ruleSets(selected).first,
                  LXStudioRouteProjection.ruleSets(selected).count == 1,
                  LXStudioRouteProjection.isSimpleSetRule(original),
                  let generated = try? LXStudioRouteProjection.retarget(before,index:start,ruleSet:tag,target:target,available:[target],endpoints:[]),
                  try generated.map(encode) == a else { return nil }
            operations.append((start, Array(after[start...start+1]), Array(a[start...start+1])))
        } else { return nil }
        guard !operations.isEmpty else { return nil }
        let currentPositions = Dictionary(grouping: c.indices, by: { c[$0] })
        var replacements: [(Int, [Any])] = []
        var used = Set<Int>()
        var previousIndex = -1
        for (index,values,keys) in operations {
            guard b.filter({ $0 == b[index] }).count == 1,
                  let positions = currentPositions[b[index]], positions.count == 1,
                  let position = positions.first, position > previousIndex,
                  used.insert(position).inserted,
                  keys.allSatisfy({ currentPositions[$0] == nil }) else { return nil }
            previousIndex = position
            replacements.append((position,values))
        }
        var result = current
        for (position,values) in replacements.reversed() {
            result.replaceSubrange(position...position,with:values)
        }
        return result
    }

    public static func apply(_ json: String, edits: [LXGraphEdit]) throws -> String {
        guard !edits.isEmpty else { return json }
        guard edits.count <= 2048, var root = try decode(json) as? [String: Any] else { throw conflict() }
        var seen = Set<[LXGraphPath]>()
        func replace(_ current: Any?, _ edit: LXGraphEdit, _ depth: Int) throws -> Any? {
            if depth == edit.path.count {
                let expected = try edit.expected.map(decode), desired = try edit.value.map(decode)
                if try equal(current, desired) { return current }
                if try equal(current, expected) { return desired }
                if edit.path.count == 2, let layer = edit.path.first?.key,
                   ["route","dns"].contains(layer), edit.path.last?.key == "rules",
                   let before = expected as? [Any], let after = desired as? [Any], let now = current as? [Any],
                   let merged = try rebaseRules(before,after,now,layer:layer) { return merged }
                // Rebase explicit removals/appends in dynamic group membership.
                if ["outbounds","servers"].contains(edit.path.last?.key ?? ""),
                   edit.path.contains(where: { $0.tag != nil }),
                   let before = expected as? [String], let after = desired as? [String],
                   let now = current as? [String], Set(before).count == before.count,
                   Set(after).count == after.count, Set(now).count == now.count {
                    let removed = Set(before).subtracting(after)
                    let added = after.filter { !before.contains($0) }
                    if after == before.filter({ !removed.contains($0) }) + added {
                        let keep = now.filter { !removed.contains($0) }
                        return keep + added.filter { !keep.contains($0) }
                    }
                }
                throw conflict()
            }
            let step = edit.path[depth]
            if let key = step.key, step.tag == nil, step.kind == nil, !forbidden.contains(key),
               var object = current as? [String: Any] {
                object[key] = try replace(object[key],edit,depth+1)
                return object
            }
            if let tag = step.tag, let kind = step.kind, step.key == nil,
               var array = current as? [Any], let entries = tagged(array) {
                if let index = entries.firstIndex(where: { $0.0 == tag }) {
                    guard entries[index].1 == kind else { throw conflict() }
                    if let next = try replace(array[index],edit,depth+1) {
                        guard let obj = next as? [String: Any], obj["tag"] as? String == tag else { throw conflict() }
                        array[index] = next
                    } else { array.remove(at:index) }
                } else {
                    guard depth+1 == edit.path.count else { throw conflict() }
                    if let next = try replace(nil,edit,depth+1) {
                        guard let obj = next as? [String: Any], obj["tag"] as? String == tag,
                              (obj["type"] as? String ?? "") == kind else { throw conflict() }
                        array.append(next)
                    }
                }
                return array
            }
            throw conflict()
        }
        for edit in edits {
            guard !edit.path.isEmpty, edit.path.count <= 32, seen.insert(edit.path).inserted,
                  let changed = try replace(root,edit,0) as? [String: Any] else { throw conflict() }
            root = changed
        }
        let output = try encode(root)
        return try equal(root,decode(json)) ? json : output
    }
}


/// Lossless settings-first projection for ordinary routing. This does not invent
/// a tag in an untagged rule. Positions are only local draft addresses, never
/// persisted identities. Only a pure rule_set OR list may be split safely.
public enum LXStudioRouteProjection {
    public static func ruleSets(_ rule: [String: Any]) -> [String] {
        if let values = rule["rule_set"] as? [String] { return values }
        if let value = rule["rule_set"] as? String { return [value] }
        return []
    }
    public static func isSimpleSetRule(_ rule: [String: Any]) -> Bool {
        guard (rule["action"] as? String ?? "route") == "route",
              rule["outbound"] is String,
              !ruleSets(rule).isEmpty,
              Set(ruleSets(rule)).count == ruleSets(rule).count else { return false }
        return Set(rule.keys).isSubset(of: ["type", "rule_set", "action", "outbound"]) &&
            (rule["type"] as? String ?? "default") == "default"
    }
    public static func isProtected(_ rule: [String: Any], endpoints: Set<String>) -> Bool {
        let action = rule["action"] as? String ?? "route"
        guard action == "route", let target = rule["outbound"] as? String else { return true }
        if endpoints.contains(target) || target == "tailscale" || rule["ip_is_private"] != nil ||
            rule["source_ip_cidr"] != nil || rule["inbound"] != nil || rule["protocol"] != nil ||
            rule["clash_mode"] as? String == "Direct" || rule["clash_mode"] as? String == "Global" { return true }
        // The generator's early corporate bootstrap and LAN rules must not
        // be retargeted by a generic rule editor. Until durable provenance is
        // available, only known non-system rule-set rules are writable here.
        let sets = ruleSets(rule)
        if sets.isEmpty { return true }
        return sets.contains { tag in
            let key = tag.lowercased()
            return ["corp", "tailscale", "localdev", "bootstrap", "private", "lan", "sso"].contains {
                key == $0 || key.hasPrefix($0 + "-") || key.hasPrefix($0 + "_")
            }
        }
    }
    /// For xv. profiles the unconditional private fallback is the last
    /// mandatory system rule. Before it, do not infer editability from fields.
    /// For other imported profiles only the previously recognized public SRS
    /// subset is editable; unknown ordering is never treated as provenance.
    public static func systemBoundary(_ rules: [Any]) -> Int? {
        let matches = rules.indices.filter { i in
            guard let rule = rules[i] as? [String:Any] else { return false }
            return rule["ip_is_private"] as? Bool == true &&
                (rule["action"] as? String ?? "route") == "route" &&
                rule["outbound"] as? String == "direct" &&
                Set(rule.keys).isSubset(of:["ip_is_private","action","outbound","type"])
        }
        guard matches.count == 1, let boundary = matches.first,
              rules.prefix(boundary).contains(where: { ($0 as? [String:Any])?["action"] as? String == "hijack-dns" }),
              rules.prefix(boundary).contains(where: { ($0 as? [String:Any])?["clash_mode"] as? String == "Global" }) else { return nil }
        return boundary
    }

    public static let editableMatchFields: Set<String> = ["domain","domain_suffix","domain_keyword","domain_regex","ip_cidr","source_ip_cidr","port","port_range","protocol","network","rule_set","clash_mode"]
    private static let protectedFamilies = ["corp","tailscale","localdev","bootstrap","private","lan","sso"]
    public static func isOrdinaryScope(_ scope: [String:Any], depth: Int = 0) -> Bool {
        guard depth < 16 else { return false }
        let type = scope["type"] as? String ?? "default"
        if type == "logical" {
            guard Set(scope.keys).isSubset(of:["type","mode","rules","invert"]),
                  ["and","or"].contains(scope["mode"] as? String ?? ""),
                  let children = scope["rules"] as? [[String:Any]], !children.isEmpty else { return false }
            return children.allSatisfy { isOrdinaryScope($0,depth:depth+1) }
        }
        guard type == "default",
              Set(scope.keys).isSubset(of:editableMatchFields.union(["type","invert"])),
              !Set(scope.keys).isDisjoint(with:editableMatchFields) else { return false }
        for key in editableMatchFields where scope[key] != nil {
            if let array=scope[key] as? [Any],array.isEmpty {return false}
            if let value=scope[key] as? String,value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{return false}
        }
        if scope["clash_mode"] as? String == "Direct" || scope["clash_mode"] as? String == "Global" { return false }
        if scope["source_ip_cidr"] != nil || scope["protocol"] != nil { return false }
        if ruleSets(scope).contains(where: { tag in
            protectedFamilies.contains { family in
                let t=tag.lowercased();return t==family || t.hasPrefix(family+"-") || t.hasPrefix(family+"_")
            }
        }) { return false }
        return true
    }

    public static func isProtected(_ rules: [Any], index: Int, endpoints: Set<String>) -> Bool {
        guard rules.indices.contains(index), let rule = rules[index] as? [String:Any] else { return true }
        guard let boundary=systemBoundary(rules) else { return isProtected(rule,endpoints:endpoints) }
        guard index > boundary else { return true }
        let action=rule["action"] as? String ?? "route"
        guard ["route","reject"].contains(action),
              action == "reject" || (rule["outbound"] as? String).map({ !endpoints.contains($0) && $0 != "tailscale" }) == true else { return true }
        let scope=rule.filter { !["action","outbound"].contains($0.key) }
        return !isOrdinaryScope(scope)
    }

    public static func validateOrdinaryRule(_ rule: [String:Any], available: Set<String>, endpoints: Set<String>) throws {
        let action=rule["action"] as? String ?? "route"
        guard ["route","reject"].contains(action), isOrdinaryScope(rule.filter{ !["action","outbound"].contains($0.key) }),
              action == "reject" ? rule["outbound"] == nil : (rule["outbound"] as? String).map({available.contains($0) && !endpoints.contains($0) && $0 != "tailscale"}) == true else {
            throw NSError(domain:"ConfigStudio",code:217,userInfo:[NSLocalizedDescriptionKey:"Укажите непустое условие и допустимое действие; системные условия защищены."])
        }
    }

    /// Keep a move inside its contiguous editable region. It may not cross a
    /// protected record, even if a future generator introduces one after the boundary.
    public static func move(_ rules: [Any], index: Int, direction: Int, endpoints: Set<String>) throws -> [Any] {
        let next=index+direction
        guard abs(direction)==1, rules.indices.contains(index), rules.indices.contains(next),
              !isProtected(rules,index:index,endpoints:endpoints), !isProtected(rules,index:next,endpoints:endpoints) else {
            throw NSError(domain:"ConfigStudio",code:218,userInfo:[NSLocalizedDescriptionKey:"Нельзя менять порядок через защищённое правило."])
        }
        var result=rules;result.swapAt(index,next);return result
    }

    public static func retarget(_ rules: [Any], index: Int, ruleSet: String?, target: String,
                                available: Set<String>, endpoints: Set<String>) throws -> [Any] {
        guard rules.indices.contains(index), let rule = rules[index] as? [String: Any],
              !isProtected(rules, index: index, endpoints: endpoints), available.contains(target),
              !endpoints.contains(target), let previous = rule["outbound"] as? String else {
            throw NSError(domain: "ConfigStudio", code: 210, userInfo: [NSLocalizedDescriptionKey: "Правило защищено или назначение недоступно."])
        }
        guard previous != target else { return rules }
        var result = rules
        var edited = rule
        edited["outbound"] = target
        if let ruleSet {
            let sets = ruleSets(rule)
            guard isSimpleSetRule(rule), sets.contains(ruleSet) else {
                throw NSError(domain: "ConfigStudio", code: 211, userInfo: [NSLocalizedDescriptionKey: "Нельзя разделить составное правило без изменения его семантики."])
            }
            if sets.count > 1 {
                edited["rule_set"] = [ruleSet]
                var remainder = rule
                remainder["rule_set"] = sets.filter { $0 != ruleSet }
                // Place the selected set immediately before its original OR
                // remainder; no unrelated rule moves and no duplicate set.
                result.replaceSubrange(index...index, with: [edited, remainder])
                return result
            }
        }
        result[index] = edited
        return result
    }
}


/// Projection of the *exact* sequential cascade emitted by the existing CS2
/// compiler. No approximation of arbitrary evaluate/respond/race programs.
/// Replacement preserves the original scope and refuses external tag users.
public enum LXStudioDNSProjection {
    public struct Cascade: Identifiable {
        public let id: String
        public let indices: [Int]
        public let scope: [String:Any]
        public let servers: [String]
        public let timeout: String
        public let writable: Bool
    }
    private static let operations:Set<String>=["action","server","tag","timeout"]
    private static func same(_ a:Any,_ b:Any)->Bool{
        guard let x=try? LXEffectiveGraph.encode(a),let y=try? LXEffectiveGraph.encode(b) else{return false}
        return x==y
    }
    private static func scope(_ item:[String:Any])->[String:Any]{item.filter{!operations.contains($0.key)}}
    private static func supportedScope(_ scope:[String:Any],depth:Int=0)->Bool{
        guard depth<16 else{return false}
        if scope["type"] as? String=="logical" {
            guard Set(scope.keys).isSubset(of:["type","mode","rules","invert"]),["and","or"].contains(scope["mode"] as? String ?? ""),
                let children=scope["rules"] as? [[String:Any]],!children.isEmpty else{return false}
            return children.allSatisfy{supportedScope($0,depth:depth+1)}
        }
        let fields:Set<String>=["type","invert","domain","domain_suffix","domain_keyword","domain_regex","rule_set","clash_mode"]
        return Set(scope.keys).isSubset(of:fields)
    }
    private static func references(_ value:Any,tag:String)->Bool{
        if let dict=value as? [String:Any]{
            if dict["match_response"] as? String==tag{return true}
            return dict.values.contains{references($0,tag:tag)}
        }
        if let list=value as? [Any]{return list.contains{references($0,tag:tag)}}
        return false
    }
    public static func cascades(_ rules:[Any])->[Cascade]{
        guard let items=rules as? [[String:Any]] else{return []}
        var result:[Cascade]=[],i=0
        while i<items.count {
            let first=items[i]
            guard first["action"] as? String=="evaluate",let id=first["tag"] as? String,id.hasPrefix("dns-eval-"),
                  let timeout=first["timeout"] as? String,let firstServer=first["server"] as? String else{i+=1;continue}
            let conditions=scope(first)
            guard supportedScope(conditions) else{i+=1;continue}
            var cursor=i,servers:[String]=[],tags:[String]=[],valid=true
            while cursor+2<items.count && items[cursor]["action"] as? String=="evaluate"{
                let step=items[cursor]
                let expectedTag=tags.isEmpty ? id:id+"-reserve"
                guard tags.count<2,let server=step["server"] as? String,
                    step["tag"] as? String==expectedTag,step["timeout"] as? String==timeout,
                    same(scope(step),conditions) else{valid=false;break}
                let responseScope=(conditions["type"] as? String=="logical" || conditions["invert"] as? Bool==true) ? [:]:conditions
                for (offset,code) in [(1,"NOERROR"),(2,"NXDOMAIN")] {
                    var expected=responseScope;expected["match_response"]=expectedTag;expected["response_rcode"]=code;expected["action"]="respond"
                    if !same(items[cursor+offset],expected){valid=false;break}
                }
                if !valid{break}
                servers.append(server);tags.append(expectedTag);cursor+=3
            }
            guard valid,!tags.isEmpty,cursor<items.count,items[cursor]["action"] as? String=="route",items[cursor]["tag"]==nil,
                  let last=items[cursor]["server"] as? String,items[cursor]["timeout"] as? String==timeout,
                  same(scope(items[cursor]),conditions) else{i+=1;continue}
            servers.append(last)
            let indices=Array(i...cursor)
            let outside=items.enumerated().filter{!indices.contains($0.offset)}.map(\.element)
            let external=tags.contains{tag in outside.contains{references($0,tag:tag)||$0["tag"] as? String==tag}}
            let key=id.lowercased()
            let protected=key.contains("bootstrap") || key.contains("corp") || key.contains("tailscale") || key.contains("localdev") ||
                servers.contains{let key=$0.lowercased();return key=="local" || key.hasPrefix("corp-") || key.hasPrefix("tailscale-") || key.hasPrefix("bootstrap-") }
            // Unqualified cascade must be terminal; otherwise it shadows
            // subsequent policies and is not an ordinary default binding.
            let writable = !protected && !external && (conditions.isEmpty ? cursor==items.count-1:true) && firstServer==servers.first
            result.append(.init(id:id,indices:indices,scope:conditions,servers:servers,timeout:timeout,writable:writable))
            i=cursor+1
        }
        return result
    }
    public static func linked(_ route:[String:Any],rules:[Any])->[Cascade]{
        let matcher=route.filter{!["action","outbound"].contains($0.key)}
        guard !matcher.isEmpty else{return []}
        return cascades(rules).filter{same($0.scope,matcher)}
    }
    public static func replace(_ rules:[Any],id:String,servers:[String],timeout:String,available:Set<String>)throws->[Any]{
        func invalid()->NSError{NSError(domain:"ConfigStudio",code:220,userInfo:[NSLocalizedDescriptionKey:"Схема защищена, неоднозначна или содержит недопустимые серверы."])}
        let found=cascades(rules).filter{$0.id==id}
        guard found.count==1,let binding=found.first,binding.writable,
              (2...3).contains(servers.count),Set(servers).count==servers.count,servers.allSatisfy({available.contains($0)}),
              timeout.range(of:"^[1-9][0-9]*(ms|s|m)$",options:.regularExpression) != nil,
              let start=binding.indices.first,let end=binding.indices.last else{throw invalid()}
        if servers==binding.servers && timeout==binding.timeout{return rules}
        let newTags=servers.count==3 ? [id,id+"-reserve"]:[id]
        let outside=rules.enumerated().filter{!binding.indices.contains($0.offset)}.map(\.element)
        guard !newTags.contains(where:{tag in outside.contains{item in references(item,tag:tag)||((item as? [String:Any])?["tag"] as? String)==tag}}) else{throw invalid()}
        var replacement:[[String:Any]]=[]
        for (index,server) in servers.dropLast().enumerated(){
            let tag=newTags[index]
            var evaluation=binding.scope;evaluation["action"]="evaluate";evaluation["server"]=server;evaluation["tag"]=tag;evaluation["timeout"]=timeout
            replacement.append(evaluation)
            for code in ["NOERROR","NXDOMAIN"]{
                var respond=(binding.scope["type"] as? String=="logical" || binding.scope["invert"] as? Bool==true) ? [:]:binding.scope
                respond["match_response"]=tag;respond["response_rcode"]=code;respond["action"]="respond";replacement.append(respond)
            }
        }
        var final=binding.scope;final["action"]="route";final["server"]=servers.last!;final["timeout"]=timeout;replacement.append(final)
        var output=rules;output.replaceSubrange(start...end,with:replacement);return output
    }
}
