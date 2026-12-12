import assert from "node:assert/strict";
import test from "node:test";
import vm from "node:vm";
import {readFileSync} from "node:fs";
const source=readFileSync(new URL("../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift",import.meta.url),"utf8").split('###"""')[1].split('"""###')[0];
const context=vm.createContext({URL,URLSearchParams,TextEncoder,TextDecoder,structuredClone,atob});
vm.runInContext(source,context);
const node=(tag,server)=>({type:"vless",tag,server,server_port:443,uuid:"11111111-1111-4111-8111-111111111111",tls:{enabled:true,server_name:server}});
const nodes=[node("Gemini Base","base.example.org"),node("Gemini other","other.example.org"),node("Белый список","white.example.org"),node("Россия transport","ru.example.org")];
const env={EXCLUDED_NODE_NAME_PARTS:"Россия",WHITELIST_NODE_NAME_PARTS:"белый",RUSSIA_CHAIN_NODE_NAME_PARTS:"Россия",GEMINI_NODES:"Gemini",CORP_DNS_DYNAMIC:"true"};
const query={gmode:"true",gemini_dns:"true",ruchain:"true",corp:"true",corp_demo:"true",tail:"true",localdev:"true"};
const run=(policy={},input=nodes)=>JSON.parse(context.__localYcGenerator(JSON.stringify({raw:JSON.stringify(input),env,query,policy,mode:"generate"})));
const base=run();assert.equal(base.ok,true,base.error);
const graph=JSON.parse(base.json),apple=graph.route.rule_set.find(x=>x.tag==="apple-domains");
assert.ok(apple);
const edit={path:[{key:"route"},{key:"rule_set"},{tag:apple.tag,kind:apple.type},{key:"url"}],expected:JSON.stringify(apple.url),value:JSON.stringify("https://example.org/apple.srs")};
test("actual built-in SRS and special routing are present; empty edits preserve output bytes",()=>{
  assert.equal(run({graphEdits:[]}).json,base.json);
  for(const tag of ["apple-domains","telegram-domains","telegram-ip","google-domains","google-ip","youtube-domains"])assert.ok(graph.route.rule_set.some(x=>x.tag===tag),tag);
});
test("editing existing SRS replaces original record; unknowns and full route/DNS preserved",()=>{
  const edited=run({graphEdits:[edit]});assert.equal(edited.ok,true,edited.error);
  assert.equal(edited.baselineJSON,base.json);
  const desired=structuredClone(graph);desired.route.rule_set.find(x=>x.tag===apple.tag).url="https://example.org/apple.srs";
  assert.deepEqual(JSON.parse(edited.json),desired);
});
test("subscription refresh keeps user SRS edits without freezing new nodes",()=>{
  const refreshed=run({graphEdits:[edit]},[...nodes,node("Gemini Fresh","fresh.example.org")]);assert.equal(refreshed.ok,true,refreshed.error);
  const next=JSON.parse(refreshed.json);assert.equal(next.route.rule_set.find(x=>x.tag===apple.tag).url,"https://example.org/apple.srs");
  assert.ok(next.outbounds.some(x=>x.server==="fresh.example.org"));
});
test("stale and unsafe graph edits fail closed",()=>{
  const bad={...edit,expected:JSON.stringify("https://conflict.invalid")};
  assert.equal(run({graphEdits:[bad]}).error,"CS2_EFFECTIVE_GRAPH_CONFLICT");
  assert.equal(run({graphEdits:[{path:[{key:"__proto__"}],value:"{}"}]}).error,"CS2_EFFECTIVE_GRAPH_CONFLICT");
});
test("local conditions, ports and rule order are editable without duplicated rules",()=>{
  const rules=structuredClone(graph.route.rules);
  const newRule={domain:["example.org"],port:[443],action:"route",outbound:"direct"};
  rules.splice(rules.length-1,0,newRule);
  const edited=run({graphEdits:[{path:[{key:"route"},{key:"rules"}],expected:JSON.stringify(graph.route.rules),value:JSON.stringify(rules)}]});
  assert.equal(edited.ok,true,edited.error);assert.deepEqual(JSON.parse(edited.json).route.rules,rules);
});

test("independent changed source rule and user route edit rebase without array overwrite",()=>{
  const desired=structuredClone(graph.route.rules);
  const appleIndex=desired.findIndex(x=>Array.isArray(x.rule_set)&&x.rule_set.includes("apple-domains"));
  assert.ok(appleIndex>=0);
  desired[appleIndex].outbound=desired[appleIndex].outbound==="direct"?"Стратегия":"direct";
  const old=structuredClone(graph.route.rules);
  const injected={domain:["upstream.example.org"],action:"route",outbound:"direct"};
  const sourceEdit={path:[{key:"route"},{key:"rules"}],expected:JSON.stringify(old),value:JSON.stringify([injected,...old])};
  // Two operations at the same path are deliberately rejected by the wire
  // contract, so exercise the merge helper with a fresh generated baseline
  // using its isolated compiler closure in a test-only VM.
  const exposed=source.replace(/\}\)\(\);\s*$/,"globalThis.__graphTest=applyEffectiveGraphEdits;})();");
  const ctx=vm.createContext({URL,URLSearchParams,TextEncoder,TextDecoder,structuredClone,atob});
  vm.runInContext(exposed,ctx);
  const refreshed=ctx.__graphTest(graph,[sourceEdit]);
  const user={path:sourceEdit.path,expected:JSON.stringify(old),value:JSON.stringify(desired)};
  const result=ctx.__graphTest(refreshed,[user]);
  assert.deepEqual(JSON.parse(JSON.stringify(result.route.rules)),[injected,...desired]);
  const concurrent=structuredClone(graph);
  concurrent.route.rules[appleIndex].outbound="upstream-only";
  assert.throws(()=>ctx.__graphTest(concurrent,[user]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
  const ambiguous=structuredClone(graph);
  ambiguous.route.rules.push(old[appleIndex]);
  assert.throws(()=>ctx.__graphTest(ambiguous,[user]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
  const reordered=structuredClone(old);
  [reordered[0],reordered[1]]=[reordered[1],reordered[0]];
  assert.throws(()=>ctx.__graphTest(refreshed,[{...user,value:JSON.stringify(reordered)}]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
});
test("explicit OR split preserves other source rules, no duplicate set",()=>{
  const ctx=vm.createContext({URL,URLSearchParams,TextEncoder,TextDecoder,structuredClone,atob});
  vm.runInContext(source.replace(/\}\)\(\);\s*$/,"globalThis.__graphTest=applyEffectiveGraphEdits;})();"),ctx);
  const old=[{action:"sniff"},{rule_set:["telegram-domains","youtube-domains"],action:"route",outbound:"proxy"},{rule_set:["ru-domains"],action:"route",outbound:"direct"}];
  const desired=[old[0],{...old[1],rule_set:["telegram-domains"],outbound:"direct"},{...old[1],rule_set:["youtube-domains"]},old[2]];
  const upstream={domain:["upstream.example.org"],action:"route",outbound:"direct"};
  const actual={route:{rules:[...old,upstream]}};
  const patch={path:[{key:"route"},{key:"rules"}],expected:JSON.stringify(old),value:JSON.stringify(desired)};
  assert.deepEqual(JSON.parse(JSON.stringify(ctx.__graphTest(actual,[patch]).route.rules)),[...desired,upstream]);
  const incompatible=structuredClone(desired);incompatible[1].port=[443];
  assert.throws(()=>ctx.__graphTest(actual,[{...patch,value:JSON.stringify(incompatible)}]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
});

test("user rule insertions and deletions survive unrelated source refresh, ambiguous gaps conflict",()=>{
  const ctx=vm.createContext({URL,URLSearchParams,TextEncoder,TextDecoder,structuredClone,atob});
  vm.runInContext(source.replace(/\}\)\(\);\s*$/,"globalThis.__graphTest=applyEffectiveGraphEdits;})();"),ctx);
  const a={rule_set:["apple-domains"],action:"route",outbound:"direct"},b={rule_set:["youtube-domains"],action:"route",outbound:"proxy"},c={rule_set:["ru-domains"],action:"route",outbound:"direct"};
  const user={domain:["user.example.org"],action:"reject"},fresh={domain:["fresh.example.org"],action:"route",outbound:"direct"};
  const old=[a,b,c],run=(desired,current)=>JSON.parse(JSON.stringify(ctx.__graphTest({route:{rules:current}},[{path:[{key:"route"},{key:"rules"}],expected:JSON.stringify(old),value:JSON.stringify(desired)}]).route.rules));
  assert.deepEqual(run([a,user,b,c],[a,b,c,fresh]),[a,user,b,c,fresh]);
  assert.deepEqual(run([a,c],[fresh,a,b,c]),[fresh,a,c]);
  assert.throws(()=>run([a,user,b,c],[a,fresh,b,c]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
  assert.throws(()=>run([a,c],[a,b,c,b]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
  assert.throws(()=>run([a,b,user,c],[a,b,{...c,outbound:"changed"}]),/CS2_EFFECTIVE_GRAPH_CONFLICT/);
});
