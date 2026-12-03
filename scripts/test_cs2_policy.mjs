import test from "node:test";
import {compilePolicyRules,buildDnsCascade,compileServicePolicies,compilePresetRules,resolvePresetOptions,resolveAddressGroups} from "../ConfigStudio2/policy-compiler.mjs";
const fixture=()=>({version:1,profile:{outbounds:[{tag:"direct"},{tag:"main"},{tag:"special"}],endpoints:[{tag:"corp"}],route:{rules:[{action:"hijack-dns",port:53},{action:"route",outbound:"corp",domain_suffix:["corp.test"]},{action:"route",outbound:"main",rule_set:["proxy"]}],rule_set:[{tag:"proxy"}],final:"main"},dns:{servers:[{tag:"primary"},{tag:"special-dns"}],rules:[{action:"route",server:"primary"}],final:"primary"}},baseRuleIds:{route:["system","corporate","general"],dns:["dns-default"]},lockedPrefix:{route:2,dns:0},policies:[]});
const policy=()=>({id:"policy-1",rules:[{id:"route-1",layer:"route",before:"general",rule:{domain_suffix:["example.test"],action:"route",outbound:"special"}},{id:"dns-1",layer:"dns",before:"dns-default",rule:{domain_suffix:["example.test"],action:"route",server:"special-dns"}}]});
function expectError(fn, code){try{fn();}catch(e){if(String(e.message).startsWith(code+":"))return;throw e;}throw Error("expected "+code);}
test("empty overlay is identical and does not alias source", ()=>{const i=fixture(),o=compilePolicyRules(i);if(JSON.stringify(o)!==JSON.stringify(i.profile)||o===i.profile)throw Error("identity");});
test("generic service route and DNS before stable anchors", ()=>{const i=fixture();i.policies=[policy()];const o=compilePolicyRules(i);if(o.route.rules[2].outbound!=="special"||o.dns.rules[0].server!=="special-dns"||i.profile.route.rules.length!==3||o.route.final!=="main")throw Error("order");});
test("disabled policy is preserved as input and not applied", ()=>{const i=fixture();i.policies=[{...policy(),enabled:false}];if(JSON.stringify(compilePolicyRules(i))!==JSON.stringify(i.profile))throw Error("disabled");});
test("missing anchor fails closed", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules[0].before="missing";expectError(()=>compilePolicyRules(i),"POLICY_ANCHOR_MISSING");});
test("protected corporate and system rules cannot be preceded", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules[0].before="corporate";expectError(()=>compilePolicyRules(i),"POLICY_SYSTEM_PRIORITY");});
test("missing outbound never falls back direct", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules[0].rule.outbound="deleted";expectError(()=>compilePolicyRules(i),"POLICY_TARGET_MISSING");});
test("missing DNS target fails closed", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules[1].rule.server="deleted";expectError(()=>compilePolicyRules(i),"POLICY_DNS_MISSING");});
test("duplicate ID rejected", ()=>{const i=fixture();i.policies=[policy(),policy()];expectError(()=>compilePolicyRules(i),"POLICY_ID");});
test("nested AND OR and missing rule set checked", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules[0].rule={type:"logical",mode:"and",rules:[{rule_set:["proxy"]},{type:"logical",mode:"or",rules:[{domain_suffix:["example.test"]},{port:443}]}],outbound:"special"};compilePolicyRules(i);i.policies[0].rules[0].rule.rules[0].rule_set=["deleted"];expectError(()=>compilePolicyRules(i),"POLICY_RULE_SET");});
test("unsupported action is explicit failure", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules[1].rule.action="evaluate";expectError(()=>compilePolicyRules(i),"POLICY_ACTION_UNSUPPORTED");});
test("same anchor preserves user order", ()=>{const i=fixture();i.policies=[policy()];i.policies[0].rules.push({id:"route-2",layer:"route",before:"general",rule:{action:"reject",domain_suffix:["ads.test"]}});const o=compilePolicyRules(i);if(o.route.rules[2].outbound!=="special"||o.route.rules[3].action!=="reject")throw Error("order");});

import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";
import {execFileSync} from "node:child_process";
const swift = fs.readFileSync(new URL("../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift",import.meta.url),"utf8");
const baseline=execFileSync("git",["show","161a0dfefcb0d4ca32b0c264d61eb62865c1a178:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift"],{encoding:"utf8"});
const start=baseline.indexOf("function addDnsCascade(");
const end=baseline.indexOf("\nfunction buildDnsConfiguration(",start);
assert.ok(start>=0 && end>start);
const legacy=vm.runInNewContext('const DNS_TIMEOUT="3s";'+baseline.slice(start,end)+';addDnsCascade');
for(const count of [2,3]) {
  test("DNS cascade "+count+" tiers preserves exact legacy semantics",()=>{
    const scope={domain_suffix:["example.test"],clash_mode:"G-Gemini"}, servers=["primary","backup","emergency"].slice(0,count);
    const expected=[];legacy(expected,scope,"example",...servers);
    assert.equal(JSON.stringify(buildDnsCascade(scope,"example",servers)),JSON.stringify(expected));
  });
}
test("generic DNS cascade uses existing servers and exact position",()=>{
  const i=fixture();
  i.policies=[{id:"service",rules:[{id:"cascade",kind:"dnsCascade",layer:"dns",before:"dns-default",scope:{domain_suffix:["service.test"]},servers:["special-dns","primary"]}]}];
  const out=compilePolicyRules(i);
  assert.equal(out.dns.rules.length,5);
  assert.equal(out.dns.rules[2].response_rcode,"NXDOMAIN");
  assert.equal(out.dns.rules[3].server,"primary");
  assert.equal(i.profile.dns.rules.length,1);
});
test("cascade cannot overwrite a previous evaluation tag",()=>{
  const i=fixture();i.profile.dns.rules[0].tag="dns-eval-cascade";
  i.policies=[{id:"service",rules:[{id:"cascade",kind:"dnsCascade",layer:"dns",before:"dns-default",scope:{domain_suffix:["service.test"]},servers:["special-dns","primary"]}]}];
  expectError(()=>compilePolicyRules(i),"POLICY_DNS_TAG_COLLISION");
});
test("cascade rejects missing server and duplicate server",()=>{
  const i=fixture();i.policies=[{id:"service",rules:[{id:"cascade",kind:"dnsCascade",layer:"dns",before:"dns-default",scope:{domain_suffix:["service.test"]},servers:["special-dns","unknown"]}]}];
  expectError(()=>compilePolicyRules(i),"POLICY_DNS_MISSING");
  assert.throws(()=>buildDnsCascade({domain:["service.test"]},"id",["primary","primary"]),/POLICY_DNS_CASCADE_SERVERS/);
});

test("WebKit compiler uses the exact portable DNS builder",()=>{
  const moduleSource=fs.readFileSync(new URL("../ConfigStudio2/policy-compiler.mjs",import.meta.url),"utf8");
  const start=moduleSource.indexOf("export function buildDnsCascade(");
  const end=moduleSource.indexOf("\n\nexport function compilePolicyRules",start);
  assert.ok(swift.includes(moduleSource.slice(start,end).replace(/^export /,"")));
  const expected=[];legacy(expected,{},"default", "primary","backup","emergency");
  assert.equal(JSON.stringify(buildDnsCascade({},"default",["primary","backup","emergency"])),JSON.stringify(expected));
});
test("user cascade cannot accidentally become global",()=>{
  const i=fixture();i.policies=[{id:"service",rules:[{id:"cascade",kind:"dnsCascade",layer:"dns",before:"dns-default",scope:{},servers:["primary","special-dns"]}]}];
  expectError(()=>compilePolicyRules(i),"POLICY_DNS_SCOPE");
});

test("portable service policy and WebKit compiler share identical source",()=>{
  const moduleSource=fs.readFileSync(new URL("../ConfigStudio2/policy-compiler.mjs",import.meta.url),"utf8");
  assert.ok(swift.includes(moduleSource.slice(moduleSource.indexOf("export function compilePolicyRules(")).replace(/^export /gm,"")));
});
const service=()=>({id:"youtube",title:"Video",enabled:true,conditionKind:"domain_suffix",values:["example.test"],outbound:"special",reject:false,dnsServers:["special-dns","primary"]});
test("service policy expands route and DNS while retaining fixed precedence",()=>{
  const i=fixture();const o=compileServicePolicies(i.profile,[service()],{route:2,dns:0});
  assert.deepEqual(o.route.rules[0],i.profile.route.rules[0]);
  assert.equal(o.route.rules[2].outbound,"special");
  assert.equal(o.dns.rules[2].response_rcode,"NXDOMAIN");
});
test("service policy rejects DNS on IP-only conditions",()=>{
  const i=fixture();assert.throws(()=>compileServicePolicies(i.profile,[{...service(),conditionKind:"ip_cidr",values:["192.0.2.1/32"]}],{route:2,dns:0}),/POLICY_DNS_SCOPE/);
});
test("removed target is explicit error, disabled service is no-op",()=>{
  const i=fixture();assert.throws(()=>compileServicePolicies(i.profile,[{...service(),outbound:"missing"}],{route:2,dns:0}),/POLICY_TARGET_MISSING/);
  assert.deepEqual(compileServicePolicies(i.profile,[{...service(),enabled:false,outbound:"missing"}],{route:2,dns:0}),i.profile);
});

test("generic preset compiler preserves order and expands DNS cascade",()=>{
 const i=fixture();const preset={id:"test-preset",routeRules:[{action:"route",outbound:"special",domain_suffix:["service.test"]}],dnsCascades:[{id:"test-cascade",scope:{domain_suffix:["service.test"]},servers:["primary","special-dns"]}]};
 const out=compilePresetRules(i.profile,preset,{route:2,dns:0});
 assert.equal(out.route.rules[2].outbound,"special");assert.equal(out.dns.rules[0].tag,"dns-eval-test-cascade");assert.equal(out.dns.rules[2].response_rcode,"NXDOMAIN");
});
test("preset selection migrates legacy options without changing unrelated integrations",()=>{
 const q={gmode:false,geminiDns:false,corp:true,corpDemo:true,tail:true,localdev:true};
 assert.equal(resolvePresetOptions(q,undefined),q);
 assert.deepEqual(resolvePresetOptions(q,[{id:"google-gemini",enabled:true,dnsEnabled:true}]),{...q,gmode:true,geminiDns:true});
 assert.deepEqual(resolvePresetOptions({...q,gmode:true,geminiDns:true},[{id:"google-gemini",enabled:false}]),q);
 assert.throws(()=>resolvePresetOptions(q,[{id:"unknown",enabled:true}]),/CS2_PRESET_SELECTION/);
});

const addressGroup=(id,conditions,logic="or")=>({id,title:id,logic,conditions});
test("named address group supports nested AND/OR and negation",()=>{
 const groups=[addressGroup("one",[{kind:"domain_suffix",values:["example.test"]}]),addressGroup("two",[{kind:"group",groupId:"one"},{kind:"domain",values:["login.example.test"],negated:true}],"and")];
 const g=resolveAddressGroups(groups).get("two");
 assert.deepEqual(g.scope,{type:"logical",mode:"and",rules:[{domain_suffix:["example.test"]},{domain:["login.example.test"],invert:true}]});
 assert.equal(g.dnsCompatible,true);
});
test("route-only address group is rejected for DNS policy",()=>{
 const groups=[addressGroup("ip",[{kind:"ip_cidr",values:["192.0.2.1/32"]}])];
 const i=fixture();assert.throws(()=>compileServicePolicies(i.profile,[{...service(),addressGroupId:"ip"}],{route:2,dns:0},groups),/POLICY_DNS_SCOPE/);
});
test("named groups cannot reference themselves or missing groups",()=>{
 assert.throws(()=>resolveAddressGroups([addressGroup("x",[{kind:"group",groupId:"x"}])]),/CS2_ADDRESS_GROUP_CYCLE/);
 assert.throws(()=>resolveAddressGroups([addressGroup("x",[{kind:"group",groupId:"missing"}])]),/CS2_ADDRESS_GROUP_MISSING/);
});
test("logical DNS cascade only responds to its evaluated tagged answer",()=>{
 const groups=[addressGroup("named",[{kind:"domain_suffix",values:["example.test"]},{kind:"domain",values:["login.example.test"],negated:true}],"and")];
 const i=fixture(),out=compileServicePolicies(i.profile,[{...service(),addressGroupId:"named",mode:"G-Gemini"}],{route:2,dns:0},groups);
 assert.equal(out.route.rules[2].type,"logical");assert.equal(out.dns.rules[0].type,"logical");
 assert.deepEqual(out.dns.rules[1],{match_response:"dns-eval-dns-youtube",response_rcode:"NOERROR",action:"respond"});
 assert.equal(out.dns.rules[3].type,"logical");
});
