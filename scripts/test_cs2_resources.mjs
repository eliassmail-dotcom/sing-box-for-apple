import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import {compileResources,validateResourceDependencies,resolveServiceDnsSchemes} from "../ConfigStudio2/resource-compiler.mjs";
const profile=()=>({outbounds:[{type:"direct",tag:"direct"},{type:"selector",tag:"main",outbounds:["direct"]}],dns:{servers:[{type:"udp",tag:"boot",server:"1.1.1.1"}],rules:[],final:"boot"},route:{rules:[],rule_set:[],final:"main"}});
const resources=(servers=[],schemes=[],sets=[])=>({version:1,dnsServers:servers,dnsSchemes:schemes,ruleSets:sets});
const server=(id,props)=>({id,title:id,...props});
test("DoH and DNS group with reusable scheme preserve base server",()=>{
 const p=profile(),r=resources([server("d",{type:"https",server:"dns.example.test",resolver:"boot",detour:"main"}),server("g",{type:"group",mode:"fastest",members:["boot","cs2-dns-d"]})],[{id:"scheme",title:"scheme",servers:["cs2-dns-g","boot"]}]);
 const out=compileResources(p,r);assert.equal(out.profile.dns.servers[1].tls.enabled,true);assert.equal(out.profile.dns.servers[2].win_ttl,"300s");assert.deepEqual(out.schemes.get("scheme"),["cs2-dns-g","boot"]);validateResourceDependencies(out.profile,r);assert.equal(p.dns.servers.length,1);
});
test("DNS group cycle and cross-layer DNS cycle are rejected",()=>{
 const p=profile(),r=resources([server("g",{type:"group",mode:"stable",members:["cs2-dns-g"]})]);
 assert.throws(()=>validateResourceDependencies(compileResources(p,r).profile,r),/CS2_DEPENDENCY_CYCLE/);
 const s=resources([server("g",{type:"https",server:"1.1.1.1",detour:"main"})]);
 p.outbounds[1].domain_resolver={server:"cs2-dns-g"};
 assert.throws(()=>validateResourceDependencies(compileResources(p,s).profile,s),/CS2_DEPENDENCY_CYCLE/);
});
test("DNS hostname requires resolver; deleted detour fails",()=>{
 const r=resources([server("d",{type:"https",server:"dns.example.test"})]);
 assert.throws(()=>compileResources(profile(),r),/CS2_DNS_BOOTSTRAP_REQUIRED/);
 const s=resources([server("d",{type:"https",server:"1.1.1.1",detour:"missing"})]);
 assert.throws(()=>validateResourceDependencies(compileResources(profile(),s).profile,s),/CS2_DEPENDENCY_MISSING/);
});
test("remote rule-set is independent and uses safe known HTTP client",()=>{
 const r=resources([],[],[{id:"s",title:"list",format:"binary",url:"https://example.test/rules.srs"}]);
 const o=compileResources(profile(),r).profile;assert.equal(o.route.rule_set[0].tag,"cs2-rules-s");assert.equal(o.route.rule_set[0].http_client,"rules-direct");
});
test("DNS scheme selection maps to tiers without modifying policy",()=>{
 const services=[{id:"a",enabled:true,dnsSchemeId:"x",dnsServers:[]}];
 assert.deepEqual(resolveServiceDnsSchemes(services,new Map([["x",["a","b"]]]))[0].dnsServers,["a","b"]);
 assert.deepEqual(services[0].dnsServers,[]);
 assert.throws(()=>resolveServiceDnsSchemes(services,new Map()),/CS2_DNS_SCHEME_MISSING/);
});
test("embedded resource compiler exactly matches common source",()=>{
 const swift=fs.readFileSync(new URL("../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift",import.meta.url),"utf8");
 const common=fs.readFileSync(new URL("../ConfigStudio2/resource-compiler.mjs",import.meta.url),"utf8").replace(/^export /gm,"");
 assert.ok(swift.includes(common));
});
