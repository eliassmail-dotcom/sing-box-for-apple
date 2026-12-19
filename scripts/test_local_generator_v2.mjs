// Offline parity of the pinned alpha.66 compiler and the WebKit bridge.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { isIP } from 'node:net';

const swift = fs.readFileSync(new URL('../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift', import.meta.url), 'utf8');
const script = swift.split('###"""')[1].split('"""###')[0];
const baselineSwift = execFileSync('git',['show','80c14f32f006762d46794bcc583fc4cd798f8d76:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift'],{encoding:'utf8'});
const baselineScript = baselineSwift.split('###"""')[1].split('"""###')[0];
const pure = baselineScript.slice(baselineScript.indexOf('const VERSION ='), baselineScript.indexOf('function optionsFor(query)')).trimEnd();
assert.equal(createHash('sha256').update(pure).digest('hex'), 'df75f657a2c70c1a2834f0cac080c28b81e31f96b98f9a8381a94dd94d8ba21e');
// Exact canonical alpha.61 -> alpha.66 delta (no local policy code in the reference).
const canonicalPatches = [
  ["const fallbackTag = /^(?:fb(?:[-_ ]?\\d*)|fallback(?:[-_ ]?\\d+)?)(?:\\s+#\\d+)?$/i;","const fallbackTag = /^(?:fb(?:[-_ ]*\\d*)|fallback(?:[-_ ]*\\d+)?)(?:\\s+#\\d+)?$/i;",1], // B101 compound alias recognition
  ["{ protocol: 'dns', action: 'hijack-dns' }","{ type: 'logical', mode: 'or', rules: [{ protocol: 'dns' }, { port: 53 }], action: 'hijack-dns' }",1],
  [
    "const VERSION = '2.0.0-alpha.61';",
    "const VERSION = '2.0.0-alpha.66';",
    1
  ],
  [
    "function tailscaleEndpoint() {",
    "function tailscaleEndpoint(tailVpn = false) {",
    1
  ],
  [
    "    tag: 'tailscale',\n    state_directory: 'tailscale',",
    "    tag: 'tailscale',\n    state_directory: 'tailscale',\n    ...(tailVpn ? { detour: 'Стратегия' } : {}),",
    1
  ],
  [
    "  const tailEnabled = options.tail === true;\n  const localdevEnabled",
    "  const tailEnabled = options.tail === true;\n  const tailVpn = options.tailVpn === true;\n  if (tailVpn && !tailEnabled) throw new Error('TAIL_VPN_REQUIRES_TAIL');\n  const localdevEnabled",
    1
  ],
  [
    "[tailscaleEndpoint()]",
    "[tailscaleEndpoint(options.tailVpn === true)]",
    2
  ],
  [
    "windows, tail: tailEnabled, localdev: localdevEnabled,",
    "windows, tail: tailEnabled, tailVpn, localdev: localdevEnabled,",
    1
  ],
  ["options.directFrag || options.sniffGuard || node.tls.record_fragment","options.directFrag || node.tls.record_fragment",1],
  ["mode: 'failover'","mode: 'fastest'",5],
  ["mode:'failover',url:","mode:'fastest',tolerance:false,url:",1],
  ["const toleranceOption = tolerance === undefined ? {} : { tolerance };","const toleranceOption = { tolerance: false };",2],
  [".mode !== 'failover'",".mode !== 'fastest'",5],
  ["options.tolerance === undefined\n      ? Object.hasOwn(item, 'tolerance')\n      : item.tolerance !== options.tolerance","item.tolerance !== false",2],
  ["// One logical outbound using the existing LX failover mode.","// One logical outbound using LX.40 fastest with explicit hold.",1],
  ["\n\n// V2-19: independent post-Gemini validation.","\n\n\n// V2-19: independent post-Gemini validation.",1],
  // GEN-002 (Issue #30, item 3): compiler drops same-outbound exact-domain
  // duplicates; identical code lives in the WebKit bundle and canonical source.
  [
    "  console.warn('PROVIDER_FALLBACK_AUDIT',JSON.stringify({grouped}));\n}\n\nfunction buildProfile(subscription, env = process.env, options = {}) {",
    "  console.warn('PROVIDER_FALLBACK_AUDIT',JSON.stringify({grouped}));\n}\n\n// GEN-002 (Issue #30, item 3): drop exact-domain entries that an earlier\n// unconditional domain-family route rule already matches with the SAME\n// outbound. sing-box evaluates route rules first-match, and inside one rule\n// the domain-family fields are OR-combined, so such entries are\n// behavior-neutral duplicates. Entries shadowed by a DIFFERENT outbound are\n// kept: they document intentional precedence (Search/Gmail/OAuth before the\n// broad Google route). Rules are never created or reordered; a rule left\n// without any domain-family matcher is removed entirely. Mode-scoped\n// (clash_mode) and non-pure rules are never touched.\nfunction dedupeRouteExactDomains(profile) {\n  const rules = profile.route.rules;\n  const allowedKeys = new Set(['action', 'outbound', 'domain', 'domain_suffix', 'domain_keyword', 'domain_regex']);\n  const isPureDomainRule = (rule) => rule.action === 'route' && rule.clash_mode === undefined &&\n    rule.invert === undefined &&\n    Object.keys(rule).every((key) => allowedKeys.has(key)) &&\n    Boolean(rule.domain || rule.domain_suffix || rule.domain_keyword || rule.domain_regex);\n  const covers = [];\n  let dropped = 0;\n  const provenance = [];\n  for (let index = 0; index < rules.length; index++) {\n    const rule = rules[index];\n    if (!isPureDomainRule(rule)) continue;\n    if (Array.isArray(rule.domain) && rule.domain.length) {\n      const kept = [];\n      for (const domain of rule.domain) {\n        const cover = covers.find((entry) => entry.exact.has(domain) ||\n          entry.suffixes.some((suffix) => domain === suffix || domain.endsWith('.' + suffix)));\n        if (cover && cover.outbound === rule.outbound) {\n          dropped++;\n          provenance.push({ domain, outbound: rule.outbound });\n        } else {\n          kept.push(domain);\n        }\n      }\n      if (kept.length !== rule.domain.length) {\n        if (kept.length) {\n          rule.domain = kept;\n        } else if (rule.domain_suffix || rule.domain_keyword || rule.domain_regex) {\n          delete rule.domain;\n        } else {\n          rules.splice(index, 1);\n          index--;\n          continue;\n        }\n      }\n    }\n    covers.push({ exact: new Set(rule.domain || []), suffixes: rule.domain_suffix || [], outbound: rule.outbound });\n  }\n  if (dropped) console.warn('ROUTE_DEDUPE_SOURCE_AUDIT', JSON.stringify({ dropped, provenance }));\n}\n\nfunction buildProfile(subscription, env = process.env, options = {}) {",
    1
  ],
  [
    "  if (providerPairs) groupProviderFallbacks(profile,providerPairs,acceptedSourceTags,chainSourceByTag,interrupt);\n  if (profile.outbounds.some((node) => ['selector', 'urltest'].includes(node.type) &&\n      node.interrupt_exist_connections !== interrupt)) {\n    throw new Error('INTERRUPT_POLICY_MISMATCH');\n  }\n  return profile;\n}",
    "  if (providerPairs) groupProviderFallbacks(profile,providerPairs,acceptedSourceTags,chainSourceByTag,interrupt);\n  if (profile.outbounds.some((node) => ['selector', 'urltest'].includes(node.type) &&\n      node.interrupt_exist_connections !== interrupt)) {\n    throw new Error('INTERRUPT_POLICY_MISMATCH');\n  }\n  // GEN-002 (#30 item 3): run after every extension so the whole emitted\n  // rule list is deduplicated deterministically. Output-only pass.\n  dedupeRouteExactDomains(profile);\n  return profile;\n}",
    1
  ]
];
let currentPure = pure;
for (const [before, after, count] of canonicalPatches) {
  assert.equal(currentPure.split(before).length, count + 1);
  currentPure = currentPure.split(before).join(after);
}
if (process.argv[2]) {
  const cloud = fs.readFileSync(process.argv[2], 'utf8');
  const expected = cloud.slice(cloud.indexOf('const VERSION ='), cloud.indexOf('function archiveSource(')) +
    cloud.slice(cloud.indexOf('function parseNameParts('), cloud.indexOf('function safeSubscriptionHeader('));
  assert.equal(currentPure, expected.trimEnd(), 'pinned cloud source drift');
}
const silent = { warn(){}, info(){}, error(){} };
const common = { URL, URLSearchParams, TextEncoder, TextDecoder, structuredClone, atob, console: silent };
const browser = vm.createContext({...common});
vm.runInContext(script.replace(/\}\)\(\);\s*$/, 'globalThis.__localTest={sha256,isIP};})();'), browser);
const ref = vm.createContext({...common, Buffer, createHash, isIP, process:{env:{}}});
vm.runInContext(currentPure + '\nglobalThis.__reference = { buildProfile };', ref);
const run = (raw, env, query, policy={}, mode='generate') => JSON.parse(browser.__localYcGenerator(JSON.stringify({ raw, env, query, policy, mode })));
const preview = (raw, env, query, policy={}) => run(raw,env,query,policy,'preview');
for(const value of ['', 'abc', 'Россия 🇷🇺', 'a'.repeat(100000)]) {
  assert.equal(browser.__localTest.sha256(value), createHash('sha256').update(value).digest('hex'));
}
for(const value of ['8.8.8.8','127.000.0.1','256.1.1.1','::','::1','::ffff:192.0.2.1','2001:4860:4860::8888','1:2:3:4:5:6:7:8','1::2::3',':::','fe80::1%eth0.1','fe80::1%foo_bar','fe80::1%foo~bar','example.net','0.0.0.0']) {
  assert.equal(browser.__localTest.isIP(value), isIP(value), value);
}
const uuid = '11111111-1111-4111-8111-111111111111';
const node = (tag, server) => ({type:'vless',tag,server,server_port:443,uuid,tls:{enabled:true,server_name:server}});
const env={EXCLUDED_NODE_NAME_PARTS:'Россия',WHITELIST_NODE_NAME_PARTS:'белый',RUSSIA_CHAIN_NODE_NAME_PARTS:'Россия',GEMINI_NODES:'Gemini',CORP_DNS_DYNAMIC:'true'};
const nodes=[node('Gemini Base','base.example.net'),node('Gemini second','second.example.net'),node('Белый список exit','white.example.net'),node('Россия transport','ru.example.net'),node('Россия transport 2','ru2.example.net'),node('Великобритания','en-n1.gsupport.support'),{...node('XHTTP','xhttp.example.net'),transport:{type:'xhttp',mode:'auto',path:'/ci',xmux:{max_connections:'3-3'}}},node('IPv4','8.8.8.8'),node('IPv6','2001:4860:4860::8888')];
const flags = {white:'white',ruchain:'ruchain',corp:'corp',corp_demo:'corpDemo',diag_log:'diagLog',diag_uk_ips:'diagUkIps',ip_race:'ipRace',direct_frag:'directFrag',hybrid_check:'hybridCheck',sniff_guard:'sniffGuard',dedup:'dedup',fallback:'fallback',no_xhttp:'noXhttp',gmode:'gmode',gemini_dns:'geminiDns',int:'interrupt',tail:'tail',localdev:'localdev'};
const options = query => ({
  ...Object.fromEntries(Object.entries(flags).map(([q,k])=>[k,q==='white'?query.white!=='false':query[q]==='true'])),
  tailVpn:query.tail_vpn==='true',platform:query.platform,diagTimeout:query.diag_timeout==='6'?6:2,tolerance:query.tol===undefined?undefined:Number(query.tol),
  finalMask:query.finalmask==='true',finalMaskExtended:query.finalmask==='extended',torrentDirect:query.torrent==='direct',
});
let count=0;
function parity(raw, e, query) {
  const result = run(raw,e,query);
  assert.equal(result.ok,true,JSON.stringify({query,error:result.error}));
  assert.equal(result.json,JSON.stringify(ref.__reference.buildProfile(raw,e,options(query)),null,2)+'\n', JSON.stringify(query));
  for(const group of JSON.parse(result.json).outbounds.filter(n=>n.type==='urltest')) {
    assert.equal(group.mode,'fastest',group.tag); assert.equal(group.tolerance,false,group.tag);
  }
  count++;
}
const cases=[{}, {white:'false'},...Object.keys(flags).filter(k=>!['white','gemini_dns'].includes(k)).map(k=>({[k]:'true'})),{gmode:'true',gemini_dns:'true'},{finalmask:'true'},{finalmask:'extended'},{torrent:'direct'},{tol:'300'},{diag_timeout:'6'},{platform:'windows'},{gmode:'true',ruchain:'true',corp:'true',corp_demo:'true',tail:'true',localdev:'true',ip_race:'true',sniff_guard:'true',int:'true',tol:'175'},{gmode:'true',ruchain:'true',corp:'true',corp_demo:'true',tail:'true',platform:'windows'}];
for(const q of cases) parity(JSON.stringify(nodes),env,q);
for(const query of [{},{corp:'true'},{corp_demo:'true'},{corp:'true',tail:'true',localdev:'true'},{corp:'true',tail:'true',platform:'windows'},{tail:'true',tail_vpn:'true'}]) {
  const graph=JSON.parse(run(JSON.stringify(nodes),env,query).json);
  const i=query.localdev==='true'?2:1;
  assert.deepEqual(graph.route.rules[i],{ type: 'logical', mode: 'or', rules: [{ protocol: 'dns' }, { port: 53 }], action: 'hijack-dns' });
  assert.deepEqual(graph.route.rules[i-1],{action:'sniff'});
  if(query.localdev==='true')assert.deepEqual(graph.route.rules[0],{ip_cidr:['10.7.0.1/32'],action:'reject'});
}

for(const q of [{tail:'true',tail_vpn:'false'},{tail:'true',tail_vpn:'true'},{tail:'true',tail_vpn:'true',corp:'true',corp_demo:'true',ruchain:'true',gmode:'true'},{tail:'true',tail_vpn:'true',platform:'windows'}]) parity(JSON.stringify(nodes),env,q);
const directTail=JSON.parse(run(JSON.stringify(nodes),env,{tail:'true'}).json);
const vpnTail=JSON.parse(run(JSON.stringify(nodes),env,{tail:'true',tail_vpn:'true'}).json);
assert.equal(vpnTail.endpoints[0].detour,'Стратегия');
assert.equal(directTail.endpoints[0].detour,undefined);
delete vpnTail.endpoints[0].detour;
assert.deepEqual(vpnTail,directTail);
const links = nodes.slice(0,5).map(n=>'vless://'+uuid+'@'+n.server+':443?security=tls&sni='+n.server+'#'+encodeURIComponent(n.tag)).join('\n');
for(const raw of [links,Buffer.from(links).toString('base64'),Buffer.from(links).toString('base64url')]) {
  parity(raw,env,{});
  parity(raw,env,{gmode:'true',ruchain:'true'});
}
const xray=(tag,host,streamSettings)=>({remarks:tag,outbounds:[{protocol:'vless',tag:'proxy',settings:{vnext:[{address:host,port:443,users:[{id:uuid}]}]},streamSettings}]});
const docs=[
  xray('Gemini TLS Extended','tls.example.net',{network:'tcp',security:'tls',tlsSettings:{serverName:'tls.example.net'},finalmask:{tcp:[{type:'fragment',settings:{packets:'tlshello',lengths:[32,'64-96'],delays:[0,1],maxSplit:8}}]}}),
  xray('Raw Extended','raw.example.net',{network:'tcp',security:'none',finalmask:{tcp:[{type:'fragment',settings:{packets:'1-2',length:'32-64',delay:0}}]}}),
  xray('H3 Extended','h3.example.net',{network:'xhttp',security:'tls',tlsSettings:{serverName:'h3.example.net',alpn:['h3']},xhttpSettings:{path:'/test',mode:'stream-one'},finalmask:{udp:[{type:'salamander',settings:{password:'synthetic-test-key'}}],quicParams:{congestion:'bbr',bbrProfile:'conservative',disableGSO:true}}}),
  xray('Plain Node','plain.example.net',{network:'tcp',security:'tls',tlsSettings:{serverName:'plain.example.net'}}),
  xray('Россия','ru.example.net',{network:'tcp',security:'tls',tlsSettings:{serverName:'ru.example.net'}}),
];
const primary=structuredClone(docs[0].outbounds[0]);primary.settings.vnext[0].address='primary.example.net';primary.streamSettings.tlsSettings.serverName='primary.example.net';
const backup=structuredClone(primary);backup.tag='fb_';backup.settings.vnext[0].address='backup.example.net';delete backup.streamSettings.finalmask;
docs.push({remarks:'Country',outbounds:[primary,backup,{protocol:'freedom',tag:'direct'}],routing:{balancers:[{tag:'main_balancer',selector:['proxy'],fallbackTag:'fb_',strategy:{type:'leastLoad',settings:{maxRTT:'2s',expected:1,baselines:['1s']}}}],rules:[{type:'field',network:'tcp,udp',balancerTag:'main_balancer'}]}});
for(const q of [{},{dedup:'true'},{finalmask:'extended'},{finalmask:'extended',sniff_guard:'true'},{finalmask:'extended',sniff_guard:'true',ip_race:'true'},{fallback:'true',dedup:'true',finalmask:'extended',gmode:'true',ruchain:'true',ip_race:'true',int:'true'}]) parity(JSON.stringify(docs),env,q);
const rejected=[{lx40:'yes'},{lx40:'true'},{lx40:'false'},{tail_vpn:'true'},{tail:'true',tail_vpn:'yes'},{localdev:'true',platform:'windows'},{gemini_dns:'true'},{tol:'0'},{finalmask:'x'},{white:'1'},{unknown:'true'},{core:'upstream'}];
for(const q of rejected) assert.equal(run(JSON.stringify(nodes),env,q).ok,false);
assert.equal(run('not a subscription',env,{}).ok,false);
console.log('LOCAL_GENERATOR_PARITY_OK',count,'INVALID_REJECTED',rejected.length+1,'SHA256_AND_IP_OK');


const raw=JSON.stringify(nodes);
const q={gmode:'true',ruchain:'true',fallback:'true',corp:'true',corp_demo:'true',tail:'true',localdev:'true'};
const base=preview(raw,env,q);
assert.equal(base.ok,true);
assert.equal(base.catalog.length,nodes.length);
assert.ok(base.catalog.every(row=>!JSON.stringify(row).includes(uuid)));
const excluded=base.catalog.find(row=>row.name==='Gemini Base');
const ru=base.catalog.find(row=>row.server==='ru.example.net');
const white=base.catalog.find(row=>row.server==='white.example.net');
const other=base.catalog.find(row=>row.server==='second.example.net');
const policy={overrides:{[excluded.id]:{enabled:false},[ru.id]:{enabled:false},[white.id]:{white:false,gemini:true}}};
const filtered=preview(raw,env,q,policy);
assert.equal(filtered.ok,true);
assert.equal(filtered.catalog.find(r=>r.id===excluded.id).available,false);
assert.equal(filtered.catalog.find(r=>r.id===ru.id).available,false);
const generated=run(raw,env,q,policy);
assert.equal(generated.ok,true,generated.error);
const profile=JSON.parse(generated.json);
assert.ok(!profile.outbounds.some(n=>n.server==='base.example.net'||n.server==='ru.example.net'));
assert.ok(profile.outbounds.find(n=>n.tag==='Авто · Базовая').outbounds.includes(white.name));
assert.ok(profile.outbounds.find(n=>n.tag==='Gemini').outbounds.includes(white.name));
const tags=new Set([...profile.outbounds,...(profile.endpoints||[])].map(n=>n.tag));
const dnsTags=new Set(profile.dns.servers.map(n=>n.tag));
for(const n of profile.outbounds){
  if(n.outbounds)assert.ok(n.outbounds.every(t=>tags.has(t)),n.tag);
  if(n.detour)assert.ok(tags.has(n.detour),n.tag);
  if(n.domain_resolver)assert.ok(dnsTags.has(n.domain_resolver.server),n.tag);
}
for(const d of profile.dns.servers){if(d.detour)assert.ok(tags.has(d.detour),d.tag);if(d.servers)assert.ok(d.servers.every(t=>dnsTags.has(t)),d.tag);}
const independent=run(raw,env,{gmode:'true'},{overrides:{[ru.id]:{enabled:false}}});
assert.equal(independent.ok,true,independent.error);assert.ok(!JSON.parse(independent.json).outbounds.some(n=>n.server==='ru.example.net'));
const custom={criteria:{gemini:[{match:'exact',value:'IPv4'}]},filters:[{field:'port',action:'include',match:'range',value:'440-450'}]};
assert.equal(preview(raw,env,q,custom).catalog.find(r=>r.name==='IPv4').gemini,true);
assert.equal(run(raw,env,q,custom).ok,true);
for(const invalid of [{filters:[{field:'name',action:'include',match:'regex',value:'['}]},{filters:[{field:'port',action:'include',match:'range',value:'900-100'}]}]){
  assert.equal(preview(raw,env,q,invalid).ok,false);assert.equal(run(raw,env,q,invalid).ok,false);
}
const renamed=nodes.map(n=>n.tag===excluded.name?{...n,tag:'Renamed node'}:n).reverse();
assert.equal(preview(JSON.stringify(renamed),env,{finalmask:'extended'}).catalog.find(r=>r.server===excluded.server).id,excluded.id);
const duplicates=preview(JSON.stringify([...nodes,nodes[0]]),env,q);
assert.equal(duplicates.catalog.length,nodes.length+1);
assert.equal(new Set(duplicates.catalog.map(r=>r.id)).size,duplicates.catalog.length);
const explicit=preview(JSON.stringify(docs),env,{fallback:'true',finalmask:'extended'});
assert.ok(explicit.catalog.some(r=>r.fallbackRole==='primary'));
assert.ok(explicit.catalog.some(r=>r.fallbackRole==='backup'));
// B87 catalog projection and B101 executable fallback naming. An explicitly
// routed third spare remains represented without changing technical leaves.
const b87 = structuredClone(docs);
const family = b87.at(-1);
family.remarks='Named Fallback';
family.outbounds[1].tag='fb_-2';
family.routing.balancers[0].fallbackTag='fb_-2';
const extra = structuredClone(family.outbounds[1]);
extra.tag='fb_-3';extra.settings.vnext[0].address='backup3.example.net';
family.outbounds.splice(2,0,extra);
family.routing.balancers.push({...structuredClone(family.routing.balancers[0]),tag:'second_balancer',fallbackTag:'fb_-3'});
family.routing.rules.push({type:'field',network:'tcp',balancerTag:'second_balancer'});
const b87raw=JSON.stringify(b87), b87q={fallback:'true',finalmask:'extended'};
const b87old=vm.createContext({...common});
const b87oldSwift=execFileSync('git',['show','db949ec90ee5cbd30fbfa6333b7de9e71a0de2df:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift'],{encoding:'utf8'});
vm.runInContext(b87oldSwift.split('###"""')[1].split('"""###')[0],b87old);
const before87=JSON.parse(b87old.__localYcGenerator(JSON.stringify({raw:b87raw,env,query:b87q,policy:{},mode:'generate'})));
// GEN-002 (#30 item 3): the compiler now drops same-outbound exact-domain
// duplicates from pure domain-family route rules. Historical baselines
// predate the change, so the identical deterministic pass is applied to the
// expected graph before comparison (same semantics as dedupeRouteExactDomains
// in the bundle: first-match + OR-within-domain-family).
function dedupeHistoricalRoute(graph) {
  const allowedKeys = new Set(['action','outbound','domain','domain_suffix','domain_keyword','domain_regex']);
  const covers = [];
  for (let index = 0; index < graph.route.rules.length; index++) {
    const rule = graph.route.rules[index];
    if (rule.action !== 'route' || rule.clash_mode !== undefined || rule.invert !== undefined ||
        !Object.keys(rule).every((key) => allowedKeys.has(key)) ||
        !(rule.domain || rule.domain_suffix || rule.domain_keyword || rule.domain_regex)) continue;
    if (Array.isArray(rule.domain) && rule.domain.length) {
      const kept = rule.domain.filter((domain) => !covers.some((entry) => entry.outbound === rule.outbound &&
        (entry.exact.includes(domain) || entry.suffixes.some((suffix) => domain === suffix || domain.endsWith('.' + suffix)))));
      if (kept.length !== rule.domain.length) {
        if (kept.length) rule.domain = kept;
        else if (rule.domain_suffix || rule.domain_keyword || rule.domain_regex) delete rule.domain;
        else { graph.route.rules.splice(index, 1); index--; continue; }
      }
    }
    covers.push({ exact: rule.domain || [], suffixes: rule.domain_suffix || [], outbound: rule.outbound });
  }
}
function dns66ExpectedJSON(json) {
  const graph=JSON.parse(json);
  const idx=graph.route.rules.findIndex(r=>r.action==='hijack-dns');
  assert.ok(idx>=0);
  assert.deepEqual(graph.route.rules[idx],{protocol:'dns',action:'hijack-dns'});
  graph.route.rules[idx]={type:'logical',mode:'or',rules:[{protocol:'dns'},{port:53}],action:'hijack-dns'};
  dedupeHistoricalRoute(graph);
  return JSON.stringify(graph,null,2)+'\n';
}
const after87=run(b87raw,env,b87q);
assert.equal(before87.ok,true,before87.error);
assert.equal(after87.ok,true,after87.error);
// B101 explicitly repairs runtime names as well as catalog presentation.
const old87Graph=JSON.parse(dns66ExpectedJSON(before87.json)),new87Graph=JSON.parse(after87.json);
const withoutTag=n=>{const {tag,...rest}=n;return JSON.stringify(rest);};
const old87Leaves=old87Graph.outbounds.filter(n=>n.type==='vless'),new87Leaves=new87Graph.outbounds.filter(n=>n.type==='vless');
assert.deepEqual(old87Leaves.map(withoutTag).sort(),new87Leaves.map(withoutTag).sort(),'B101 must not change technical leaf parameters');
assert.deepEqual(new87Graph.route,old87Graph.route);
assert.deepEqual(new87Graph.dns,old87Graph.dns);
const aliases=new Map(old87Leaves.map(n=>[n.tag,new87Leaves.find(m=>withoutTag(m)===withoutTag(n))?.tag]));
for(const group of old87Graph.outbounds.filter(n=>Array.isArray(n.outbounds))){
  const newer=new87Graph.outbounds.find(n=>n.tag===group.tag);
  assert.ok(newer,group.tag);
  assert.deepEqual(newer.outbounds.slice().sort(),group.outbounds.map(t=>aliases.get(t)||t).sort(),group.tag);
}
assert.ok(!new87Leaves.some(n=>/^fb[_ -]*\d/i.test(n.tag)),'compound fallback must not leak into runtime tags');
assert.equal(new87Leaves.filter(n=>n.tag.startsWith('Named Fallback')).length,3);
const projected=preview(b87raw,env,b87q).catalog.filter(r=>r.providerProfileName==='Named Fallback');
assert.equal(projected.length,3);
assert.equal(new Set(projected.map(r=>r.logicalIdentity)).size,1);
assert.ok(projected.every(r=>r.logicalName==='Named Fallback'&&r.logicalRelation==='provider'));
const spares=projected.filter(r=>r.catalogFallbackRole==='backup');
assert.equal(spares.length,2);
assert.ok(spares.every(r=>r.connectionName==='Named Fallback'&&!/^fb/i.test(r.displayName)));
assert.deepEqual(projected.map(r=>r.id).sort(),JSON.parse(b87old.__localYcGenerator(JSON.stringify({raw:b87raw,env,query:b87q,policy:{},mode:'preview'}))).catalog.filter(r=>r.providerProfileName==='Named Fallback').map(r=>r.id).sort());
const ambiguous = [node('Name One','ambiguous.example.net'),node('Name Two','ambiguous.example.net'),{...node('fb_-2','ambiguous.example.net'),server_port:444}];
const unresolved=preview(JSON.stringify(ambiguous),env,{}).catalog.find(r=>r.sourceIdentifier==='fb_-2');
assert.ok(unresolved);
assert.match(unresolved.connectionName,/^Резервный · /);
assert.notEqual(unresolved.logicalIdentity,preview(JSON.stringify(ambiguous),env,{}).catalog.find(r=>r.sourceIdentifier==='Name One').logicalIdentity);
console.log('B101_FALLBACK_NAMES_OK: exact provider references, immutable identities and technical leaves, no ambiguous guesses');
// B88: rules are extra source-pool admission, not a way to bypass
// classification, a source veto or generator feature flags. With no
// extra conditions the executable output is exactly the B87 graph.
const b88raw=JSON.stringify(nodes), b88q={white:'true',ruchain:'true',gmode:'true'};
const b88old=vm.createContext({...common});
const b88oldSwift=execFileSync('git',['show','9fed59bc92b2b9627d8460da9a7afb1b1710f392:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift'],{encoding:'utf8'});
vm.runInContext(b88oldSwift.split('###"""')[1].split('"""###')[0],b88old);
const old88=JSON.parse(b88old.__localYcGenerator(JSON.stringify({raw:b88raw,env,query:b88q,policy:{},mode:'generate'})));
const new88=run(b88raw,env,b88q);
assert.equal(new88.ok,true,new88.error);
assert.equal(new88.json,dns66ExpectedJSON(old88.json));
const blankRules={criteria:{base:[],technical:[],'pool:base':[],'pool:white':[],'pool:russia':[],'pool:gemini':[]}};
assert.equal(run(b88raw,env,b88q,blankRules).json,dns66ExpectedJSON(old88.json));
const rule88=(value,action='exclude',field='server')=>({field,action,match:'exact',value});
const pool88=(result,tag)=>JSON.parse(result.json).outbounds.find(x=>x.tag===tag)?.outbounds||[];
const row88=(result,host)=>result.catalog.find(r=>r.server===host);
const excluded88=run(b88raw,env,b88q,{criteria:{'pool:base':[rule88('second.example.net')]}});
assert.equal(excluded88.ok,true,excluded88.error);
assert.equal(row88(excluded88,'second.example.net').catalogBase,true);
assert.equal(row88(excluded88,'second.example.net').included,false);
assert.ok(!pool88(excluded88,'Стратегия').includes(row88(excluded88,'second.example.net').name));
assert.ok(!pool88(excluded88,'Авто · Базовая').includes(row88(excluded88,'second.example.net').name));
const base88=run(b88raw,env,b88q,{criteria:{base:[rule88('second.example.net')]}});
assert.equal(base88.ok,true,base88.error);
assert.equal(row88(base88,'second.example.net').catalogBase,false);
assert.equal(row88(base88,'second.example.net').included,false);
const white88=run(b88raw,env,b88q,{criteria:{'pool:white':[rule88('white.example.net')]}});
assert.equal(white88.ok,true,white88.error);
assert.equal(row88(white88,'white.example.net').white,true);
assert.equal(row88(white88,'white.example.net').included,false);
assert.deepEqual(pool88(white88,'Авто · Белые'),[]);
const russia88=run(b88raw,env,b88q,{criteria:{'pool:russia':[rule88('ru2.example.net')]}});
assert.equal(russia88.ok,true,russia88.error);
assert.equal(row88(russia88,'ru2.example.net').included,false);
assert.ok(row88(russia88,'ru.example.net').generatorPools.includes('russia'));
const bridge88=run(b88raw,env,{gmode:'true'},{criteria:{'pool:russia':[rule88('ru2.example.net')]}});
assert.equal(bridge88.ok,true,bridge88.error);
assert.equal(row88(bridge88,'ru2.example.net').included,false);
assert.ok(row88(bridge88,'ru.example.net').generatorPools.includes('russia'));
const g88=run(b88raw,env,b88q,{criteria:{'pool:gemini':[rule88('second.example.net')]}});
assert.equal(g88.ok,true,g88.error);
assert.equal(row88(g88,'second.example.net').gemini,true);
assert.ok(row88(g88,'second.example.net').generatorPools.includes('base'));
assert.ok(!row88(g88,'second.example.net').generatorPools.includes('gemini'));
assert.ok(row88(g88,'base.example.net').generatorPools.includes('gemini'));
const t88=run(b88raw,env,b88q,{criteria:{technical:[rule88('Gemini Base','include','profileName')]}});
assert.equal(t88.ok,true,t88.error);
assert.equal(t88.json,new88.json);
assert.equal(row88(t88,'base.example.net').profileTechnical,true);
assert.equal(row88(t88,'base.example.net').catalogBase,false);
assert.ok(t88.profiles.find(p=>p.title==='Gemini Base').technical);
assert.equal(row88(t88,'base.example.net').id,row88(new88,'base.example.net').id);
const deny88=run(b88raw,env,b88q,{criteria:{'pool:base':[rule88('second.example.net','include'),rule88('base.example.net','include')]},overrides:{[row88(new88,'second.example.net').id]:{enabled:false}}});
assert.equal(deny88.ok,true,deny88.error);
assert.equal(row88(deny88,'second.example.net').included,false);
assert.equal(row88(deny88,'white.example.net').generatorPools.includes('base'),false);
for(const invalid of [{criteria:{technical:[rule88('base.example.net','include')]}},{criteria:{'pool:base':[rule88('base.example.net','invalid')]}}])assert.equal(preview(b88raw,env,b88q,invalid).ok,false);
console.log('B88_POOL_RULES_OK: unchanged defaults, classification and pool separation, Base/White/Russia/Gemini admission, T presentation only, exact graph membership, hard deny');


assert.ok(explicit.catalog.some(r=>r.sourceJSON.includes('finalmask')));
assert.ok(!JSON.stringify(explicit.catalog).includes('synthetic-test-key'));
const repeated=preview(JSON.stringify([...docs,docs[0]]),env,{fallback:'true'});
assert.equal(repeated.catalog.length,explicit.catalog.length+1);
assert.ok(repeated.catalog.some(r=>r.reason==='provider_duplicate'));
console.log('CS01_POLICY_OK: exclusions, independent Gemini bridge, reclassification, graph references, rules, stable IDs, multiplicity, fallback, redaction');


// CS-01.1: stable graph output for inert policy and separated states.
let equivalences=0;
const noop={filters:[{field:'port',action:'include',match:'range',value:'1-65535'},{field:'name',action:'exclude',match:'exact',value:'does not exist'}],criteria:{'label:CI':[{field:'protocol',match:'exact',value:'vless'}]}};
for(const source of [raw,JSON.stringify(docs)]){
  for(let bits=0;bits<64;bits++){
    const combination=Object.fromEntries(['white','ruchain','gmode','fallback','dedup','no_xhttp'].map((flag,i)=>[flag,String(Boolean(bits&(1<<i)))]));
    const original=run(source,env,combination);
    let legacyJSON,legacyError;
    try { legacyJSON=JSON.stringify(ref.__reference.buildProfile(source,env,options(combination)),null,2)+'\n'; }
    catch(e){legacyError=String(e.message);}
    if(legacyJSON!==undefined)assert.equal(original.json,legacyJSON,JSON.stringify(combination));
    else assert.equal(original.error,legacyError,JSON.stringify(combination));
    const inert=run(source,env,combination,noop);
    assert.equal(inert.ok,original.ok,JSON.stringify(combination));
    assert.equal(inert.error,original.error,JSON.stringify(combination));
    assert.equal(inert.json,original.json,JSON.stringify(combination));
    const reset=run(source,env,combination,{});
    assert.equal(reset.json,original.json);
    equivalences++;
  }
}
const separated=preview(raw,env,{white:'false',no_xhttp:'true'});
assert.equal(separated.catalog.find(r=>r.server==='white.example.net').userAllowed,true);
assert.equal(separated.catalog.find(r=>r.server==='white.example.net').profileReason,'white_disabled');
assert.equal(separated.catalog.find(r=>r.server==='ru.example.net').userAllowed,true);
assert.equal(separated.catalog.find(r=>r.server==='ru.example.net').profileEligible,false);
assert.equal(separated.catalog.find(r=>r.server==='xhttp.example.net').userAllowed,true);
assert.equal(separated.catalog.find(r=>r.server==='xhttp.example.net').profileReason,'no_xhttp');
assert.ok(separated.catalog.every(r=>r.included===null&&r.effectiveJSON===undefined));
const manualOff=preview(raw,env,{white:'false'},{overrides:{[white.id]:{enabled:false}}});
assert.equal(manualOff.catalog.find(r=>r.id===white.id).userReason,'manual_exclusion');
assert.equal(manualOff.catalog.find(r=>r.id===white.id).profileReason,'white_disabled');
const labeled=preview(raw,env,q,{criteria:{'label:TLS':[{field:'security',match:'exact',value:'tls'}]},overrides:{[white.id]:{excludedLabels:['TLS']}}});
assert.ok(labeled.catalog.find(r=>r.id===excluded.id).labels.includes('TLS'));
assert.ok(!labeled.catalog.find(r=>r.id===white.id).labels.includes('TLS'));
const onlyLabel=run(raw,env,q,{criteria:{'label:CI':[]},overrides:{[white.id]:{labels:['CI']}}});
assert.equal(onlyLabel.json,run(raw,env,q).json);
const actual=run(raw,env,q,policy,'inspect');
assert.equal(actual.ok,true);
assert.equal(actual.catalog.find(r=>r.id===excluded.id).included,false);
assert.equal(actual.catalog.find(r=>r.id===white.id).included,true);
assert.ok(actual.catalog.find(r=>r.id===white.id).effectiveJSON.includes('white.example.net'));
const noRussian=JSON.stringify(nodes.filter(n=>!n.tag.includes('Россия')));
assert.equal(preview(noRussian,env,q).ok,true);
assert.equal(run(noRussian,env,q).ok,false);
assert.ok(run(noRussian,env,q,{},'inspect').generationError);
const systemRule={criteria:{gemini:[{field:'server',match:'exact',value:'white.example.net'}]}};
assert.equal(preview(raw,env,q,systemRule).catalog.find(r=>r.id===white.id).gemini,true);
console.log('CS011_EQUIVALENCE_OK',equivalences,'STATE_SEPARATION_OK LABELS_OK EXPLICIT_INSPECT_OK MISSING_TRANSPORT_OK');


// Technical profile projection is deliberately outside generator policy.
// The actual Happ payload is anonymized with equality-preserving substitutions.
const happRaw=fs.readFileSync(new URL('./fixtures/happ-technical-profiles.anonymized.json',import.meta.url),'utf8');
const happDocs=JSON.parse(happRaw);
const priorSwift=execFileSync('git',['show','138ed10dede60158ad85e5e9a14151c20b870e78:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift'],{encoding:'utf8'});
const priorBrowser=vm.createContext({...common});
vm.runInContext(priorSwift.split('###"""')[1].split('"""###')[0],priorBrowser);
const previous=(raw,query,policy={})=>JSON.parse(priorBrowser.__localYcGenerator(JSON.stringify({raw,env,query,policy,mode:'generate'})));
function assertHistoricalGraph(after,before,message) {
  assert.equal(after.ok,before.ok,message);
  assert.equal(after.error,before.error,message);
  if (!before.ok) { assert.equal(after.json,before.json,message); return; }
  const expected=JSON.parse(before.json);
  for(const group of expected.outbounds.filter(n=>n.type==='urltest')){
    assert.equal(group.mode,'failover',group.tag);
    group.mode='fastest';
    group.tolerance=false;
  }
  const dnsIdx=expected.route.rules.findIndex(r=>r.action==='hijack-dns');
  assert.ok(dnsIdx>=0,message);
  assert.deepEqual(expected.route.rules[dnsIdx],{ protocol: 'dns', action: 'hijack-dns' },message);
  expected.route.rules[dnsIdx]={ type: 'logical', mode: 'or', rules: [{ protocol: 'dns' }, { port: 53 }], action: 'hijack-dns' };
  dedupeHistoricalRoute(expected);
  assert.deepEqual(JSON.parse(after.json),expected,message);
}
const happPreview=preview(happRaw,env,{white:'true',fallback:'true'});
assert.equal(happPreview.ok,true,happPreview.error);
assert.equal(happPreview.profiles.length,61);
assert.equal(happPreview.catalog.length,102);
assert.equal(new Set(happPreview.catalog.map(r=>r.fingerprint)).size,66);
assert.equal(new Set(happPreview.catalog.map(r=>r.id)).size,102);
const technical=happPreview.profiles.filter(p=>p.technical);
assert.equal(technical.length,4);
assert.deepEqual(technical.map(p=>p.kind).sort(),['automatic','automatic','information','separator']);
assert.deepEqual(technical.map(p=>p.memberIDs.length).sort((a,b)=>a-b),[1,8,8,20]);
assert.equal(happPreview.profiles.filter(p=>p.kind==='fallback').length,8);
assert.ok(happPreview.catalog.filter(r=>r.fallbackRole).every(r=>!r.profileTechnical));
assert.equal(happPreview.profiles.flatMap(p=>p.memberIDs).length,102);
for(const p of happPreview.profiles)for(const id of p.memberIDs){
  const row=happPreview.catalog.find(r=>r.id===id);
  assert.equal(row.profileID,p.id);
  assert.equal(row.profileTechnical,p.technical);
}
const six=happPreview.catalog.find(r=>r.name.includes('Белый список 6b')&&r.profileTechnical===false);
assert.ok(six);
assert.equal(happPreview.catalog.filter(r=>r.fingerprint===six.fingerprint).length,4);
assert.equal(happPreview.catalog.filter(r=>r.fingerprint===six.fingerprint&&r.profileTechnical).length,3);
const ordinaryFingerprints=new Set(happPreview.catalog.filter(r=>!r.profileTechnical).map(r=>r.fingerprint));
assert.equal(ordinaryFingerprints.size,65);
assert.equal(new Set(happPreview.catalog.filter(r=>r.profileTechnical&&!ordinaryFingerprints.has(r.fingerprint)).map(r=>r.fingerprint)).size,1);
let actualComparisons=0;
for(const query of [{white:'true'},{white:'false'},{white:'true',fallback:'true',dedup:'true'},{white:'true',ruchain:'true',gmode:'true',finalmask:'extended'},{white:'true',no_xhttp:'true',dedup:'false'}]){
  const before=previous(happRaw,query);
  const after=run(happRaw,env,query);
  assert.equal(after.ok,before.ok,JSON.stringify(query));
  assertHistoricalGraph(after,before,JSON.stringify(query));
  assert.equal(after.error,before.error,JSON.stringify(query));
  // UI-only visibility is not part of compiler options or policy.
  const showTechnical=JSON.parse(browser.__localYcGenerator(JSON.stringify({raw:happRaw,env,query,policy:{},mode:'generate',showTechnical:true})));
  assert.equal(showTechnical.json,after.json);
  actualComparisons++;
}
const nonTechnical=structuredClone(happDocs.find(d=>d.routing?.balancers?.some(b=>b.fallbackTag==='fb_')));
nonTechnical.remarks='Custom multi connection';
nonTechnical.routing.balancers[0].strategy.type='roundRobin';
const ordinaryMulti=preview(JSON.stringify([nonTechnical]),env,{});
assert.equal(ordinaryMulti.profiles[0].technical,false);
console.log('CS011_T_REAL_HAPP_OK 61_PROFILES 4_TECHNICAL 8_FALLBACK 102_OCCURRENCES 66_UNIQUE 1_TECHNICAL_ONLY JSON_EQUIVALENCE',actualComparisons);


// Synthetic generator tags must not leak into provider-facing display names.
const named=happPreview.profiles.filter(p=>!p.technical&&/Белый список 3[012][ab]$/.test(p.title));
assert.equal(named.length,6);
for(const p of named){
  assert.equal(p.memberIDs.length,1);
  assert.equal(happPreview.catalog.find(r=>r.id===p.memberIDs[0]).displayName,p.title);
}
const numberedDoc={remarks:'Provider numbered',outbounds:[{tag:'proxy',protocol:'vless',settings:{vnext:[{address:'one.example.net',port:443,users:[{id:uuid,encryption:'none'}]}]}}]};
const numberedDoc2=structuredClone(numberedDoc);
numberedDoc2.outbounds[0].settings.vnext[0].port=8443;
const numbered=preview(JSON.stringify([numberedDoc,numberedDoc2]),env,{});
assert.equal(numbered.catalog.length,2);
assert.deepEqual(numbered.catalog.map(r=>r.name),['Provider numbered #1','Provider numbered #2']);
assert.deepEqual(numbered.catalog.map(r=>r.displayName),['Provider numbered','Provider numbered']);
const literal=preview(JSON.stringify([{...nodes[0],tag:'Provider original #1'}]),env,{});
assert.equal(literal.catalog[0].displayName,'Provider original #1');
const b62Swift=execFileSync('git',['show','62b1f8f3e4e3adee069850011a8faf7c827376ae:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift'],{encoding:'utf8'});
const b62Browser=vm.createContext({...common});
vm.runInContext(b62Swift.split('###"""')[1].split('"""###')[0],b62Browser);
for(const query of [{white:'true'},{white:'true',dedup:'true',fallback:'true'},{white:'true',gmode:'true',ruchain:'true',finalmask:'extended'}]){
  const before=JSON.parse(b62Browser.__localYcGenerator(JSON.stringify({raw:happRaw,env,query,policy:{},mode:'generate'})));
  const after=run(happRaw,env,query);
  assertHistoricalGraph(after,before,JSON.stringify(query));
  assert.deepEqual(after.catalog?.map(r=>[r.id,r.name,r.fingerprint]),before.catalog?.map(r=>[r.id,r.name,r.fingerprint]));
}
console.log('CS011_DISPLAY_NAMES_OK B62_GRAPH_AND_IDS_UNCHANGED_EXCEPT_LX40');


// An explicitly empty exclusion policy must disable all legacy name bans.
const exclusionRaw=JSON.stringify([node('Ordinary','base-exclusion.example.net'),node('Авто выбор','choice.example.net'),node('Осталось трафика','remaining.example.net'),node('Список','list.example.net'),node('Белый список','white-exclusion.example.net'),node('Россия','ru-exclusion.example.net')]);
const defaultExclusions=[{field:'name',match:'contains',value:'Россия',exclusionScope:'nonRussia'},...['выбор','авто выбор','автовыбор','осталось'].map(value=>({field:'name',match:'contains',value,exclusionScope:'all'})),...['список','списки'].map(value=>({field:'name',match:'contains',value,exclusionScope:'nonWhite'}))];
const defaultsPolicy={criteria:{exclude:defaultExclusions}};
for(const source of [exclusionRaw,happRaw])for(const query of [{white:'true'},{white:'false'},{white:'true',dedup:'true',fallback:'true'},{white:'true',gmode:'true',ruchain:'true'}]){
  const before=run(source,env,query),saved=run(source,env,query,defaultsPolicy);
  assert.equal(saved.ok,before.ok);
  assert.equal(saved.json,before.json);
  assert.equal(saved.error,before.error);
}
const exclusionBefore=preview(exclusionRaw,env,{white:'true'});
const exclusionAfter=preview(exclusionRaw,env,{white:'true'},{criteria:{exclude:[]}});
for(const host of ['choice.example.net','remaining.example.net','list.example.net']){
  assert.equal(exclusionBefore.catalog.find(r=>r.server===host).userAllowed,false);
  assert.equal(exclusionAfter.catalog.find(r=>r.server===host).userAllowed,true);
  assert.equal(exclusionAfter.catalog.find(r=>r.server===host).exclusionMatched,false);
}
const emptyExclusions=run(exclusionRaw,env,{white:'true'},{criteria:{exclude:[]}});
assert.equal(emptyExclusions.ok,true,emptyExclusions.error);
for(const host of ['choice.example.net','remaining.example.net','list.example.net'])assert.ok(JSON.parse(emptyExclusions.json).outbounds.some(n=>n.server===host));
const editedExclusions={criteria:{exclude:[{field:'server',match:'exact',value:'remaining.example.net'}]}};
const edited=preview(exclusionRaw,env,{white:'true'},editedExclusions);
assert.equal(edited.catalog.find(r=>r.server==='remaining.example.net').userAllowed,false);
assert.equal(edited.catalog.find(r=>r.server==='choice.example.net').userAllowed,true);
const manualID=exclusionAfter.catalog.find(r=>r.server==='choice.example.net').id;
const manualExclusions=run(exclusionRaw,env,{white:'true'},{criteria:{exclude:[]},overrides:{[manualID]:{enabled:false}}});
assert.equal(manualExclusions.ok,true);
assert.ok(!JSON.parse(manualExclusions.json).outbounds.some(n=>n.server==='choice.example.net'));
assert.equal(preview(exclusionRaw,env,{white:'true'},{criteria:{exclude:[{field:'name',match:'contains',value:'choice',exclusionScope:'invalid'}]}}).ok,false);
console.log('CS011_EDITABLE_EXCLUSIONS_OK DEFAULT_JSON_PARITY EMPTY_CUSTOM_AND_MANUAL');


// CS-01.2: independent frozen B77, not a second invocation of this compiler.
{
const b77Swift=execFileSync('git',['show','d132411c5672838ac36a65a22a886f461badd359:ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift'],{encoding:'utf8'});
const b77Browser=vm.createContext({...common});
vm.runInContext(b77Swift.split('###"""')[1].split('"""###')[0],b77Browser);
const b77=(raw,query,policy={})=>JSON.parse(b77Browser.__localYcGenerator(JSON.stringify({raw,env,query,policy,mode:'generate'})));
const execHappRaw=fs.readFileSync(new URL('../SFUnitTests/Fixtures/happ-executable.anonymized.json',import.meta.url),'utf8');
const execHappDocs=JSON.parse(execHappRaw);
// The original fixture retains TEST-NET IP literals; the production
// parser rejects those. Derive a safe executable variant without changing
// production validation, equality classes, ordering, roles or multiplicity.
const transformed=structuredClone(happDocs);
for(const doc of transformed)for(const o of doc.outbounds){
  for(const ep of o.settings?.vnext||[]){
    if(/^192\.0\.2\.\d+$/.test(ep.address))ep.address='fixture-ip-'+ep.address.split('.')[3]+'.example.net';
  }
  // Correct only the invalid 33-byte synthetic placeholder in the executable copy.
  const reality=o.streamSettings?.realitySettings;
  if(reality?.publicKey==='AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA755A')reality.publicKey='AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA755A';
  if(reality?.publicKey)assert.equal(Buffer.from(reality.publicKey,'base64url').length,32);
}
assert.deepEqual(execHappDocs,transformed);
let foundationParity=0, executableSuccess=0;
for(const source of [happRaw,execHappRaw]){
  for(let bits=0;bits<64;bits++){
    const query=Object.fromEntries(['white','ruchain','gmode','fallback','dedup','no_xhttp'].map((flag,i)=>[flag,String(Boolean(bits&(1<<i)))]));
    const before=b77(source,query), after=run(source,env,query);
    assert.equal(after.ok,before.ok,JSON.stringify(query));
    assert.equal(after.error,before.error,JSON.stringify(query));
    assertHistoricalGraph(after,before,'graph equality includes outbound/strategy order and multiplicity: '+JSON.stringify(query));
    if(source===execHappRaw){assert.equal(after.ok,true,after.error);executableSuccess++;}
    foundationParity++;
  }
}
const fxQ={white:'true',ruchain:'true',gmode:'true',fallback:'true',dedup:'false',no_xhttp:'false'};
const fx=preview(execHappRaw,env,fxQ);
assert.equal(fx.profiles.length,61);
assert.equal(fx.catalog.length,102);
assert.equal(fx.catalog.filter(r=>r.supported).length,102);
assert.equal(new Set(fx.catalog.map(r=>r.fingerprint)).size,66);
assert.equal(fx.profiles.filter(p=>p.technical).length,4);
assert.equal(fx.profiles.filter(p=>p.kind==='fallback').length,8);
const regular=new Set(fx.catalog.filter(r=>!r.profileTechnical).map(r=>r.fingerprint));
assert.equal(new Set(fx.catalog.filter(r=>r.profileTechnical&&!regular.has(r.fingerprint)).map(r=>r.fingerprint)).size,1);
assert.equal(fx.profiles.flatMap(p=>p.memberIDs).length,102);
for(const p of fx.profiles)for(const [position,id] of p.memberIDs.entries()){
  const r=fx.catalog.find(r=>r.id===id);
  assert.equal(r.profilePosition,position);
  assert.equal(r.profileID,p.id);
  assert.ok(r.occurrenceMatch);
}
const canonicalSix=fx.catalog.find(r=>!r.profileTechnical&&r.connectionName.includes('Белый список 6b'));
const four=fx.catalog.filter(r=>r.fingerprint===canonicalSix.fingerprint);
assert.equal(four.length,4);
assert.ok(four.every(r=>r.connectionName===canonicalSix.connectionName&&r.userAllowed&&r.supported));
assert.deepEqual(four.map(r=>Number(r.name.match(/ #(\d+)$/)?.[1])).sort(),[1,2,3,4]);
assert.deepEqual(four.map(r=>r.sourceIdentifier).sort(),['free-4','free-4','free-4','proxy']);
const privateProjection=JSON.parse(browser.__localYcGenerator(JSON.stringify({raw:execHappRaw,env,query:fxQ,mode:'preview',captureDocuments:true})));
assert.equal(Object.keys(privateProjection.privateDocuments.connections).length,66);
assert.equal(Object.keys(privateProjection.privateDocuments.profiles).length,61);
for(const [fingerprint,doc] of Object.entries(privateProjection.privateDocuments.connections)){
  assert.equal(createHash('sha256').update(doc.canonicalJSON).digest('hex'),fingerprint);
}
assert.ok(privateProjection.privateDocuments.connections[canonicalSix.fingerprint].canonicalJSON.includes('finalmask'));
assert.equal(fx.privateDocuments,undefined);
const checkRefs=json=>{
  const graph=JSON.parse(json);
  const tags=new Set([...graph.outbounds,...(graph.endpoints||[])].map(n=>n.tag));
  for(const n of graph.outbounds){
    if(n.outbounds)assert.ok(n.outbounds.every(t=>tags.has(t)),n.tag);
    if(n.detour)assert.ok(tags.has(n.detour),n.tag);
  }
  for(const d of graph.dns.servers)if(d.detour)assert.ok(tags.has(d.detour),d.tag);
};
for(const dedup of ['false','true']){
  const query={...fxQ,dedup};
  const overrides=Object.fromEntries(four.map(r=>[r.id,{enabled:false}]));
  const actual=run(execHappRaw,env,query,{overrides},'inspect');
  assert.equal(actual.ok,true,actual.error);assert.ok(actual.json,actual.generationError);
  assert.ok(actual.catalog.filter(r=>r.fingerprint===canonicalSix.fingerprint).every(r=>!r.userAllowed&&!r.included));
  assert.ok(!JSON.parse(actual.json).outbounds.some(n=>n.server===canonicalSix.server&&n.server_port===canonicalSix.port&&n.tls?.server_name===canonicalSix.sni&&(n.transport?.type||'tcp')===canonicalSix.transport));
  checkRefs(actual.json);
}
const one=preview(execHappRaw,env,fxQ,{overrides:{[four[0].id]:{enabled:false}}});
assert.equal(one.catalog.filter(r=>r.fingerprint===canonicalSix.fingerprint&&r.userAllowed).length,3);
const nameRule={filters:[{field:'connectionName',action:'exclude',match:'exact',value:canonicalSix.connectionName}]};
assert.equal(preview(execHappRaw,env,fxQ,nameRule).catalog.filter(r=>r.fingerprint===canonicalSix.fingerprint&&r.userAllowed).length,0);
const profileRule={filters:[{field:'profileName',action:'exclude',match:'exact',value:canonicalSix.providerProfileName}]};
assert.equal(preview(execHappRaw,env,fxQ,profileRule).catalog.filter(r=>r.fingerprint===canonicalSix.fingerprint&&r.userAllowed).length,3);
const editedDocs=structuredClone(execHappDocs);
const infoDoc=editedDocs.find(p=>p.remarks.includes('Осталось трафика'));
infoDoc.remarks=infoDoc.remarks.replace('100 GiB','17 GiB');
infoDoc.routing.rules.push({type:'field',domain:['test.invalid'],outboundTag:'direct'});
const edited=preview(JSON.stringify(editedDocs.reverse()),env,fxQ);
const beforeInfo=fx.profiles.find(p=>p.kind==='information'),afterInfo=edited.profiles.find(p=>p.kind==='information');
assert.equal(afterInfo.titleTemplate,beforeInfo.titleTemplate);
assert.equal(afterInfo.memberSignature,beforeInfo.memberSignature);
assert.deepEqual(edited.catalog.map(r=>r.fingerprint).sort(),fx.catalog.map(r=>r.fingerprint).sort());
const wrRaw=JSON.stringify([...nodes,node('Россия белый','wr.example.net')]);
const wr=preview(wrRaw,env,fxQ).catalog.find(r=>r.server==='wr.example.net');
assert.equal(wr.white,true);assert.equal(wr.russia,true);
assertHistoricalGraph(run(wrRaw,env,fxQ),b77(wrRaw,fxQ),'white + Russia classification');
const noTransport=Object.fromEntries(fx.catalog.filter(r=>r.russia).map(r=>[r.id,{enabled:false}]));
for(const query of [{...fxQ,ruchain:'true'},{...fxQ,ruchain:'false'}]){
  const result=run(execHappRaw,env,query,{overrides:noTransport});
  assert.equal(result.ok,false);
  assert.match(result.error,/RUSSIA.*MISSING/);
  assert.equal(result.json,undefined);
}
const noLeaves=run(execHappRaw,env,fxQ,{overrides:Object.fromEntries(fx.catalog.map(r=>[r.id,{enabled:false}]))});
assert.equal(noLeaves.ok,false);assert.equal(noLeaves.json,undefined);
// Lossy executable normalization is never an identity contract.
const unknown=structuredClone(numberedDoc);
const unknown2=structuredClone(unknown);
unknown2.outbounds[0].unknownTechnical={mode:'different',values:[1,2]};
const rawUnknown=preview(JSON.stringify([unknown,unknown2]),env,{});
assert.equal(new Set(rawUnknown.catalog.map(r=>r.fingerprint)).size,2);
console.log('CS012_BASELINE_OK',foundationParity,'EXECUTABLE_HAPP_SUCCESSES',executableSuccess,'HAPP_GRAPH_SCOPES_OK PROFILE_METADATA_OK FAIL_CLOSED_OK UNKNOWN_FIELDS_OK');

}

// CS2 service overlay is compiled by the production WebKit entry point.
{
  const q={corp:'true',corp_demo:'true',tail:'true',localdev:'true'};
  const base=run(raw,env,q);assert.equal(base.ok,true);
  const p=JSON.parse(base.json);
  const id="cs2-test";
  const service={id,title:"Test service",enabled:true,conditionKind:"domain_suffix",values:["example.test"],outbound:"direct",reject:false,dnsServers:[p.dns.final]};
  const result=run(raw,env,q,{services:[service]});assert.equal(result.ok,true,result.error);
  const changed=JSON.parse(result.json);
  assert.equal(changed.route.rules.filter(x=>x.domain_suffix?.includes("example.test")&&x.outbound==="direct").length,1);
  assert.equal(changed.dns.rules.filter(x=>x.domain_suffix?.includes("example.test")).length,1);
  const strip=(rules)=>rules.filter(x=>!x.domain_suffix?.includes("example.test"));
  changed.route.rules=strip(changed.route.rules);changed.dns.rules=strip(changed.dns.rules);
  assert.deepEqual(changed,p,"CS2 must retain every legacy rule, endpoint and group");
  assert.equal(run(raw,env,q,{services:[{...service,outbound:"nonexistent"}]}).error,"POLICY_TARGET_MISSING");
  assert.deepEqual(JSON.parse(run(raw,env,q,{services:[{...service,enabled:false}]}).json),p);
  console.log("CS2_SERVICE_OVERLAY_OK");
}

{
  const base=run(raw,env,{});assert.equal(base.ok,true);const p=JSON.parse(base.json);
  const leaf=p.outbounds.find(x=>x.type==="vless"&&!x.detour);assert.ok(leaf);
  const topology={version:1,groups:[{id:"g",title:"test",members:[{kind:"builtin",id:leaf.tag}],filters:[]}],strategies:[{id:"s",title:"manual",groupId:"g",mode:"manual"}],chains:[]};
  const service={id:"top-test",title:"Test",enabled:true,conditionKind:"domain_suffix",values:["example.test"],outbound:"cs2-strategy-s",reject:false,dnsServers:[]};
  const result=run(raw,env,{}, {topology,services:[service]});assert.equal(result.ok,true,result.error);
  const cfg=JSON.parse(result.json);assert.deepEqual(cfg.outbounds.at(-1).outbounds,[leaf.tag]);assert.ok(cfg.route.rules.some(x=>x.outbound==="cs2-strategy-s"));
  console.log("CS2_TOPOLOGY_OVERLAY_OK");
}

// The legacy Google/Gemini policy and the generic preset selector emit the same graph.
{
  const q={corp:'true',corp_demo:'true',tail:'true',localdev:'true',ruchain:'true'};
  const legacy=run(raw,env,{...q,gmode:'true',gemini_dns:'true'});
  const preset=run(raw,env,q,{presetSelections:[{id:"google-gemini",enabled:true,dnsEnabled:true}]});
  assert.equal(legacy.ok,true,legacy.error);assert.equal(preset.ok,true,preset.error);
  assert.deepEqual(JSON.parse(preset.json),JSON.parse(legacy.json));
  const disabled=run(raw,env,{...q,gmode:'true',gemini_dns:'true'},{presetSelections:[{id:"google-gemini",enabled:false}]});
  assert.equal(disabled.ok,true,disabled.error);
  assert.deepEqual(JSON.parse(disabled.json),JSON.parse(run(raw,env,q).json));
  console.log("CS2_PRESET_LEGACY_EQUIVALENCE_OK");
}

{
 const base=run(raw,env,{});const p=JSON.parse(base.json);const tags=p.dns.servers.slice(0,2).map(x=>x.tag);
 const group={id:"named",title:"Example",logic:"and",conditions:[{kind:"domain_suffix",values:["example.test"]},{kind:"domain",values:["login.example.test"],negated:true}]};
 const service={id:"logic",title:"Test",enabled:true,addressGroupId:"named",outbound:"direct",reject:false,dnsServers:tags};
 const result=run(raw,env,{}, {addressGroups:[group],services:[service]});assert.equal(result.ok,true,result.error);
 const cfg=JSON.parse(result.json);assert.ok(cfg.route.rules.some(x=>x.type==="logical"&&x.outbound==="direct"&&x.mode==="and"));
 assert.ok(cfg.dns.rules.some(x=>x.tag==="dns-eval-dns-logic"&&x.type==="logical"));
 console.log("CS2_ADDRESS_GROUP_OVERLAY_OK");
}

{
 const legacy=run(raw,env,{});assert.equal(legacy.ok,true);const base=JSON.parse(legacy.json);
 const resources={version:1,dnsServers:[{id:"custom",title:"Custom",type:"https",server:"1.1.1.1",serverName:"cloudflare-dns.com"}],dnsSchemes:[{id:"scheme",title:"Custom scheme",servers:["cs2-dns-custom",base.dns.final]}],ruleSets:[{id:"r",title:"List",format:"binary",url:"https://example.test/list.srs"}],defaultDnsSchemeId:"scheme",defaultRoute:"direct"};
 const services=[{id:"s",title:"Custom",enabled:true,conditionKind:"rule_set",values:["cs2-rules-r"],outbound:"direct",reject:false,dnsServers:[],dnsSchemeId:"scheme"}];
 const result=run(raw,env,{}, {resources,services});assert.equal(result.ok,true,result.error);
 const cfg=JSON.parse(result.json);assert.equal(cfg.route.final,"direct");assert.equal(cfg.dns.final,"cs2-dns-custom");assert.ok(cfg.dns.rules.some(x=>x.tag==="dns-eval-dns-s"));assert.ok(cfg.route.rule_set.some(x=>x.tag==="cs2-rules-r"));
 console.log("CS2_RESOURCES_OVERLAY_OK");
}
