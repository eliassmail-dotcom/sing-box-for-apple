// Offline parity of the pinned alpha.61 compiler and the WebKit bridge.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import { createHash } from 'node:crypto';
import { isIP } from 'node:net';

const swift = fs.readFileSync(new URL('../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift', import.meta.url), 'utf8');
const script = swift.split('###"""')[1].split('"""###')[0];
const pure = script.slice(script.indexOf('const VERSION ='), script.indexOf('function optionsFor(query)')).trimEnd();
assert.equal(createHash('sha256').update(pure).digest('hex'), 'df75f657a2c70c1a2834f0cac080c28b81e31f96b98f9a8381a94dd94d8ba21e');
if (process.argv[2]) {
  const cloud = fs.readFileSync(process.argv[2], 'utf8');
  const expected = cloud.slice(cloud.indexOf('const VERSION ='), cloud.indexOf('function archiveSource(')) +
    cloud.slice(cloud.indexOf('function parseNameParts('), cloud.indexOf('function safeSubscriptionHeader('));
  assert.equal(pure, expected.trimEnd(), 'pinned cloud source drift');
}
const silent = { warn(){}, info(){}, error(){} };
const common = { URL, URLSearchParams, TextEncoder, TextDecoder, structuredClone, atob, console: silent };
const browser = vm.createContext({...common});
vm.runInContext(script.replace(/\}\)\(\);\s*$/, 'globalThis.__localTest={sha256,isIP};})();'), browser);
const ref = vm.createContext({...common, Buffer, createHash, isIP, process:{env:{}}});
vm.runInContext(pure + '\nglobalThis.__reference = { buildProfile };', ref);
const run = (raw, env, query) => JSON.parse(browser.__localYcGenerator(JSON.stringify({ raw, env, query })));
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
  platform:query.platform,diagTimeout:query.diag_timeout==='6'?6:2,tolerance:query.tol===undefined?undefined:Number(query.tol),
  finalMask:query.finalmask==='true',finalMaskExtended:query.finalmask==='extended',torrentDirect:query.torrent==='direct',
});
let count=0;
function parity(raw, e, query) {
  const result = run(raw,e,query);
  assert.equal(result.ok,true,JSON.stringify({query,error:result.error}));
  assert.equal(result.json,JSON.stringify(ref.__reference.buildProfile(raw,e,options(query)),null,2)+'\n', JSON.stringify(query));
  count++;
}
const cases=[{}, {white:'false'},...Object.keys(flags).filter(k=>!['white','gemini_dns'].includes(k)).map(k=>({[k]:'true'})),{gmode:'true',gemini_dns:'true'},{finalmask:'true'},{finalmask:'extended'},{torrent:'direct'},{tol:'300'},{diag_timeout:'6'},{platform:'windows'},{gmode:'true',ruchain:'true',corp:'true',corp_demo:'true',tail:'true',localdev:'true',ip_race:'true',sniff_guard:'true',int:'true',tol:'175'},{gmode:'true',ruchain:'true',corp:'true',corp_demo:'true',tail:'true',platform:'windows'}];
for(const q of cases) parity(JSON.stringify(nodes),env,q);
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
for(const q of [{},{dedup:'true'},{finalmask:'extended'},{fallback:'true',dedup:'true',finalmask:'extended',gmode:'true',ruchain:'true',ip_race:'true',int:'true'}]) parity(JSON.stringify(docs),env,q);
const rejected=[{localdev:'true',platform:'windows'},{gemini_dns:'true'},{tol:'0'},{finalmask:'x'},{white:'1'},{unknown:'true'},{core:'upstream'}];
for(const q of rejected) assert.equal(run(JSON.stringify(nodes),env,q).ok,false);
assert.equal(run('not a subscription',env,{}).ok,false);
console.log('LOCAL_GENERATOR_PARITY_OK',count,'INVALID_REJECTED',rejected.length+1,'SHA256_AND_IP_OK');
