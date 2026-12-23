import Foundation

/// Immutable local profile compiler: yfvlconf ec65bc45c77d0a66273b5689faf5069d7703be9d (alpha.66).
/// Server authentication, network fetches and Yandex storage are excluded.
/// CS-01 adds a local catalog and policy boundary to the pinned compiler.
/// B101 additionally recognizes compound provider fallback aliases such as fb_-2.
/// DNS, routing, and existing graph construction remain derived from the pinned cloud compiler.
public enum LocalGeneratorBundle {
    public static func javascript() throws -> String { source }
    private static let source = ###"""

(function(){
"use strict";
const process = {env:{}};
const console = {warn(){},info(){},error(){}};
// Node Buffer base64 semantics for the subscription parser.
const Buffer = {from(value, encoding) {
  if(encoding !== 'base64') throw new Error('UNSUPPORTED_ENCODING');
  let b64=String(value).replace(/-/g,'+').replace(/_/g,'/').split('=')[0].replace(/[^A-Za-z0-9+/]/g,'');
  if(b64.length%4===1)b64=b64.slice(0,-1);
  return {toString(){return new TextDecoder().decode(Uint8Array.from(atob(b64),c=>c.charCodeAt(0)))}};
}};
const structuredClone=globalThis.structuredClone || function copy(v){
 if(Array.isArray(v))return v.map(copy);
 if(v!==null&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,x])=>[k,copy(x)]));
 return v;
};
function isIP(value){
 if(typeof value!=='string')return 0;
 const v4=s=>/^(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){3}$/.test(s)&&s.split('.').every(n=>Number(n)<=255);
 if(v4(value))return 4;
 if(!value.includes(':'))return 0;
 let s=value;
 const zone=s.indexOf('%');
 if(zone>=0){if(!/^[0-9A-Za-z.:-]+$/.test(s.slice(zone+1)))return 0;s=s.slice(0,zone)}
 if(s.includes('.')){const i=s.lastIndexOf(':');if(!v4(s.slice(i+1)))return 0;s=s.slice(0,i+1)+'0:0'}
 if(s.includes('::')) {
  if(s.indexOf('::')!==s.lastIndexOf('::'))return 0;
  const [a,b]=s.split('::');
  const groups=[...(a?a.split(':'):[]),...(b?b.split(':'):[])];
  return groups.length<8&&groups.every(x=>/^[0-9a-f]{1,4}$/i.test(x))?6:0;
 }
 const groups=s.split(':');
 return groups.length===8&&groups.every(x=>/^[0-9a-f]{1,4}$/i.test(x))?6:0;
}
// Synchronous SHA-256 for the unchanged upstream source fingerprint function.
function sha256(message){
 const K=[0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2];
 const H=[0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19];
 const bytes=new TextEncoder().encode(message), padded=new Uint8Array(Math.ceil((bytes.length+9)/64)*64);
 padded.set(bytes);padded[bytes.length]=128;
 const view=new DataView(padded.buffer),bits=bytes.length*8;
 view.setUint32(padded.length-8,Math.floor(bits/4294967296));view.setUint32(padded.length-4,bits>>>0);
 const r=(x,n)=>(x>>>n)|(x<<(32-n)),w=new Uint32Array(64);
 for(let offset=0;offset<padded.length;offset+=64){
  for(let i=0;i<16;i++)w[i]=view.getUint32(offset+4*i);
  for(let i=16;i<64;i++){const a=w[i-15],b=w[i-2];w[i]=(w[i-16]+(r(a,7)^r(a,18)^(a>>>3))+w[i-7]+(r(b,17)^r(b,19)^(b>>>10)))>>>0}
  let [a,b,c,d,e,f,g,h]=H;
  for(let i=0;i<64;i++){
   const t1=(h+(r(e,6)^r(e,11)^r(e,25))+((e&f)^(~e&g))+K[i]+w[i])>>>0;
   const t2=((r(a,2)^r(a,13)^r(a,22))+((a&b)^(a&c)^(b&c)))>>>0;
   h=g;g=f;f=e;e=(d+t1)>>>0;d=c;c=b;b=a;a=(t1+t2)>>>0;
  }
  [a,b,c,d,e,f,g,h].forEach((v,i)=>H[i]=(H[i]+v)>>>0);
 }
 return H.map(n=>n.toString(16).padStart(8,'0')).join('');
}
function createHash(algorithm){if(algorithm!=='sha256')throw new Error('UNSUPPORTED_HASH');let text='';return{update(s){text+=String(s);return this},digest(format){if(format!=='hex')throw new Error('UNSUPPORTED_HASH_FORMAT');return sha256(text)}}}
function response(status,value){return {status,value}}
const VERSION = '2.0.0-alpha.66';
const LOCALDEV_PEER = '10.7.0.1';
const LOCALDEV_CIDR = LOCALDEV_PEER + '/32';
const MAX_SUBSCRIPTION_BYTES = 2 * 1024 * 1024;
const SUBSCRIPTION_TIMEOUT_MS = 8_000;
const PROFILE_CACHE_MS = 120_000;
// A request for every query-flag variant must not fetch the same upstream
// subscription separately. Keep the source as fresh as the profile TTL.
// On a temporary upstream outage, reuse only a previously successful source
// from the same exact URL; never cache failures or cross subscription URLs.
const SUBSCRIPTION_CACHE_MS = PROFILE_CACHE_MS;
const SUBSCRIPTION_STALE_MS = 30 * 60_000;
const DNS_TIMEOUT = '3s';
const AUTO_TEST_URL = 'https://www.gstatic.com/generate_204';
const AUTO_INTERVAL = '60s';
// Complete two-hop probes are expensive; direct and first-hop probes stay at 60s.
const CHAIN_URLTEST_INTERVAL = '300s';
// LX requires URLTest interval <= idle_timeout; keep chain probes valid at 300s.
const CHAIN_URLTEST_IDLE_TIMEOUT = '300s';
const AUTO_IDLE_TIMEOUT = '180s';
const VLESS_CONNECT_TIMEOUT = '2s';
const DNS_WIN_TTL = '5m';
const DNS_ERROR_TTL = '2m';

// Source-verified presets offering X25519MLKEM768 (common/tls/reality_client_lx_test.go).
// 'edge' and other unverified fingerprints must not silently become strict hybrid.
const VERIFIED_HYBRID_FINGERPRINTS = new Set([
  'chrome', 'chrome_psk', 'chrome_psk_shuffle', 'chrome_padding_psk_shuffle',
  'chrome_pq', 'chrome_pq_psk', 'firefox', 'safari', 'random', 'randomized',
]);
function eligibleDirectHybrid(node) {
  return node?.tls?.enabled === true &&
    node.tls.reality?.enabled === true &&
    node.tls.utls?.enabled === true &&
    VERIFIED_HYBRID_FINGERPRINTS.has(String(node.tls.utls.fingerprint || '').toLowerCase()) &&
    node.tls.reality.key_share !== 'classical' &&
    !node.transport && !node.detour;
}

const DEFAULT_EXCLUDED_NODE_NAME_PARTS = 'Россия';
const DEFAULT_WHITELIST_NODE_NAME_PARTS = 'белый';
const DEFAULT_RUSSIA_CHAIN_NODE_NAME_PARTS = 'Россия';
const RUSSIA_CHAIN = Object.freeze({
  transportTag: 'Россия • Мост',
  transportAutoTag: 'Россия • Авто',
  groupTag: 'Ru 🔗 Авто',
  manualTag: 'Ru 🔗 Ручной',
  resolverTag: 'russia-chain-resolver',
  dnsServers: ['russia-chain-cloudflare-doh', 'russia-chain-google-doh'],
});
// Nine IPv4 answers observed for the UK VLESS endpoint on 2026-11-18.
// Diagnostic snapshots: opt-in only, never part of Base/White/Russia URLTest pools.
const UK_IP_DIAGNOSTIC = Object.freeze({
  host: 'en-n1.gsupport.support',
  autoTag: 'UK IP · Авто',
  selectorTag: 'UK IP · Тест',
  addresses: Object.freeze([
    '194.46.59.20', '213.193.253.74', '130.78.217.117',
    '213.193.253.242', '85.159.92.85', '164.37.109.246',
    '178.107.57.70', '62.164.142.83', '95.133.242.92',
  ]),
});
const HARD_SERVICE_MARKERS = ['выбор', 'авто выбор', 'автовыбор', 'осталось', 'список', 'списки'];
// Keep source pools and the locally generated IPA Smart tag free of collisions.
const RESERVED_OUTBOUND_TAGS = new Set([
  'direct', 'авто', 'стратегия',
  'авто · базовая', 'авто · белые', 'авто · база → белые',
  'россия · транспорт', 'авто · россия',
  'ru 🔗 авто', 'ru 🔗 ручной',
  'uk ip · авто', 'uk ip · тест',
  'corporate-vpn', 'cd-vpn',
]);

// The two SRS classes are intentionally small and explicit. These are routing
// policy sources only; they are not node-name filters.
const SRS = Object.freeze({
  direct: [
    { tag: 'direct-ip', url: 'https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geoip/release/sing-box/direct.srs', kind: 'ip' },
    { tag: 'whitelist-domains', url: 'https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/whitelist.srs', kind: 'domain' },
    { tag: 'ru-domains', url: 'https://cdn.jsdelivr.net/gh/hydraponique/roscomvpn-geosite/release/sing-box/category-ru.srs', kind: 'domain' },
  ],
  proxy: [
    { tag: 'blocked-ru-ip', url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geoip/blocked@ru.srs', kind: 'ip' },
    { tag: 'blocked-community-ip', url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geoip/blocked-community@ru.srs', kind: 'ip' },
    { tag: 'blocked-ru-domains', url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geosite/blocked@ru.srs', kind: 'domain' },
    { tag: 'telegram-domains', url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geosite/telegram.srs', kind: 'domain' },
    { tag: 'telegram-ip', url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geoip/telegram.srs', kind: 'ip' },
    { tag: 'openai-domains', url: 'https://testingcf.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geosite/openai.srs', kind: 'domain' },
  ],
});

// Apple GeoSite is a deliberate DIRECT exception. Keep it independently
// ordered before generic PROXY SRS without reversing PROXY > DIRECT precedence.
const APPLE_SRS = Object.freeze({
  tag: 'apple-domains',
  url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geosite/apple.srs',
  kind: 'domain',
});

const DNS_TAGS = Object.freeze({
  bootstrap: {
    group: 'bootstrap-primary',
    resolver: 'bootstrap-resolver',
    servers: ['bootstrap-google-udp', 'bootstrap-cloudflare-doh'],
    reserve: 'bootstrap-reserve',
    reserveServers: ['bootstrap-mskix-udp', 'bootstrap-comss-udp'],
  },
  proxy: {
    primary: 'proxy-primary',
    primaryServers: ['proxy-cloudflare-doh', 'proxy-google-doh'],
    reserve: 'proxy-reserve',
    reserveServers: ['proxy-quad9-udp', 'proxy-comss-udp'],
  },
  direct: {
    primary: 'direct-primary',
    primaryServers: ['direct-comss-doh', 'direct-yandex-doh'],
    reserve: 'direct-reserve',
    reserveServers: ['direct-mskix-udp', 'direct-comss-udp'],
  },
});

const CORPORATE_DIRECT = Object.freeze({
  cidrs: ['172.28.0.0/16', '172.29.0.0/16'],
  domainSuffix: 'rubytech.ru',
  ssoDomains: ['connect2.rubytech.ru', 'fam.rubytech.ru'],
  dnsServer: '172.29.148.84',
});
const CORPORATE_VPN = Object.freeze({
  tag: 'corporate-vpn',
  host: 'connect2.rubytech.ru',
  url: 'https://connect2.rubytech.ru',
  dnsTag: 'corp-dns-online',
  demoTag: 'cd-vpn',
  demoHost: 'demo.rubytech.ru',
  demoUrl: 'https://demo.rubytech.ru',
  lanDirect: Object.freeze(['192.168.0.0/24', '192.168.1.0/24']),
  // The exact 26 AnyConnect secured routes from R10 (including redundant
  // narrower prefixes), retained for traceability and future gateway audits.
  demoCidrs: Object.freeze([
    '192.168.0.0/16', '172.16.0.0/16', '172.20.0.0/14',
    '10.0.0.0/8', '10.10.40.0/21', '100.72.12.0/22',
    '100.72.3.0/24', '100.72.4.0/24', '100.72.16.0/22',
    '100.72.20.0/22', '100.64.0.0/23', '100.72.8.0/22',
    '172.16.52.10/32', '10.0.36.0/24', '100.72.36.0/23',
    '100.72.40.0/23', '100.72.32.0/23', '172.16.52.0/24',
    '172.16.48.11/32', '172.16.48.12/32', '172.16.64.0/24',
    '10.148.170.0/23', '10.148.150.0/23', '10.169.6.0/23',
    '172.16.0.131/32', '172.16.0.132/32',
  ]),
});

function tailscaleEndpoint(tailVpn = false) {
  // No auth key is embedded in the subscription. Each client stores its own
  // identity locally and completes sign-in through the Tailscale UI.
  return {
    type: 'tailscale',
    tag: 'tailscale',
    state_directory: 'tailscale',
    ...(tailVpn ? { detour: 'Стратегия' } : {}),
    ephemeral: false,
    accept_routes: false,
    advertise_routes: [],
    advertise_exit_node: false,
    system_interface: false,
  };
}

function corporateEndpoint(isDemo = false) {
  // R10: primary uses browser SSO + MFA; demo uses interactive
  // username/password/challenge. Never embed credentials in the profile.
  return {
    type: 'openconnect',
    tag: isDemo ? CORPORATE_VPN.demoTag : CORPORATE_VPN.tag,
    server: isDemo ? CORPORATE_VPN.demoUrl : CORPORATE_VPN.url,
    flavor: 'anyconnect',
    external_auth_disabled: isDemo,
    domain_resolver: { server: 'local' },
    tls: { insecure: false },
  };
}

const profileCache = new Map();
const inFlight = new Map();

function canonicalize(value) {
  if (Array.isArray(value)) return value.map(canonicalize);
  if (value && typeof value === 'object') {
    return Object.fromEntries(Object.keys(value).sort().map((key) => [key, canonicalize(value[key])]));
  }
  return value;
}

function createArchiveFingerprint(node) {
  const connection = structuredClone(node);
  delete connection.tag;
  delete connection.connect_timeout;
  return createHash('sha256').update(JSON.stringify(canonicalize(connection))).digest('hex');
}

function parseNameParts(value, fallback) {
  const source = value === undefined || value === null ? fallback : String(value);
  return source.split('|').map((part) => part.trim().toLocaleLowerCase('ru-RU')).filter(Boolean);
}

function nameMatches(name, parts) {
  const normalized = String(name || '').toLocaleLowerCase('ru-RU');
  const countryAliases = [
    ['украина', 'україна', 'ukraine', '🇺🇦'],
    ['россия', 'russia'],
  ];
  return parts.some((part) => {
    if (normalized.includes(part)) return true;
    const aliases = countryAliases.find((group) => group.includes(part));
    return Boolean(aliases && aliases.some((alias) => normalized.includes(alias)));
  });
}

function nameMatchesLiteral(name, parts) {
  const normalized = String(name || '').toLocaleLowerCase('ru-RU');
  return parts.some((part) => normalized.includes(part));
}

function parseBooleanFlag(value, fallback) {
  if (value === undefined) return fallback;
  if (value === true || String(value).toLowerCase() === 'true') return true;
  if (value === false || String(value).toLowerCase() === 'false') return false;
  return null;
}

function isCorporateServerHost(value) {
  if (typeof value !== 'string') return false;
  const host = value.trim().toLowerCase();
  return host === CORPORATE_DIRECT.domainSuffix || host.endsWith('.' + CORPORATE_DIRECT.domainSuffix);
}

function normalizeServerHost(value) {
  if (typeof value !== 'string') return null;
  let host = value.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) host = host.slice(1, -1);
  if (!host || host.length > 250 || host === 'localhost' || host.endsWith('.local') ||
      host.endsWith('.internal') || isCorporateServerHost(host)) return null;

  const ipVersion = isIP(host);
  if (ipVersion === 4) {
    const octets = host.split('.').map(Number);
    const [a, b] = octets;
    if (
      a === 0 || a === 10 || a === 127 || a >= 224 ||
      (a === 169 && b === 254) ||
      (a === 172 && b >= 16 && b <= 31) ||
      (a === 192 && b === 168) ||
      (a === 100 && b >= 64 && b <= 127) ||
      (a === 192 && b === 0 && octets[2] === 2) ||
      (a === 198 && (b === 18 || b === 19 || b === 51 && octets[2] === 100)) ||
      (a === 203 && b === 0 && octets[2] === 113)
    ) return null;
    return host;
  }
  if (ipVersion === 6) {
    if (
      host === '::' || host === '::1' || host.startsWith('::ffff:') ||
      /^f[cd]/.test(host) || /^fe[89ab]/.test(host) || /^ff/.test(host) ||
      host.startsWith('2001:db8:')
    ) return null;
    return host;
  }
  if (!/^[a-z0-9.-]+$/.test(host) || host.startsWith('.') || host.endsWith('.') || host.includes('..')) return null;
  const labels = host.split('.');
  if (labels.some((label) => !label || label.length > 63 || label.startsWith('-') || label.endsWith('-'))) return null;
  return host;
}

function safeCopyObject(value, allowedKeys) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return undefined;
  const result = {};
  for (const key of allowedKeys) {
    if (Object.hasOwn(value, key)) result[key] = structuredClone(value[key]);
  }
  return Object.keys(result).length ? result : undefined;
}

// XMUX ranges and its one int64 field must be normalized independently.
// Shared by both parsed VLESS URIs and JSON subscription outbounds.
function normalizeXmuxOptions(source) {
  if (!source || typeof source !== 'object' || Array.isArray(source)) return undefined;
  const normalized = {};
  for (const [snake, camel] of [
    ['max_connections', 'maxConnections'],
    ['max_concurrency', 'maxConcurrency'],
    ['c_max_reuse_times', 'cMaxReuseTimes'],
    ['h_max_request_times', 'hMaxRequestTimes'],
    ['h_max_reusable_secs', 'hMaxReusableSecs'],
  ]) {
    const value = source[snake] ?? source[camel];
    if (typeof value === 'string' && value.trim()) {
      normalized[snake] = value.trim();
    } else if (typeof value === 'number' && Number.isSafeInteger(value)) {
      normalized[snake] = String(value);
    } else if (Array.isArray(value) && [1, 2].includes(value.length) && value.every(Number.isSafeInteger)) {
      normalized[snake] = value.join('-');
    }
  }
  const keepAlive = source.h_keep_alive_period ?? source.hKeepAlivePeriod;
  const keepAliveNumber = typeof keepAlive === 'number'
    ? keepAlive
    : typeof keepAlive === 'string' && /^[-+]?\d+$/.test(keepAlive.trim())
      ? Number(keepAlive.trim())
      : NaN;
  if (Number.isSafeInteger(keepAliveNumber)) normalized.h_keep_alive_period = keepAliveNumber;
  // An invalid optional period must not make the whole profile unimportable.
  return Object.keys(normalized).length ? normalized : undefined;
}

// Preserve only the verified Xray tlshello zero-delay subset, as metadata.
// Never emit a core option until finalmask=true is explicitly requested.
function normalizeSourceFinalMask(settings) {
  if (!settings || settings.packets !== 'tlshello' || String(settings.delay) !== '0') return undefined;
  const length = String(settings.length ?? '');
  if (!/^\d{1,5}(?:-\d{1,5})?$/.test(length)) return undefined;
  const [lo, hi = lo] = length.split('-').map(Number);
  if (lo < 1 || hi < lo || hi > 16384) return undefined;
  // Additional Xray split/delay strategies are not part of this implementation.
  if (Object.keys(settings).some(k => !['packets','length','delay'].includes(k))) return undefined;
  return { packets: 'tlshello', length: lo === hi ? String(lo) : lo + '-' + hi, delay: '0' };
}

// Experimental import, separate from the legacy finalmask=true contract.
// Preserve provider-supplied settings as a complete block, never invent
// a server-dependent mask. The experimental core is the semantic validator.
function copyExtendedFinalMask(source) {
  if (!source || typeof source !== 'object' || Array.isArray(source)) return undefined;
  const encoded = JSON.stringify(source);
  if (encoded.length > 32768) return undefined;
  return JSON.parse(encoded);
}
function extendedMaskList(value, types, max) {
  if (!Array.isArray(value) || value.length > max) return undefined;
  const seen = new Set();
  for (const item of value) {
    if (!item || !types.includes(item.type) || seen.has(item.type) ||
        Object.keys(item).some(k => !['type','settings'].includes(k)) ||
        !item.settings || typeof item.settings !== 'object' || Array.isArray(item.settings)) return undefined;
    seen.add(item.type);
  }
  return structuredClone(value);
}
function extendedTLSFragment(settings) {
  if (!settings || settings.packets !== 'tlshello' ||
      Object.keys(settings).some(k => !['packets','length','lengths','delay','delays','maxSplit','max_split'].includes(k)) ||
      (settings.maxSplit !== undefined && settings.max_split !== undefined)) return undefined;
  const range = (v,min,max) => {
    if (!['string','number'].includes(typeof v) || !/^\d{1,5}(?:-\d{1,5})?$/.test(String(v))) return undefined;
    const [a,b=a] = String(v).split('-').map(Number);
    return a >= min && b >= a && b <= max ? String(v) : undefined;
  };
  const out = {packets:'tlshello'};
  for (const [key,min,max] of [['length',1,16384],['delay',0,5000],['max_split',0,16384]]) {
    const value = key === 'max_split' ? settings.maxSplit ?? settings.max_split : settings[key];
    if (value === undefined) continue;
    const normalized = range(value,min,max);
    if (normalized === undefined) return undefined;
    out[key] = normalized;
  }
  for (const [key,min,max] of [['lengths',1,16384],['delays',0,5000]]) {
    if (settings[key] === undefined) continue;
    if (!Array.isArray(settings[key]) || settings[key].length === 0 || settings[key].length > 256) return undefined;
    const values = settings[key].map(v => range(v,min,max));
    if (values.some(v => v === undefined)) return undefined;
    out[key] = values;
  }
  if (!out.length && !out.lengths) return undefined;
  return out;
}
function extendedQUICParams(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return undefined;
  const keys = ['congestion','bbrProfile','brutalUp','brutalDisableLossCompensation',
    'initStreamReceiveWindow','maxStreamReceiveWindow','initConnectionReceiveWindow','maxConnectionReceiveWindow',
    'maxIdleTimeout','keepAlivePeriod','disablePathMTUDiscovery','disableChromeParrot','maxIncomingStreams',
    'disableGSO','disableStatelessReset'];
  if (Object.keys(value).some(k => !keys.includes(k))) return undefined;
  if (value.congestion !== undefined && !['','reno','bbr','force-brutal'].includes(value.congestion)) return undefined;
  for (const k of ['bbrProfile','brutalUp']) if (value[k] !== undefined && typeof value[k] !== 'string') return undefined;
  for (const k of keys.filter(k => k.startsWith('disable') || k === 'brutalDisableLossCompensation'))
    if (value[k] !== undefined && typeof value[k] !== 'boolean') return undefined;
  for (const [k,min,max] of [
    ['initStreamReceiveWindow',16384,16777216],['maxStreamReceiveWindow',16384,16777216],
    ['initConnectionReceiveWindow',16384,16777216],['maxConnectionReceiveWindow',16384,16777216],
    ['maxIdleTimeout',4,120],['keepAlivePeriod',2,60],['maxIncomingStreams',8,256],
  ]) if (value[k] !== undefined && (!Number.isSafeInteger(value[k]) || (value[k] !== 0 && (value[k] < min || value[k] > max)))) return undefined;
  return structuredClone(value);
}
function applyExtendedFinalMask(node, block, options) {
  if (!block || Object.keys(block).some(k => !['tcp','udp','quicParams'].includes(k)) || node.detour) return false;
  const tcp = extendedMaskList(block.tcp ?? [], ['fragment','header-custom','sudoku','xmc'],4);
  const udp = extendedMaskList(block.udp ?? [], ['salamander','header-custom','noise','sudoku','mkcp-legacy','xdns','xicmp','realm','udphop'],3);
  if (!tcp || !udp) return false;
  const quic = block.quicParams === undefined ? undefined : extendedQUICParams(block.quicParams);
  if (block.quicParams !== undefined && !quic) return false;
  if (!tcp.length && !udp.length && !quic) return false;
  if (tcp.length) {
    if (udp.length || quic || node.transport) return false;
    if (node.tls?.enabled) {
      if (tcp.length !== 1 || tcp[0].type !== 'fragment' || options.directFrag || node.tls.record_fragment || node.tls.fragment) return false;
      const fragment = extendedTLSFragment(tcp[0].settings);
      if (!fragment) return false;
      node.tls = {...node.tls, finalmask_fragment:fragment};
      return true;
    }
    if (node.flow || tcp.some(m => m.type === 'fragment' && m.settings.packets === 'tlshello')) return false;
    node.finalmask_tcp = tcp;
    return true;
  }
  // REALITY always uses H2 in this core. Never infer H3 from a mask.
  if (node.transport?.type !== 'xhttp' || !node.tls?.enabled || node.tls.reality?.enabled ||
      node.tls.alpn?.length !== 1 || node.tls.alpn[0] !== 'h3') return false;
  if (udp.length > 1 && udp.some(m => ['sudoku','mkcp-legacy','xdns','xicmp','realm','udphop'].includes(m.type) ||
      (m.type === 'header-custom' && m.settings.mode === 'standalone'))) return false;
  if (options.platform === 'windows' && udp.some(m => m.type === 'xicmp')) return false;
  node.transport = {...node.transport, ...(udp.length ? {finalmask_udp:udp} : {}), ...(quic ? {quic_params:quic} : {})};
  return true;
}

function cleanVlessNode(source, index, extended = false) {
  if (!source || source.type !== 'vless') return null;
  const server = normalizeServerHost(source.server);
  const port = Number(source.server_port);
  const uuid = String(source.uuid || '');
  if (!server || !Number.isInteger(port) || port < 1 || port > 65535 ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(uuid)) return null;

  let tag = String(source.tag || 'VLESS ' + index).trim().slice(0, 150);
  if (!tag) tag = 'VLESS ' + index;
  if (RESERVED_OUTBOUND_TAGS.has(tag.toLocaleLowerCase('ru-RU'))) tag = 'VLESS · ' + tag;

  const node = {
    type: 'vless',
    tag,
    server,
    server_port: port,
    uuid,
    connect_timeout: VLESS_CONNECT_TIMEOUT,
  };

  if (source.flow !== undefined && source.flow !== '') {
    if (source.flow !== 'xtls-rprx-vision') return null;
    node.flow = source.flow;
  }
  if (source.encryption !== undefined && source.encryption !== '' && source.encryption !== 'none') {
    const encryption = String(source.encryption);
    if (encryption.length > 512 || /[\r\n]/.test(encryption)) return null;
    node.encryption = encryption;
  }
  if (source.packet_encoding === 'xudp') node.packet_encoding = 'xudp';
  const sourceFinalMask = normalizeSourceFinalMask(source.sourceFinalMask);
  if (sourceFinalMask) node.sourceFinalMask = sourceFinalMask;
  if (extended) {
    const ext = copyExtendedFinalMask(source.sourceFinalMaskExt);
    if (ext) node.sourceFinalMaskExt = ext;
  }

  if (source.tls && source.tls.enabled === true) {
    node.tls = { enabled: true };
    if (typeof source.tls.server_name === 'string' && source.tls.server_name.length <= 253) {
      node.tls.server_name = source.tls.server_name;
    }
    const utls = safeCopyObject(source.tls.utls, ['enabled', 'fingerprint']);
    if (utls?.enabled === true && typeof utls.fingerprint === 'string') node.tls.utls = utls;
    if (Array.isArray(source.tls.alpn) && source.tls.alpn.every((item) => typeof item === 'string')) {
      node.tls.alpn = source.tls.alpn.slice(0, 16);
    }
    if (source.tls.reality?.enabled === true && typeof source.tls.reality.public_key === 'string') {
      node.tls.reality = { enabled: true, public_key: source.tls.reality.public_key };
      if (typeof source.tls.reality.short_id === 'string') node.tls.reality.short_id = source.tls.reality.short_id;
      if (['hybrid', 'classical'].includes(source.tls.reality.key_share)) {
        node.tls.reality.key_share = source.tls.reality.key_share;
      }
    }
  }

  if (source.transport && typeof source.transport === 'object' && !Array.isArray(source.transport)) {
    const transport = source.transport;
    const type = transport.type === 'splithttp' ? 'xhttp' : transport.type;
    if (!['ws', 'grpc', 'xhttp'].includes(type)) return null;
    node.transport = { type };
    const allowed = type === 'xhttp'
      ? ['path', 'host', 'mode', 'headers', 'xmux', 'x_padding_bytes', 'no_grpc_header', 'session_placement', 'session_key', 'session_table', 'session_length', 'seq_placement', 'seq_key', 'uplink_data_placement', 'uplink_data_key', 'uplink_chunk_size', 'uplink_http_method', 'x_padding_obfs_mode', 'x_padding_placement', 'x_padding_key', 'x_padding_header', 'x_padding_method', 'sc_max_each_post_bytes', 'sc_min_posts_interval_ms']
      : type === 'ws'
        ? ['path', 'headers', 'max_early_data', 'early_data_header_name']
        : ['service_name', 'idle_timeout', 'ping_timeout', 'permit_without_stream'];
    for (const key of allowed) {
      if (!Object.hasOwn(transport, key)) continue;
      if (key === 'xmux') {
        const xmux = normalizeXmuxOptions(transport.xmux);
        if (xmux) node.transport.xmux = xmux;
      } else {
        node.transport[key] = structuredClone(transport[key]);
      }
    }
  }
  return node;
}

// XHTTP client option names are defined by option/v2ray_xhttp.go in our
// pinned core. Import only explicitly supplied, schema-compatible values.
// This implementation is local; no GPL Dart implementation is copied.
function importXhttpExtra(transport, outer, extra) {
  const src = extra && typeof extra === 'object' && !Array.isArray(extra) ? extra : {};
  const pick = (snake, camel) => src[snake] ?? src[camel] ?? outer?.[snake] ?? outer?.[camel];
  for (const [snake, camel] of [
    ['x_padding_bytes','xPaddingBytes'], ['session_length','sessionLength'],
    ['uplink_chunk_size','uplinkChunkSize'], ['sc_max_each_post_bytes','scMaxEachPostBytes'],
    ['sc_min_posts_interval_ms','scMinPostsIntervalMs'],
  ]) {
    const value = pick(snake,camel);
    const v = typeof value === 'number' && Number.isSafeInteger(value) ? String(value) : value;
    if (typeof v !== 'string' || !/^\d{1,9}(?:-\d{1,9})?$/.test(v)) continue;
    const [lo,hi=lo] = v.split('-').map(Number);
    if (hi >= lo) transport[snake] = v;
  }
  for (const [snake, camel] of [
    ['session_placement','sessionPlacement'], ['session_key','sessionKey'], ['session_table','sessionTable'],
    ['seq_placement','seqPlacement'], ['seq_key','seqKey'],
    ['uplink_data_placement','uplinkDataPlacement'], ['uplink_data_key','uplinkDataKey'],
    ['uplink_http_method','uplinkHTTPMethod'], ['x_padding_placement','xPaddingPlacement'],
    ['x_padding_key','xPaddingKey'], ['x_padding_header','xPaddingHeader'], ['x_padding_method','xPaddingMethod'],
  ]) {
    const v = pick(snake,camel);
    if (typeof v === 'string' && v.length && v.length <= 1024 && !/[\r\n\u0000]/.test(v)) transport[snake] = v;
  }
  for (const [snake, camel] of [['no_grpc_header','noGRPCHeader'],['x_padding_obfs_mode','xPaddingObfsMode']]) {
    const v = pick(snake,camel);
    if (v === true || v === false) transport[snake] = v;
    else if (v === 'true' || v === 'false') transport[snake] = v === 'true';
  }
  // HTTP headers are string or string-list values in badoption.HTTPHeader.
  const headers = pick('headers','headers');
  if (headers && typeof headers === 'object' && !Array.isArray(headers)) {
    const valid = Object.entries(headers).filter(([k,v]) => /^[!#$%&'*+.^_`|~0-9A-Za-z-]+$/.test(k) &&
      (typeof v === 'string' ? !/[\r\n\u0000]/.test(v) :
        Array.isArray(v) && v.every(s => typeof s === 'string' && !/[\r\n\u0000]/.test(s))));
    if (valid.length) transport.headers = Object.fromEntries(valid);
  }
  const xmux = normalizeXmuxOptions(pick('xmux','xmux'));
  if (xmux) transport.xmux = xmux;
}

function parseVlessUri(link, extended = false) {
  const uri = new URL(link);
  if (uri.protocol !== 'vless:') throw new Error('INVALID_VLESS_URI');
  const query = uri.searchParams;
  const server = uri.hostname.startsWith('[') && uri.hostname.endsWith(']')
    ? uri.hostname.slice(1, -1)
    : uri.hostname;
  const tag = decodeURIComponent(uri.hash.slice(1)) || server;
  const node = {
    type: 'vless',
    tag,
    server,
    server_port: Number(uri.port || 443),
    uuid: decodeURIComponent(uri.username),
  };

  const flow = query.get('flow');
  if (flow === 'xtls-rprx-vision' || flow === 'xtls-rprx-vision-udp443') node.flow = 'xtls-rprx-vision';
  else if (flow) return null;
  if (flow === 'xtls-rprx-vision-udp443') node.packet_encoding = 'xudp';
  if (query.has('encryption')) node.encryption = query.get('encryption');

  const security = query.get('security');
  if (security === 'tls' || security === 'reality') {
    node.tls = { enabled: true };
    if (query.has('sni')) node.tls.server_name = query.get('sni');
    if (query.has('fp')) node.tls.utls = { enabled: true, fingerprint: query.get('fp') };
    if (query.has('alpn')) node.tls.alpn = query.get('alpn').split(',');
    if (security === 'reality') {
      if (!query.get('pbk')) return null;
      node.tls.reality = { enabled: true, public_key: query.get('pbk') };
      if (query.has('sid')) node.tls.reality.short_id = query.get('sid');
      // Preserve an explicit REALITY preference from URI subscriptions.
      if (query.has('key_share')) {
        const keyShare = query.get('key_share');
        if (!['hybrid', 'classical'].includes(keyShare)) return null;
        node.tls.reality.key_share = keyShare;
      }
    }
  } else if (security && security !== 'none') {
    return null;
  }

  if (extended && query.has('fm')) {
    try {
      const raw = query.get('fm');
      if (raw.length <= 32768) {
        const mask = copyExtendedFinalMask(JSON.parse(raw));
        if (mask) node.sourceFinalMaskExt = mask;
      }
    } catch (_) { /* Malformed optional mask is not emitted. */ }
  }

  const rawType = (query.get('type') || 'tcp').toLowerCase();
  const transportType = rawType === 'splithttp' ? 'xhttp' : rawType;
  if (transportType === 'ws') {
    node.transport = { type: 'ws', path: query.get('path') || '/' };
    const host = query.get('host');
    if (host) node.transport.headers = { Host: host };
  } else if (transportType === 'grpc') {
    node.transport = { type: 'grpc', service_name: query.get('serviceName') || '' };
  } else if (transportType === 'xhttp') {
    node.transport = { type: 'xhttp' };
    for (const key of ['path', 'host', 'mode']) if (query.has(key)) node.transport[key] = query.get(key);
    if (extended) importXhttpExtra(node.transport, Object.fromEntries(query), undefined);
    if (query.has('extra')) {
      try {
        const extra = JSON.parse(query.get('extra'));
        if (extended && (extra?.downloadSettings || extra?.download_settings)) delete node.sourceFinalMaskExt;
        if (extended) importXhttpExtra(node.transport, Object.fromEntries(query), extra);
        const xmux = extra?.xmux;
        if (!extended && xmux && typeof xmux === 'object' && !Array.isArray(xmux)) {
          const normalized = normalizeXmuxOptions(xmux);
          if (normalized) {
            if (!normalized.max_connections && !normalized.max_concurrency) normalized.max_connections = '3-3';
            node.transport.xmux = normalized;
          }
        }
      } catch (_) {
        // Ignore malformed optional XHTTP extra; the required transport fields remain usable.
      }
    }
  } else if (transportType !== 'tcp') {
    return null;
  }
  return node;
}

function parseTrojanUri(link) {
  const uri = new URL(link);
  if (uri.protocol !== 'trojan:') throw new Error('INVALID_TROJAN_URI');
  const server = normalizeServerHost(uri.hostname);
  const port = Number(uri.port || 443);
  const password = decodeURIComponent(uri.username);
  if (!server || !Number.isInteger(port) || port < 1 || port > 65535 || !password || /[\r\n]/.test(password)) {
    throw new Error('INVALID_TROJAN_NODE');
  }
  const query = uri.searchParams;
  const tag = decodeURIComponent(uri.hash.slice(1)) || server;
  const node = { type: 'trojan', tag, server, server_port: port, password };
  if (query.get('security') !== 'none') {
    node.tls = { enabled: true };
    const serverName = query.get('sni') || query.get('peer');
    if (serverName) node.tls.server_name = serverName;
    if (query.has('fp')) node.tls.utls = { enabled: true, fingerprint: query.get('fp') };
    if (query.has('alpn')) node.tls.alpn = query.get('alpn').split(',');
    if (['1', 'true'].includes(String(query.get('allowInsecure')).toLowerCase())) node.tls.insecure = true;
  }
  const type = query.get('type') || 'tcp';
  if (type === 'ws') {
    node.transport = { type: 'ws' };
    if (query.has('path')) node.transport.path = query.get('path');
    if (query.has('host')) node.transport.headers = { Host: query.get('host') };
  } else if (type === 'grpc') {
    node.transport = { type: 'grpc', service_name: query.get('serviceName') || '' };
  } else if (type === 'xhttp') {
    node.transport = { type: 'xhttp' };
    for (const key of ['path', 'host', 'mode']) if (query.has(key)) node.transport[key] = query.get(key);
  } else if (type !== 'tcp') {
    return null;
  }
  return node;
}

function cleanArchiveTrojanNode(source, index) {
  if (!source || source.type !== 'trojan') return null;
  const server = normalizeServerHost(source.server);
  const port = Number(source.server_port);
  const password = String(source.password || '');
  if (!server || !Number.isInteger(port) || port < 1 || port > 65535 || !password || /[\r\n]/.test(password)) return null;
  const node = structuredClone(source);
  node.server = server;
  node.server_port = port;
  node.tag = String(source.tag || `Trojan ${index}`).trim().slice(0, 150) || `Trojan ${index}`;
  return node;
}


// Only trust an explicit provider routing association, never infer fallback
// from a suffix, shared IP, country, or subscription ordering.
function explicitProviderPair(doc) {
  const outbounds = doc?.outbounds;
  const title = typeof doc?.remarks === 'string' ? doc.remarks.trim() : '';
  if (!title || !Array.isArray(outbounds) || !Array.isArray(doc?.routing?.balancers)) return null;
  if (/(?:авто\s+выбор|осталось\s+трафика|белые\s+списки\s+ниже|remaining\s+traffic)/i.test(title)) return null;
  const leaves = outbounds.filter(n => n?.protocol === 'vless' || n?.protocol === 'trojan' || n?.type === 'vless' || n?.type === 'trojan');
  if (leaves.length !== 2 || leaves.some(n => n.protocol !== 'vless' ||
      n.settings?.vnext?.length !== 1 || n.settings.vnext[0].users?.length !== 1)) return null;
  const matching = doc.routing.balancers.filter(b => b?.strategy?.type === 'leastLoad' &&
    Array.isArray(b.selector) && b.selector.length === 1 && typeof b.selector[0] === 'string' &&
    typeof b.fallbackTag === 'string' && b.fallbackTag !== b.selector[0] &&
    Array.isArray(doc.routing.rules) && doc.routing.rules.some(r => r?.balancerTag === b.tag));
  if (matching.length !== 1) return null;
  const b = matching[0];
  const primary = leaves.findIndex(n => n.tag === b.selector[0]);
  const backup = leaves.findIndex(n => n.tag === b.fallbackTag);
  if (primary < 0 || backup < 0 || primary === backup) return null;
  return { title, primaryIndex: primary, backupIndex: backup };
}

function sourceNodesFromJson(parsed, extended = false, dedup = false, pairRegistry = null, catalog = null) {
  const nodes = [];
  const metadata = new Map();
  let ordinal = 0;
  const append = (target,node,raw) => { target.push(node); if(catalog) metadata.set(node,{ordinal:ordinal++,raw,sourceTag:raw.tag||node.tag}); };
  const visit = (entry, profileLabel = '', target = nodes) => {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) return;
    if (entry.type === 'vless' || entry.type === 'trojan') {
      append(target,entry,entry);
      return;
    }
    const stream = entry.streamSettings || {};
    const nodeLabel = profileLabel && (entry.tag === 'proxy' || !entry.tag)
      ? profileLabel : (entry.tag || profileLabel || 'Xray');
    const addTls = (node) => {
      const security = stream.security;
      if (security !== 'reality' && security !== 'tls') return;
      const settings = security === 'reality' ? (stream.realitySettings || {}) : (stream.tlsSettings || {});
      node.tls = { enabled: true };
      if (settings.serverName) node.tls.server_name = settings.serverName;
      if (settings.fingerprint) node.tls.utls = { enabled: true, fingerprint: settings.fingerprint };
      if (Array.isArray(settings.alpn)) node.tls.alpn = settings.alpn;
      if (security === 'reality') {
        node.tls.reality = { enabled: true, public_key: settings.publicKey || settings.public_key };
        if (settings.shortId !== undefined) node.tls.reality.short_id = settings.shortId;
      }
    };
    const addTransport = (node) => {
      const network = String(stream.network || 'tcp').toLowerCase();
      if (network === 'tcp') return;
      if (network === 'ws') {
        const ws = stream.wsSettings || {};
        node.transport = { type: 'ws', path: ws.path || '/' };
        if (ws.headers) node.transport.headers = ws.headers;
      } else if (network === 'grpc') {
        node.transport = { type: 'grpc', service_name: stream.grpcSettings?.serviceName || '' };
      } else if (network === 'xhttp' || network === 'splithttp') {
        const xh = stream.xhttpSettings || stream.splithttpSettings || {};
        node.transport = { type: 'xhttp' };
        if (xh.path) node.transport.path = xh.path;
        if (xh.host) node.transport.host = xh.host;
        if (xh.mode) node.transport.mode = xh.mode;
        let extra = xh.extra;
        if (typeof extra === 'string') {
          try { extra = JSON.parse(extra); } catch (_) { extra = null; }
        }
        if (extra?.xmux && typeof extra.xmux === 'object') node.transport.xmux = extra.xmux;
        if (extended) importXhttpExtra(node.transport, xh, extra);
      } else {
        node.transport = { type: network };
      }
    };
    if (entry.protocol === 'vless' && Array.isArray(entry.settings?.vnext)) {
      for (const endpoint of entry.settings.vnext) {
        for (const user of endpoint.users || []) {
          const node = {
            type: 'vless', tag: nodeLabel,
            server: endpoint.address, server_port: endpoint.port, uuid: user.id,
          };
          if (user.flow) node.flow = user.flow;
          if (user.encryption) node.encryption = user.encryption;
          addTls(node);
          addTransport(node);
          if (extended && stream.finalmask && !((stream.xhttpSettings || stream.splithttpSettings)?.downloadSettings) && !((stream.xhttpSettings || stream.splithttpSettings)?.extra?.downloadSettings)) {
            const ext = copyExtendedFinalMask(stream.finalmask);
            if (ext) node.sourceFinalMaskExt = ext;
          }
          const masks = stream.finalmask?.tcp;
          if (Array.isArray(masks) && masks.length === 1 && masks[0]?.type === 'fragment') {
            const mask = normalizeSourceFinalMask(masks[0].settings);
            if (mask) node.sourceFinalMask = mask;
          }
          append(target,node,{...entry,settings:{...entry.settings,vnext:[{...endpoint,users:[user]}]}});
        }
      }
      return;
    }
    if (entry.protocol === 'trojan' && Array.isArray(entry.settings?.servers)) {
      for (const endpoint of entry.settings.servers) {
        const node = {
          type: 'trojan', tag: nodeLabel, server: endpoint.address,
          server_port: endpoint.port, password: endpoint.password,
        };
        addTls(node);
        addTransport(node);
        append(target,node,{...entry,settings:{...entry.settings,servers:[endpoint]}});
      }
      return;
    }
    if(catalog && (entry.type||entry.protocol) && !['selector','urltest','direct','block','dns','freedom','blackhole','loopback'].includes(entry.type||entry.protocol)) {
      const ep=entry.settings?.vnext?.[0]||entry.settings?.servers?.[0]||{};
      catalog.push({ordinal:ordinal++,raw:entry,sourceTag:entry.tag||profileLabel,node:{type:entry.type||entry.protocol,tag:entry.tag||profileLabel,server:entry.server||ep.address,server_port:entry.server_port||ep.port},legacy:false}); return;
    }
    if (Array.isArray(entry.outbounds)) {
      for (const outbound of entry.outbounds) visit(outbound, entry.remarks || entry.tag || profileLabel, target);
    } else if (Array.isArray(entry.nodes)) {
      for (const node of entry.nodes) visit(node, entry.remarks || entry.tag || profileLabel, target);
    }
  };
  const docs = Array.isArray(parsed) ? parsed : [parsed];
  // A sing-box JSON subscription is not an Xray profile collection. Preserve
  // its historical order, tags and duplicate behavior exactly.
  const xray = docs.some((doc) => doc && (
    doc.protocol === 'vless' || doc.protocol === 'trojan' ||
    (Array.isArray(doc.outbounds) && doc.outbounds.some((outbound) =>
      outbound?.protocol === 'vless' || outbound?.protocol === 'trojan'))
  ));
  if (!xray) {
    for (const doc of docs) visit(doc);
    if(catalog) for(const node of nodes) catalog.push({...metadata.get(node),node,legacy:true});
    return nodes;
  }

  // Happ provides one Xray config per real node, and may additionally
  // provide composite profiles with `free`, `paid`, etc. as nested outbound
  // tags. Those composite outbounds are often copies of standalone profiles.
  // Prefer the standalone profile's `remarks` even when a composite appears
  // earlier in the source. A truly new composite-only variant is still kept.
  const candidates = [];
  const explicitPairs = [];
  for (const [profileIndex,doc] of docs.entries()) {
    const extracted = [];
    visit(doc, '', extracted);
    const standalone = extracted.length === 1;
    const pair = pairRegistry && extracted.length === 2 ? explicitProviderPair(doc) : null;
    if (pair) explicitPairs.push(pair);
    for (const [itemIndex,item] of extracted.entries()) {
      const source = structuredClone(item);
      if (standalone && typeof doc?.remarks === 'string' && doc.remarks.trim()) {
        source.tag = doc.remarks.trim();
      }
      candidates.push({ source, meta:metadata.get(item), standalone, providerID:standalone?csProviderID(doc):null, profileMeta:catalog?Object.fromEntries(Object.entries(doc||{}).filter(([k])=>!['outbounds','nodes'].includes(k))):null, profileTitle: String(doc?.remarks || '').trim(),
        profileIndex, pair, pairRole: pair ? (itemIndex === pair.primaryIndex ? 'primary' : 'backup') : null });
    }
  }
  // Resolve fallback aliases only after the named standalone profiles.
  const fallbackTag = /^(?:fb(?:[-_ ]*\d*)|fallback(?:[-_ ]*\d+)?)(?:\s+#\d+)?$/i;
  candidates.sort((a, b) => Number(fallbackTag.test(a.source.tag)) - Number(fallbackTag.test(b.source.tag)) ||
    Number(b.standalone) - Number(a.standalone));
  // In Xray composite profiles the outbound tag is an internal selector name
  // (free-2, paid, proxy), NOT the user-facing name of the underlying node.
  // Match orphan variants against standalone node names by endpoint and
  // credentials, deliberately excluding transport, port, SNI, REALITY and flow.
  // Those properties are still part of the full deduplication fingerprint.
  const internalXrayTag = /^(?:free|paid|proxy)(?:[-_ ]?\d+)?(?:\s+#\d+)?$/i;
  const compositeTitle = /(?:авто\s+выбор|осталось\s+трафика|белые\s+списки\s+ниже|remaining\s+traffic)/i;
  const identity = (node) => [
    node.type, node.server.toLowerCase(), node.uuid || node.password || '',
  ].join('|');
  const knownNames = new Map();
  const knownFingerprints = new Map();
  const knownFingerprintNames = new Map();
  const seenStandalone = new Set();
  for (let index = 0; index < candidates.length; index += 1) {
    const { source, meta, standalone, providerID, profileMeta, profileTitle, profileIndex, pair, pairRole } = candidates[index];
    const normalized = source.type === 'vless'
      ? cleanVlessNode(source, index + 1, extended)
      : cleanArchiveTrojanNode(source, index + 1);
    const record={...meta,node:normalized||source,legacy:false,profileTitle,providerID,profileMeta,profileIndex,
      ...(pair?{logicalName:pair.title,fallbackRole:pairRole,pairRef:pair}: {})};
    if(catalog) catalog.push(record);
    if (!normalized) continue;
    // Fingerprint includes normalized transport, TLS/REALITY, SNI,
    // encryption and credentials, but excludes display tag and timeout.
    // Happ's standalone profiles are primary. Composite profiles also
    // contain named outbound references (free/paid), which the user wants
    // to see as separate, numbered selectable entries even if they point
    // to the exact same technical connection.
    // Keep pre-FinalMask naming/dedup semantics for source profiles.
    const { sourceFinalMask: _mask, sourceFinalMaskExt: _ext, ...connection } = normalized;
    const fingerprint = createArchiveFingerprint(connection);
    const isFallback = fallbackTag.test(normalized.tag);
    const standaloneKey = dedup
      ? JSON.stringify([normalized.tag.toLocaleLowerCase('ru-RU'), createArchiveFingerprint(normalized)])
      : fingerprint;
    if (standalone && seenStandalone.has(standaloneKey) && !isFallback) {record.reason='provider_duplicate';continue;}

    const family = identity(normalized);
    if (isFallback) {
      // Never infer a country or pool from a shared IP alone. A full
      // fingerprint, matching SNI within the authenticated endpoint family,
      // an explicit named parent profile, or an unambiguous family is needed.
      const uniqueName = (names) => {
        const unique = [...new Set(names)];
        return unique.length === 1 ? unique[0] : undefined;
      };
      const peers = knownNames.get(family) || [];
      const sni = normalized.tls?.server_name?.toLowerCase();
      const exact = uniqueName(knownFingerprintNames.get(fingerprint) || []);
      const matchingSni = sni ? uniqueName(peers.filter(peer => peer.sni === sni).map(peer => peer.name)) : undefined;
      const namedParent = profileTitle && !compositeTitle.test(profileTitle) &&
        !internalXrayTag.test(profileTitle) && !fallbackTag.test(profileTitle) ? profileTitle : undefined;
      normalized.tag = exact || matchingSni || namedParent || uniqueName(peers.map(peer => peer.name)) ||
        ('VLESS · ' + normalized.server + (sni ? ' · ' + sni : ''));
    } else if (standalone && !internalXrayTag.test(normalized.tag)) {
      seenStandalone.add(standaloneKey);
      if (!knownFingerprints.has(fingerprint)) knownFingerprints.set(fingerprint, normalized.tag);
      if (!knownFingerprintNames.has(fingerprint)) knownFingerprintNames.set(fingerprint, new Set());
      knownFingerprintNames.get(fingerprint).add(normalized.tag);
      if (!knownNames.has(family)) knownNames.set(family, []);
      knownNames.get(family).push({
        name: normalized.tag, port: normalized.server_port,
        sni: normalized.tls?.server_name?.toLowerCase(),
        transport: normalized.transport?.type || 'tcp',
        flow: normalized.flow || '',
      });
    } else if (!standalone && internalXrayTag.test(normalized.tag)) {
      // First use the canonical name for the identical connection. Only if
      // the full transport/SNI fingerprint differs do we resolve by endpoint
      // and authentication to preserve additional technical variants.
      const exactName = knownFingerprints.get(fingerprint);
      const peers = knownNames.get(family) || [];
      const match = peers.map((peer) => ({
        peer,
        score: Number(peer.port === normalized.server_port) * 4 +
          Number(peer.transport === (normalized.transport?.type || 'tcp')) * 2 +
          Number(peer.flow === (normalized.flow || '')),
      })).sort((a, b) => b.score - a.score)[0]?.peer;
      if (exactName) normalized.tag = exactName;
      else if (match) normalized.tag = match.name;
      else if (profileTitle && !compositeTitle.test(profileTitle) &&
          !internalXrayTag.test(profileTitle)) normalized.tag = profileTitle;
      else normalized.tag = (normalized.type === 'trojan' ? 'Trojan' : 'VLESS') +
        ' · ' + normalized.server;
    }
    // Capture the provider-facing name before assigning internal unique tags.
    record.displayName=normalized.tag;
    nodes.push(normalized); record.legacy=true;
    if(pair) {record.logicalName=pair.title;record.fallbackRole=pairRole;record.pairRef=pair;}
    if (pair && normalized.type === 'vless') pair[pairRole] = normalized;
  }

  // Happ composite references and genuinely different connection variants
  // share the real source name and are numbered from #1, even when their
  // connection parameters are identical. Unique names stay unchanged.
  const counts = new Map();
  for (const node of nodes) {
    const key = node.tag.toLocaleLowerCase('ru-RU');
    counts.set(key, (counts.get(key) || 0) + 1);
  }
  const sequence = new Map();
  for (const node of nodes) {
    const key = node.tag.toLocaleLowerCase('ru-RU');
    if (counts.get(key) < 2) continue;
    const number = (sequence.get(key) || 0) + 1;
    sequence.set(key, number);
    node.tag = node.tag.slice(0, 145) + ' #' + number;
  }
  if (pairRegistry) for (const pair of explicitPairs) {
    if (pair.primary && pair.backup) pairRegistry.push({ name: pair.title, primary: pair.primary.tag, backup: pair.backup.tag });
  }
  return nodes;
}

function parseArchiveSubscription(input) {
  let raw = String(input || '').trim();
  if (!raw) throw new Error('EMPTY_SUBSCRIPTION');
  let parsed;
  try { parsed = JSON.parse(raw); } catch (_) { parsed = undefined; }
  let sourceNodes;
  if (parsed !== undefined) {
    sourceNodes = sourceNodesFromJson(parsed);
    if (!Array.isArray(sourceNodes)) throw new Error('UNSUPPORTED_SUBSCRIPTION');
  } else {
    if (!/(?:vless|trojan):\/\//i.test(raw) && !raw.includes('\n')) {
      try {
        const decoded = Buffer.from(raw.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8');
        if (/(?:vless|trojan):\/\//i.test(decoded)) raw = decoded;
      } catch (_) { /* The format check below reports unsupported input. */ }
    }
    const links = raw.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
    if (!links.length || links.some((line) => !/^[a-z][a-z0-9+.-]*:\/\//i.test(line))) throw new Error('UNSUPPORTED_SUBSCRIPTION');
    sourceNodes = links.map((line, index) => {
      try {
        if (line.startsWith('vless://')) return parseVlessUri(line);
        if (line.startsWith('trojan://')) return parseTrojanUri(line);
      } catch (_) { return null; }
      return null;
    });
  }
  const nodes = [];
  for (let index = 0; index < sourceNodes.length; index += 1) {
    const source = sourceNodes[index];
    const node = source?.type === 'vless'
      ? cleanVlessNode(source, index + 1)
      : cleanArchiveTrojanNode(source, index + 1);
    if (node) nodes.push(node);
  }
  if (!nodes.length) throw new Error('NO_COMPATIBLE_ARCHIVE_NODES');
  return nodes;
}

function parseSubscription(input, extended = false, dedup = false, pairRegistry = null, catalog = null) {
  let raw = String(input || '').trim();
  if (!raw) throw new Error('EMPTY_SUBSCRIPTION');

  let parsed;
  try { parsed = JSON.parse(raw); } catch (_) { parsed = undefined; }
  let sourceNodes;
  if (parsed !== undefined) {
    sourceNodes = sourceNodesFromJson(parsed, extended, dedup, pairRegistry, catalog);
    if (!Array.isArray(sourceNodes)) throw new Error('UNSUPPORTED_SUBSCRIPTION');
  } else {
    if (!raw.includes('vless://') && !raw.includes('\n')) {
      try {
        const decoded = Buffer.from(raw.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8');
        if (decoded.includes('vless://') || (catalog && /^[a-z][a-z0-9+.-]*:\/\//i.test(decoded.trim()))) raw = decoded;
      } catch (_) { /* Keep the original payload; validation below reports the format. */ }
    }
    const links = raw.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
    if (!links.length || links.some((line) => !/^[a-z][a-z0-9+.-]*:\/\//i.test(line))) throw new Error('UNSUPPORTED_SUBSCRIPTION');
    sourceNodes=[];
    for(const [ordinal,line] of links.entries()) {
      let node=null; const vless=line.startsWith('vless://');
      if(vless){try{node=parseVlessUri(line,extended)}catch(_){} sourceNodes.push(node);}
      else if(catalog&&line.startsWith('trojan://')){try{node=parseTrojanUri(line)}catch(_){}}
      if(catalog){let display=node; if(!display){const type=line.split('://')[0];try{const u=new URL(line);display={type,tag:decodeURIComponent(u.hash.slice(1))||type,server:u.hostname,server_port:Number(u.port)||undefined}}catch(_){display={type,tag:type}}}
      let source={uri:line};try{const u=new URL(line);source={uri:line,scheme:u.protocol,server:u.hostname,port:u.port,parameters:Object.fromEntries(u.searchParams)};}catch(_){}
      catalog.push({ordinal,node:display,sourceTag:display.tag,raw:source,legacy:vless});}
    }
  }

  const nodes = [];
  const records=catalog?new Map(catalog.filter(r=>r.node).map(r=>[r.node,r])):null;
  for (let index = 0; index < sourceNodes.length; index += 1) {
    const node = cleanVlessNode(sourceNodes[index], index + 1, extended);
    if (node) {nodes.push(node);if(records?.has(sourceNodes[index]))records.get(sourceNodes[index]).normalized=node;}
  }
  if(catalog)for(const r of catalog)if(!r.normalized)r.normalized=cleanVlessNode(r.node,(r.ordinal||0)+1,extended);
  if (!nodes.length && !catalog) throw new Error('NO_COMPATIBLE_VLESS_NODES');
  return nodes;
}


// CS-01: catalog, persisted policy and graph-input decisions are separate.
// The legacy parser output order and eligibility remain the defaults.
function csRegex(value) {
  if(value.length>128 || /\\[1-9]|\(\?|\)[*+?{]/.test(value) ||
     (value.match(/[*+]/g)||[]).length>2 || (value.match(/\{/g)||[]).length>3 ||
     [...value.matchAll(/\{(\d+)(?:,(\d*))?\}/g)].some(m=>+m[1]>64||(m[2]!==undefined&&(!m[2]||+m[2]>64)))) throw Error('CS01_INVALID_REGEX');
  try{return new RegExp(value,'iu')}catch(_){throw Error('CS01_INVALID_REGEX')}
}
function csRule(rule, alias=false) {
  const val=String(rule.value||'').trim(), kind=rule.match||'contains';
  if(!val||val.length>512)throw Error('CS01_INVALID_RULE');
  if(kind==='regex'){const re=csRegex(val);return s=>re.test(String(s||'').slice(0,512));}
  if(kind==='range'){const m=val.match(/^(\d{1,5})(?:\s*[-–]\s*(\d{1,5}))?$/);if(!m||+m[1]<1||+(m[2]||m[1])>65535||+m[1]>+(m[2]||m[1]))throw Error('CS01_INVALID_PORT_RANGE');return s=>+s>=+m[1]&&+s<=+(m[2]||m[1]);}
  const v=val.toLocaleLowerCase('ru-RU');
  if(!['contains','exact','prefix','suffix'].includes(kind))throw Error('CS01_INVALID_RULE');
  return s=>{const a=String(s||'').toLocaleLowerCase('ru-RU');switch(kind){case'exact':return a===v;case'prefix':return a.startsWith(v);case'suffix':return a.endsWith(v);default:return alias?nameMatches(a,[v]):a.includes(v);}};
}
function csRedact(value,key='') {
  if(/^(id|key|user|username|uri|sid|auth|authstr)$/i.test(key)||/uuid|password|passwd|token|secret|credential|authorization|cookie|private.?key|short.?id|psk|encryption|session.?key|uplink.?data.?key|padding.?key|access.?key|api.?key|auth.?key|client.?secret|pre.?shared.?key/i.test(key))return '•••';
  if(key.toLowerCase()==='headers'&&value&&typeof value==='object')return Object.fromEntries(Object.keys(value).map(k=>[k,k.toLowerCase()==='host'?String(value[k]).slice(0,253):'•••']));
  if(Array.isArray(value))return value.map(x=>csRedact(x,key));
  if(value&&typeof value==='object')return Object.fromEntries(Object.entries(value).map(([k,v])=>[k,csRedact(v,k)]));
  if(typeof value==='string')return value.replace(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi,'•••').replace(/([a-z][a-z0-9+.-]*:\/\/)[^/\s@]+@/gi,'$1•••@').replace(/([?&](?:token|key|auth|password|secret|id)=)[^&#\s]+/gi,'$1•••').slice(0,8192);
  return value;
}
const CS_PROVIDER_ID_KEYS=['node_id','nodeId','provider_id','providerId','server_id','serverId','profile_id','profileId','id'];
function csProviderID(obj){
  if(!obj||typeof obj!=='object')return null;
  for(const k of CS_PROVIDER_ID_KEYS){const value=obj[k];if((typeof value==='string'&&value.trim())||typeof value==='number')return sha256(k+':'+String(value));}
  return null;
}
// Canonical technical source retains unknown fields and nested array order.
// Only provider presentation/identity fields are removed; Xray routing/DNS
// are profile-level metadata and never enter this outbound document.
function csCanonicalSource(record) {
  const raw=record.raw||record.normalized||record.node||{};
  let identity;
  if(typeof raw.uri==='string'){
    try{const u=new URL(raw.uri);identity={protocol:u.protocol,username:u.username,password:u.password,hostname:u.hostname,port:u.port,path:u.pathname,query:[...u.searchParams].sort((a,b)=>JSON.stringify(a).localeCompare(JSON.stringify(b)))}}catch(_){identity={uri:raw.uri.split('#')[0]}}
  }else{
    identity=structuredClone(raw);
    for(const key of ['tag','name','remarks','displayName','display_name',...CS_PROVIDER_ID_KEYS])delete identity[key];
  }
  return canonicalize(identity);
}
function csFingerprint(record) { return sha256(JSON.stringify(csCanonicalSource(record))); }
// Catalog-only aliases. Never modify normalized executable tags or graph
// fallback selection merely to repair how a provider connection is displayed.
function csFallbackAlias(name){
  return /^(?:fb|fallback)(?:[-_ ]*\d*|\s+#\d+)(?:\s+#\d+)?$/i.test(String(name||'').trim());
}
function csLogicalFamily(r){
  const n=r.normalized||r.node;
  if(!n||!n.server||!(n.uuid||n.password))return null;
  return sha256(JSON.stringify(['family',n.type,n.server,n.uuid||n.password,String(r.displayName||n.tag||r.sourceTag||'').toLocaleLowerCase('ru-RU')]));
}
function csCountry(r) {
  for(const source of [r.raw,r.profileMeta])if(source&&typeof source==='object'){
    const c=source.country||source.country_code||source.countryCode||source.location?.country;
    if(typeof c==='string'&&c.trim()&&c.length<=64)return csRedact(c.trim());
  }
  const flag=String(r.normalized?.tag||r.node?.tag||'').match(/^[\u{1F1E6}-\u{1F1FF}]{2}/u);
  return flag?.[0]||null;
}
function csFeatures(r,n) {
  const raw=r.raw||{}, stream=raw.streamSettings||{}, p=raw.parameters||{};
  const values=[];
  if(n.flow||p.flow)values.push('Vision');
  if(n.sourceFinalMask||n.sourceFinalMaskExt||stream.finalmask||raw.sourceFinalMask||raw.sourceFinalMaskExt||p.finalmask)values.push('FinalMask');
  if(n.transport?.xmux||stream.xhttpSettings?.extra?.xmux||stream.splithttpSettings?.extra?.xmux||p.xmux)values.push('XMUX');
  if(n.transport?.mode)values.push(n.transport.mode);
  if(n.tls?.reality?.key_share)values.push(n.tls.reality.key_share);
  if(n.tls?.record_fragment)values.push('Record fragment');
  return values.map(v=>csRedact(String(v)));
}
// SourceSnapshot -> ProcessedCatalog/GeneratorInput. No graph construction here.

function cs2AggregateSnapshot(raw,options){
  let input; try{input=JSON.parse(raw)}catch(_){return null;}
  if(!input||Array.isArray(input)||!Object.hasOwn(input,'cs2_sources'))return null;
  const sources=input.cs2_sources;
  if(!Array.isArray(sources)||sources.length<2||sources.length>8)throw Error('CS2_SOURCE_COUNT');
  const ids=new Set(), records=[],pairs=[],legacy=[],byNode=new Map(),profiles=[],profileDocuments={};
  for(const source of sources){
    if(typeof source?.id!=='string'||!/^[a-zA-Z0-9_-]{1,100}$/.test(source.id)||ids.has(source.id)||typeof source.body!=='string')throw Error('CS2_SOURCE_INVALID');
    ids.add(source.id);
    const prefix=source.id+':';
    let nested;try{nested=JSON.parse(source.body)}catch(_){}
    if(nested&&Object.hasOwn(nested,'cs2_sources'))throw Error('CS2_SOURCE_NESTED');
    const child=csSourceSnapshot(source.body,options);
    if(!child.legacy.some(n=>n.server!=='0.0.0.0'))throw Error('CS2_SOURCE_EMPTY');
    const map=new Map(child.records.map(r=>[r.id,prefix+r.id]));
    for(const record of child.records){
      record.id=map.get(record.id);
      record.aggregateSourceID=source.id;
      record.profileID=prefix+record.profileID;
      if(record.occurrenceMatch)record.occurrenceMatch=sha256(prefix+record.occurrenceMatch);
      const provider=record.providerID||csProviderID(record.raw);
      if(provider)record.providerID=sha256(prefix+provider);
      if(record.logicalIdentity)record.logicalIdentity=sha256(prefix+record.logicalIdentity);
      records.push(record);
    }
    for(const profile of child.profiles){
      const id=prefix+profile.id;
      profiles.push({...profile,id,aggregateSourceID:source.id,providerIdentity:profile.providerIdentity?sha256(prefix+profile.providerIdentity):null,titleTemplate:sha256(prefix+profile.titleTemplate),memberIDs:profile.memberIDs.map(id=>map.get(id))});
      profileDocuments[id]=child.profileDocuments[profile.id];
    }
    legacy.push(...child.legacy);pairs.push(...child.pairs);
    for(const [node,record] of child.byNode)byNode.set(node,record);
  }
  return {records,pairs,legacy,byNode,profiles,profileDocuments};
}

function csSourceSnapshot(raw,options){
  const aggregate=cs2AggregateSnapshot(raw,options);if(aggregate)return aggregate;
  const records=[], pairs=[];const legacy=parseSubscription(raw,options.finalMaskExtended===true,options.dedup===true,pairs,records);
  records.sort((a,b)=>(a.ordinal||0)-(b.ordinal||0));
  const counts=new Map(), same=new Map(), seq=new Map();
  for(const r of records){
    const n=r.normalized||r.node||{};r.fingerprint=csFingerprint(r);
    r.fullKey=r.fingerprint+':'+sha256(JSON.stringify([r.sourceTag||n.tag||'',r.profileTitle||'']));
    counts.set(r.fingerprint,(counts.get(r.fingerprint)||0)+1);same.set(r.fullKey,(same.get(r.fullKey)||0)+1);
  }
  const explicitGroups=new Map();
  for(const r of records)if(r.pairRef){if(!explicitGroups.has(r.pairRef))explicitGroups.set(r.pairRef,[]);explicitGroups.get(r.pairRef).push(r);}
  for(const [pair,members] of explicitGroups)if(members.length===2){
    const profileID=csProviderID(members[0].profileMeta);
    const key=sha256(JSON.stringify(['fallback',profileID||pair.title,profileID?[]:members.map(r=>csLogicalFamily(r)||r.fingerprint).sort()]));
    for(const r of members)r.logicalIdentity=key;
  }
  let rawHash;
  const byNode=new Map();
  for(const r of records){
    const n=r.normalized||r.node||{}, occurrence=(seq.get(r.fullKey)||0)+1;seq.set(r.fullKey,occurrence);
    r.id=counts.get(r.fingerprint)===1?r.fingerprint:r.fullKey;
    if(same.get(r.fullKey)>1){rawHash??=sha256(raw);r.id+=':'+occurrence+':'+rawHash;}
    if(r.normalized)byNode.set(r.normalized,r);
  }
  // Presentation-only provider profile projection. All original occurrences
  // remain in records and the legacy generator receives the identical input.
  let docs=[]; try { const value=JSON.parse(raw); docs=Array.isArray(value)?value:[value]; } catch (_) {}
  const profiles=[], profileDocuments={};
  const profileSequences=new Map();
  // These are match descriptors, not persistent IDs. Swift owns UUIDs.
  const profileTemplate=(title,kind)=>kind==='information'
    ? title.replace(/\d+(?:[.,]\d+)?\s*(?:[KMGT]i?B|[КМГТ]Б|байт(?:а|ов)?|%)/giu,'<quota>').trim().toLocaleLowerCase('ru-RU')
    : title.trim().toLocaleLowerCase('ru-RU');
  const memberSignature=members=>sha256(JSON.stringify(members.map(r=>[r.fingerprint,r.fallbackRole||'']).sort((a,b)=>JSON.stringify(a).localeCompare(JSON.stringify(b)))));
  const projectProfile=(profileID,title,kind,members,providerIdentity)=>{
    const technical=!['ordinary','fallback'].includes(kind);
    for(const [position,r] of members.entries()){
      r.profileID=profileID;r.profileTechnical=technical;r.profilePosition=position;
      r.occurrenceMatch=sha256(JSON.stringify([r.fingerprint,r.sourceTag||'',r.fallbackRole||'']));
      r.providerProfileName=title;
    }
    profiles.push({id:profileID,title:csRedact(title),kind,technical,providerIdentity:providerIdentity||null,titleTemplate:sha256(profileTemplate(title,kind)),memberSignature:memberSignature(members),memberKeys:members.map(r=>r.fingerprint+':'+(r.fallbackRole||'')),memberIDs:members.map(r=>r.id)});
  };
  for(const [index,doc] of docs.entries()){
    if(!Array.isArray(doc?.outbounds)||!doc.outbounds.some(o=>o?.protocol==='vless'||o?.protocol==='trojan')&&!doc.remarks)continue;
    const members=records.filter(r=>r.profileIndex===index);
    const title=String(doc.remarks||doc.tag||'Xray').trim();
    const role=explicitProviderPair(doc);
    const balancers=Array.isArray(doc.routing?.balancers)?doc.routing.balancers:[];
    const composite=balancers.some(b=>Array.isArray(b.selector)&&b.selector.some(t=>/^(free|paid)(?:[-_ ]?\d+)?$/i.test(t)));
    const serviceName=/(?:осталось\s+трафика|remaining\s+traffic)/i.test(title);
    const separator=/(?:белые\s+списки\s+ниже|white\s*list.*below)/i.test(title);
    const automatic=/(?:авто\s+выбор|auto\s*(?:select|choose))/i.test(title);
    const explicitTechnical=doc.technical===true||doc.metadata?.technical===true;
    const autoEndpoint=members.some(r=>/^auto[.-]/i.test(r.node?.server||''));
    // Named fallback profiles are ordinary nodes, even when compound.
    const kind=role?'fallback':explicitTechnical?'technical':serviceName&&(composite||!members.length)?'information':separator&&(composite||!members.length)?'separator':automatic&&(composite||autoEndpoint||members.length===1&&members[0].sourceTag==='proxy')?'automatic':'ordinary';
    const stable=sha256(JSON.stringify([csProviderID(doc)||title,kind]));
    const seq=(profileSequences.get(stable)||0)+1;profileSequences.set(stable,seq);
    const profileID=stable+':'+seq;
    projectProfile(profileID,title,kind,members,csProviderID(doc));
    profileDocuments[profileID]=JSON.stringify(doc);
  }
  // Flat sing-box and URI subscriptions also have a source profile per leaf.
  // Do not alter their original parser order or executable tags.
  for(const r of records.filter(r=>!r.profileID)){
    const n=r.normalized||r.node||{},title=String(r.displayName||n.tag||r.sourceTag||'Unknown');
    projectProfile('leaf:'+r.id,title,'ordinary',[r],r.providerID||csProviderID(r.raw));
    profileDocuments['leaf:'+r.id]=JSON.stringify(r.raw||n);
  }
  // Resolve exact source-declared fallback relationships independently of the
  // strict executable leastLoad pair parser. Additional outbounds or a
  // compound fallback suffix must not expose an internal alias as a node.
  for(const [index,doc] of docs.entries()){
    const members=records.filter(r=>r.profileIndex===index&&!r.profileTechnical);
    const title=String(doc?.remarks||doc?.tag||'').trim();
    if(!title||csFallbackAlias(title)||/^(free|paid|proxy)(?:[-_ ]*\d+)?$/i.test(title)||!members.length)continue;
    const balancers=Array.isArray(doc?.routing?.balancers)?doc.routing.balancers:[];
    const edges=[];
    for(const b of balancers){
      if(typeof b?.fallbackTag!=='string'||!Array.isArray(b.selector)||b.selector.length!==1||
          !Array.isArray(doc.routing.rules)||!doc.routing.rules.some(rule=>rule?.balancerTag===b.tag))continue;
      const main=members.filter(r=>r.sourceTag===b.selector[0]);
      const spare=members.filter(r=>r.sourceTag===b.fallbackTag);
      if(main.length===1&&spare.length===1&&main[0]!==spare[0])edges.push([main[0],spare[0]]);
    }
    const primaries=[...new Set(edges.map(e=>e[0]))];
    if(primaries.length!==1)continue;
    const main=primaries[0], backups=[...new Set(edges.map(e=>e[1]))];
    if(backups.includes(main))continue;
    const linked=[main,...backups];
    const known=[...new Set(linked.map(r=>r.logicalIdentity).filter(Boolean))];
    if(known.length>1)continue;
    const key=known[0]||sha256(JSON.stringify(['catalog-fallback',csProviderID(doc)||title]));
    for(const r of linked){
      r.logicalIdentity=key;r.logicalName=title;
      r.catalogFallbackRole=r===main?'primary':'backup';
      if(csFallbackAlias(r.displayName||r.node?.tag||r.sourceTag))r.catalogName=title;
    }
  }
  // An alias in another ordinary profile can join a named connection only
  // with an unambiguous authenticated endpoint (prefer matching SNI).
  // Never infer a country from list order, server address alone or an alias.
  for(const r of records){
    const n=r.normalized||r.node||{}, label=r.catalogName||r.displayName||n.tag||r.sourceTag||'';
    if(r.profileTechnical||(!csFallbackAlias(label)&&!csFallbackAlias(r.sourceTag)))continue;
    if(r.logicalIdentity&&r.logicalName&&!csFallbackAlias(r.logicalName)){
      r.catalogName=r.logicalName;continue;
    }
    const peers=records.filter(p=>{
      if(p===r||p.profileTechnical)return false;
      const m=p.normalized||p.node||{}, name=p.catalogName||p.displayName||m.tag||p.sourceTag||'';
      return !csFallbackAlias(name)&&(!csFallbackAlias(p.displayName||m.tag||p.sourceTag)||p.logicalRelation==='provider'||!!p.logicalIdentity)&&!(/^(free|paid|proxy)(?:[-_ ]*\d+)?$/i.test(name))&&
        n.type===m.type&&n.server&&n.server===m.server&&(n.uuid||n.password)&&
        (n.uuid||n.password)===(m.uuid||m.password);
    });
    const exact=peers.filter(p=>p.fingerprint===r.fingerprint);
    const sni=peers.filter(p=>n.tls?.server_name&&n.tls.server_name===(p.normalized||p.node)?.tls?.server_name);
    const matches=exact.length?exact:sni.length?sni:peers;
    const families=new Set(matches.map(p=>p.logicalIdentity||csLogicalFamily(p)).filter(Boolean));
    const names=new Set(matches.map(p=>p.logicalName||p.catalogName||p.displayName||(p.normalized||p.node)?.tag).filter(Boolean));
    if(matches.length&&families.size===1&&names.size===1){
      r.catalogName=[...names][0];r.logicalName=r.catalogName;
      // Use the ordinary authenticated family, or the explicit provider
      // family when the peer has one; the store resolves that stable group.
      r.catalogFamily=[...families][0];
      r.catalogFallbackRole='backup';
    }else{
      r.catalogName='Резервный · '+(n.server||'VLESS');
    }
  }
  const connectionNames=new Map(), nameRank=new Map();
  for(const r of records){
    const original=r.displayName||r.normalized?.tag||r.node?.tag||r.sourceTag||'Unknown';
    const name=String(r.catalogName||original);
    const rank=(r.profileTechnical?2:0)+(csFallbackAlias(original)?1:0);
    if(!connectionNames.has(r.fingerprint)||rank<nameRank.get(r.fingerprint)){
      connectionNames.set(r.fingerprint,name);nameRank.set(r.fingerprint,rank);
    }
  }
  for(const r of records)r.connectionName=connectionNames.get(r.fingerprint);
  return {records,pairs,legacy,byNode,profiles,profileDocuments};
}
function csProcess(snapshot,env,options,policy={}) {
  const {records,pairs,legacy,byNode,profiles}=snapshot;
  const criteria=policy.criteria||{}, overrides=policy.overrides||{}, filters=policy.filters||[];
  if(!Array.isArray(filters)||filters.length>128)throw Error('CS01_INVALID_RULE');
  const active=filters.length>0||Object.keys(criteria).some(k=>!k.startsWith('label:'))||Object.values(overrides).some(o=>o&&['enabled','white','russia','gemini','claude'].some(k=>typeof o[k]==='boolean'));
  const autoW=parseNameParts(env.WHITELIST_NODE_NAME_PARTS,DEFAULT_WHITELIST_NODE_NAME_PARTS);
  const autoR=parseNameParts(env.RUSSIA_CHAIN_NODE_NAME_PARTS,DEFAULT_RUSSIA_CHAIN_NODE_NAME_PARTS);
  const autoG=parseNameParts(env.GEMINI_NODES,'');
  const autoC=parseNameParts(env.CLAUDE_NODES,'');
  const autoE=parseNameParts(env.EXCLUDED_NODE_NAME_PARTS,DEFAULT_EXCLUDED_NODE_NAME_PARTS);
  const fieldsAllowed=['name','connectionName','profileName','protocol','transport','security','server','sni','port'];
  const compile=(r,alias=false)=>{const field=r.field||'name';if(!fieldsAllowed.includes(field)||r.match==='range'&&field!=='port')throw Error('CS01_INVALID_RULE');return {field,test:csRule(r,alias&&field==='name')};};
  const category=(k,parts,alias)=>{if(!Object.hasOwn(criteria,k))return fields=>alias?nameMatches(fields.name,parts):nameMatchesLiteral(fields.name,parts);const rules=criteria[k];if(!Array.isArray(rules)||rules.length>128)throw Error('CS01_INVALID_RULE');const tests=rules.map(r=>compile(r,alias));return fields=>tests.some(t=>t.test(fields[t.field]));};
  const W=category('white',autoW,true), R=category('russia',autoR,false), G=category('gemini',autoG,false), C=category('claude',autoC,false), E=category('exclude',autoE,true);
  // Source pool admission is a separate policy layer. It may restrict
  // eligible category members but cannot bypass a global deny, technical
  // validation, feature flags, or the disjoint Russia/White/Base topology.
  const scopedRules=key=>{
    if(!Object.hasOwn(criteria,key))return [];
    const rules=criteria[key];
    if(!Array.isArray(rules)||rules.length>128)throw Error('CS01_INVALID_RULE');
    return rules.map(r=>{if(!['include','exclude'].includes(r.action))throw Error('CS01_INVALID_RULE');return {...r,...compile(r)};});
  };
  const admission=key=>{
    const rules=scopedRules(key), include=rules.filter(r=>r.action==='include'), exclude=rules.filter(r=>r.action==='exclude');
    return fields=>(!include.length||include.some(r=>r.test(fields[r.field])))&&!exclude.some(r=>r.test(fields[r.field]));
  };
  const baseRule=admission('base'), poolRules=Object.fromEntries(['base','white','russia','gemini','claude'].map(k=>[k,admission('pool:'+k)]));
  const technicalRules=scopedRules('technical');
  if(technicalRules.some(r=>r.field!=='profileName'))throw Error('CS01_INVALID_RULE');
  const projectedProfiles=profiles.map(p=>{
    const matching=technicalRules.filter(r=>r.test(p.title));
    return {...p,technical:matching.some(r=>r.action==='exclude')?false:matching.some(r=>r.action==='include')?true:p.technical};
  });
  const technicalByProfile=new Map(projectedProfiles.map(p=>[p.id,p.technical]));
  const explicitExclusions=Object.hasOwn(criteria,'exclude');
  const exclusionRules=explicitExclusions?criteria.exclude.map(r=>{
    const scope=r.exclusionScope||'all';
    if(!['all','nonWhite','nonRussia'].includes(scope))throw Error('CS01_INVALID_RULE');
    return {...r,...compile(r,true),scope};
  }):[];
  const labels=Object.keys(criteria).filter(k=>k.startsWith('label:')).map(k=>({name:k.slice(6),test:category(k,[],false)}));
  if(labels.length>64||labels.some(l=>!l.name.trim()||l.name.length>64))throw Error('CS01_INVALID_RULE');
  const tests=filters.map(r=>{if(!['include','exclude'].includes(r.action))throw Error('CS01_INVALID_RULE');return {...r,...compile(r)};});
  const decisions=new Map(),accepted=[],bridge=[],seen=new Set(),rows=[],outboundIDs=new Map(),rowMap=new Map();
  // The generator's historic parser order is not the raw display order.
  // Keep it even when a no-op rule is saved; only explicitly enabled extra
  // variants may be appended, never silently reorder existing leaves.
  const order=legacy.map(n=>byNode.get(n)).filter(Boolean);
  const orderedSet=new Set(order);
  for(const r of [...order,...records.filter(r=>!orderedSet.has(r))]){
    const n=r.normalized||r.node||{}, o=Object.hasOwn(overrides,r.id)?overrides[r.id]:{};
    const name=String(n.tag||r.sourceTag||'Unknown'), protocol=String(n.type||'unknown'), transport=n.transport?.type||'tcp', security=n.tls?.reality?.enabled?'reality':n.tls?.enabled?'tls':'none';
    const fields={name,connectionName:r.connectionName||name,profileName:r.providerProfileName||name,protocol,transport,security,server:n.server,sni:n.tls?.server_name,port:n.server_port};
    const auto={white:W(fields),russia:R(fields),gemini:G(fields),claude:C(fields)};
    const w=o.white??auto.white, ru=o.russia??auto.russia, g=o.gemini??auto.gemini, cl=o.claude??auto.claude;
    const actualRussia=options.ruchain===true&&ru;
    const technical=technicalByProfile.get(r.profileID)??r.profileTechnical??false;
    const catalogBaseMatch=baseRule(fields);
    const pool=actualRussia?'russia':w?'white':'base';
    const poolAllowed=poolRules[pool](fields)&&(pool!=='base'||catalogBaseMatch);
    const geminiAllowed=g&&poolRules.gemini(fields);
    const claudeAllowed=cl&&poolRules.claude(fields);
    const defaultRussia=nameMatchesLiteral(name,autoR), defaultWhite=nameMatches(name,autoW);
    const explicitRussia=ru!==defaultRussia, explicitWhite=w!==defaultWhite;
    const defaultNameExclusion=!ru&&E(fields)&&!(explicitRussia&&defaultRussia&&!nameMatches(name,autoE.filter(p=>!autoR.includes(p))));
    const defaultServiceExclusion=nameMatches(name,HARD_SERVICE_MARKERS.filter(p=>!['список','списки'].includes(p)))||(!w&&!(explicitWhite&&defaultWhite)&&nameMatches(name,['список','списки']));
    const exclusionMatched=explicitExclusions?exclusionRules.some(r=>{
      if(r.scope==='nonWhite'&&(w||(explicitWhite&&defaultWhite)))return false;
      if(r.scope==='nonRussia'&&(ru||(explicitRussia&&defaultRussia&&r.field==='name'&&r.match==='contains'&&autoR.includes(String(r.value).trim().toLocaleLowerCase('ru-RU')))))return false;
      return r.test(fields[r.field]);
    }):defaultNameExclusion||defaultServiceExclusion;
    let userReason='', supportReason='', profileReason='', bridgeReason='';
    if(!r.normalized)supportReason='unsupported_node';
    if(o.enabled===false)userReason='manual_exclusion';
    else if(o.enabled!==true){
      const include=tests.filter(t=>t.action==='include'),exclude=tests.filter(t=>t.action==='exclude');
      if(explicitExclusions&&exclusionMatched)userReason='exclude_filter';
      else if([...new Set(include.map(t=>t.field))].some(k=>!include.some(t=>t.field===k&&t.test(fields[k]))))userReason='include_filter';
      else if(exclude.some(t=>t.test(fields[t.field])))userReason='exclude_filter';
      else if(!explicitExclusions&&defaultNameExclusion)userReason='built_in_name';
      else if(!explicitExclusions&&defaultServiceExclusion)userReason='service_marker';
    }
    if(!r.legacy&&o.enabled!==true)profileReason=r.reason||'unsupported_node';
    else if(options.noXhttp&&transport==='xhttp')profileReason='no_xhttp';
    else if(w&&options.white===false)profileReason='white_disabled';
    else if(ru&&!actualRussia&&(explicitRussia||nameMatches(name,autoE)))profileReason='russia_transport_only';
    else if(!poolAllowed)profileReason='pool_rule';
    // The historic independent Gemini bridge ignored the legacy main-pool
    // name exclusion for Russia. An explicit user exclusion always wins.
    const bridgeCandidate=(options.gmode===true||options.cmode===true)&&!options.ruchain&&ru&&!w&&(explicitExclusions||o.russia===true||!nameMatches(name,['выбор','осталось','список','списки']));
    if(supportReason||userReason)bridgeReason=supportReason||userReason;
    else if(!r.legacy&&o.enabled!==true)bridgeReason=profileReason;
    else if(options.noXhttp&&transport==='xhttp')bridgeReason='no_xhttp';
    if(!poolRules.russia(fields))bridgeReason='pool_rule';
    const useBridge=bridgeCandidate&&!bridgeReason;
    let main=!supportReason&&!userReason&&!profileReason;
    if(main&&options.dedup===true&&o.enabled!==true){
      const family=name.replace(/ #\d+$/,'').toLocaleLowerCase('ru-RU');
      const key=JSON.stringify([family,actualRussia,w,options.gmode===true&&(geminiAllowed!==nameMatchesLiteral(name,autoG)?geminiAllowed:nameMatches(name,autoG)),options.cmode===true&&(claudeAllowed!==nameMatchesLiteral(name,autoC)?claudeAllowed:nameMatches(name,autoC)),createArchiveFingerprint({...n,sourceFinalMask:n.sourceFinalMask,sourceFinalMaskExt:n.sourceFinalMaskExt})]);
      if(seen.has(key)){profileReason='dedup';main=false;}else seen.add(key);
    }
    if(main)accepted.push(n);
    if(useBridge)bridge.push(n);
    decisions.set(n,{id:r.id,white:w,russia:actualRussia,gemini:geminiAllowed,claude:claudeAllowed,legacy:r.legacy});
    const generatorPools=[];
    if(main)generatorPools.push(pool);
    if(useBridge&&!generatorPools.includes('russia'))generatorPools.push('russia');
    if(main&&!actualRussia&&options.gmode===true&&geminiAllowed)generatorPools.push('gemini');
    if(main&&!actualRussia&&options.cmode===true&&claudeAllowed)generatorPools.push('claude');
    const manualLabels=Array.isArray(o.labels)?o.labels.filter(x=>typeof x==='string'&&x.trim()&&x.length<=64):[];
    const excludedLabels=Array.isArray(o.excludedLabels)?o.excludedLabels:[];
    const assignedLabels=[...new Set([...labels.filter(l=>l.test(fields)&&!excludedLabels.includes(l.name)).map(l=>l.name),...manualLabels])];
    rowMap.set(r,{id:r.id,aggregateSourceID:r.aggregateSourceID??null,fingerprint:r.fingerprint,profileID:r.profileID||null,profileTechnical:technical,catalogBase:!userReason&&!w&&!ru&&!technical&&catalogBaseMatch,generatorPools,profilePosition:r.profilePosition??0,occurrenceMatch:r.occurrenceMatch||null,connectionName:csRedact(r.connectionName||name),providerProfileName:csRedact(r.providerProfileName||name),providerIdentity:r.providerID||csProviderID(r.raw),logicalIdentity:r.logicalIdentity||r.catalogFamily||csLogicalFamily(r),logicalRelation:r.logicalIdentity?'provider':(r.catalogFamily||csLogicalFamily(r))?'inferred':'none',country:csCountry(r),features:csFeatures(r,n),name:csRedact(name),displayName:csRedact(r.catalogName||r.displayName||name),sourceIdentifier:csRedact(String(r.sourceTag||name)),protocol,transport,security,server:csRedact(String(n.server||'')),port:Number(n.server_port)||0,sni:csRedact(String(n.tls?.server_name||'')),white:w,russia:ru,gemini:g,claude:cl,autoWhite:auto.white,autoRussia:auto.russia,autoGemini:auto.gemini,autoClaude:auto.claude,labels:assignedLabels.map(csRedactLabel),present:true,exclusionMatched,userAllowed:!userReason,userReason,supported:!supportReason,supportReason,profileEligible:!supportReason&&(!profileReason||useBridge),profileReason:useBridge?'':profileReason,included:null,available:main||useBridge,reason:supportReason||userReason||(!useBridge?profileReason:'')||'',logicalName:csRedact(r.logicalName||r.catalogName||name.replace(/ #\d+$/,'')),fallbackRole:r.fallbackRole||'',catalogFallbackRole:r.catalogFallbackRole||null,sourceJSON:JSON.stringify(csRedact(r.profileMeta?{...(r.raw||n),providerProfile:r.profileMeta}:r.raw||n),null,2),normalizedJSON:JSON.stringify(csRedact(n),null,2)});
  }
  for(const r of records)rows.push(rowMap.get(r));
  return {active,rows,profiles:projectedProfiles,accepted,bridge,decisions,outboundIDs,pairs:options.fallback===true?pairs:null,legacy};
}
function csRedactLabel(s){return csRedact(s)}
function csPrepare(raw,env,options,policy={},captureDocuments=false) {
  const snapshot=csSourceSnapshot(raw,options);
  const processed=csProcess(snapshot,env,options,policy);
  // Preserve the legacy tag-based edge cases when no effective system assignment
  // changes. Labels and no-op filters must not flip the generator mode.
  if(processed.active){
    const baseline=csProcess(snapshot,env,options,{});
    const equal=(a,b)=>a.length===b.length&&a.every((n,i)=>n===b[i]);
    if(equal(processed.accepted,baseline.accepted)&&equal(processed.bridge,baseline.bridge)&&processed.accepted.every(n=>{const a=processed.decisions.get(n),b=baseline.decisions.get(n);return a.white===b.white&&a.russia===b.russia&&a.gemini===b.gemini&&a.claude===b.claude;}))processed.active=false;
  }
  if(captureDocuments){
    const documents={};
    for(const r of [...snapshot.records.filter(r=>!r.profileTechnical),...snapshot.records.filter(r=>r.profileTechnical)]){
      if(Object.hasOwn(documents,r.fingerprint))continue;
      documents[r.fingerprint]={
        sourceJSON:JSON.stringify(r.raw||r.normalized||r.node||{}),
        canonicalJSON:JSON.stringify(csCanonicalSource(r)),
        normalizedJSON:r.normalized?JSON.stringify(r.normalized):null
      };
    }
    processed.privateDocuments={connections:documents,profiles:snapshot.profileDocuments};
  }
  return processed;
}

function dnsUdp(tag, server, detour) {
  const item = { type: 'udp', tag, server, server_port: 53 };
  if (detour) item.detour = detour;
  return item;
}

function dnsDoh(tag, server, serverName, detour, path = '/dns-query') {
  const item = {
    type: 'https', tag, server, server_port: 443, path,
    tls: { enabled: true, server_name: serverName },
  };
  // For direct bootstrap/direct DNS, omit detour entirely. In LX an explicit
  // detour to the empty direct outbound is not equivalent to the default dialer.
  if (detour) item.detour = detour;
  return item;
}

function dnsGroup(tag, servers) {
  return {
    type: 'group',
    tag,
    servers,
    mode: 'fastest',
    error_ttl: DNS_ERROR_TTL,
    win_ttl: DNS_WIN_TTL,
  };
}

function uniqueOutboundTag(value, usedTags) {
  const base = String(value || 'VLESS').trim().slice(0, 150) || 'VLESS';
  let tag = base;
  let suffix = 2;
  while (usedTags.has(tag.toLocaleLowerCase('ru-RU'))) {
    const tail = ' #' + suffix;
    suffix += 1;
    tag = base.slice(0, 150 - tail.length) + tail;
  }
  usedTags.add(tag.toLocaleLowerCase('ru-RU'));
  return tag;
}

// CS2 portable DNS builder; exact source checked by scripts/test_cs2_policy.mjs.
function buildDnsCascade(scope, id, servers, timeout = "3s") {
  if (!scope || typeof scope !== "object" || Array.isArray(scope)) throw new Error("POLICY_DNS_SCOPE");
  const forbidden = ["action","server","tag","timeout","match_response","response_rcode"];
  if (forbidden.some(key=>Object.hasOwn(scope,key))) throw new Error("POLICY_DNS_SCOPE");
  if (typeof id !== "string" || !/^[a-zA-Z0-9_-]{1,100}$/.test(id)) throw new Error("POLICY_DNS_CASCADE_ID");
  if (!Array.isArray(servers) || servers.length < 2 || servers.length > 3 || servers.some(x=>typeof x!=="string"||!x.trim()) || new Set(servers).size!==servers.length) throw new Error("POLICY_DNS_CASCADE_SERVERS");
  if (typeof timeout!=="string"||!/^[1-9]\d*(ms|s|m)$/.test(timeout)) throw new Error("POLICY_DNS_CASCADE_TIMEOUT");
  const result=[];
  for(let i=0;i<servers.length-1;i++){
    const tag="dns-eval-"+id+(i===0?"":"-reserve");
    result.push({...scope,action:"evaluate",server:servers[i],tag,timeout});
    for(const rcode of ["NOERROR","NXDOMAIN"])result.push({...(scope.type==="logical"||scope.invert?{}:scope),match_response:tag,response_rcode:rcode,action:"respond"});
  }
  result.push({...scope,action:"route",server:servers[servers.length-1],timeout});
  return result;
}

function addDnsCascade(rules, scope, id, primaryServer, reserveServer, emergencyServer) {
  const servers = emergencyServer ? [primaryServer, reserveServer, emergencyServer] : [primaryServer, reserveServer];
  rules.push(...buildDnsCascade(scope, id, servers, DNS_TIMEOUT));
}

function buildDnsConfiguration(bootstrapDomains = [], includeRussiaChain = false, includeCorp = false, includeDemo = false, corpDnsDynamic = false, includeTailscale = false) {
  const servers = [
    ...(includeTailscale ? [{
      type: 'tailscale', tag: 'tailscale-dns', endpoint: 'tailscale',
      accept_default_resolvers: false, accept_search_domain: true,
    }] : []),
    // Bootstrap primary: Google UDP + Cloudflare DoH; reserve is a separate group.
    // LX fastest mode probes clean members concurrently on election, then caches the winner.
    dnsUdp('bootstrap-google-udp', '8.8.8.8'),
    dnsDoh('bootstrap-cloudflare-doh', '1.1.1.1', 'cloudflare-dns.com'),
    dnsGroup(DNS_TAGS.bootstrap.group, DNS_TAGS.bootstrap.servers),
    dnsUdp('bootstrap-mskix-udp', '62.76.76.62'),
    dnsUdp('bootstrap-comss-udp', '83.220.169.155'),
    dnsGroup(DNS_TAGS.bootstrap.reserve, DNS_TAGS.bootstrap.reserveServers),
    // VLESS dialers cannot use DNS-rule fallback. This nested LX group makes
    // both the primary and reserve branches available to domain_resolver.
    dnsGroup(DNS_TAGS.bootstrap.resolver, [DNS_TAGS.bootstrap.group, DNS_TAGS.bootstrap.reserve]),

    // Local DNS bootstraps only the enabled gateway hostname(s). The primary
    // corporate resolver is present only when the primary tunnel is enabled.
    ...(includeCorp || includeDemo ? [
      { type: 'local', tag: 'local' },
    ] : []),
    ...(includeCorp ? [
      dnsUdp(CORPORATE_VPN.dnsTag, CORPORATE_DIRECT.dnsServer, CORPORATE_VPN.tag),
    ] : []),

    // Proxy DNS: both primary providers and both reserve providers use Strategy.
    dnsDoh('proxy-cloudflare-doh', '1.1.1.1', 'cloudflare-dns.com', 'Стратегия'),
    dnsDoh('proxy-google-doh', '8.8.8.8', 'dns.google', 'Стратегия'),
    dnsGroup(DNS_TAGS.proxy.primary, DNS_TAGS.proxy.primaryServers),
    dnsUdp('proxy-quad9-udp', '9.9.9.10', 'Стратегия'),
    dnsUdp('proxy-comss-udp', '83.220.169.155', 'Стратегия'),
    dnsGroup(DNS_TAGS.proxy.reserve, DNS_TAGS.proxy.reserveServers),

    // Direct DNS: Comss.one DoH + Yandex DoH; reserve MSK-IX + Comss UDP.
    dnsDoh('direct-comss-doh', '195.133.25.16', 'dns.comss.one'),
    dnsDoh('direct-yandex-doh', '77.88.8.8', 'common.dot.dns.yandex.net'),
    dnsGroup(DNS_TAGS.direct.primary, DNS_TAGS.direct.primaryServers),
    dnsUdp('direct-mskix-udp', '62.76.76.62'),
    dnsUdp('direct-comss-udp', '83.220.169.155'),
    dnsGroup(DNS_TAGS.direct.reserve, DNS_TAGS.direct.reserveServers),
  ];

  if (corpDnsDynamic) {
    if (!includeCorp) throw new Error('DYNAMIC_CORPORATE_DNS_REQUIRES_OPENCONNECT');
    // Optional R10 mode: use split DNS provided by an active AnyConnect
    // session. It never accepts default resolvers from the gateway.
    servers.push({
      type: 'openconnect', tag: 'corp-dns-dynamic',
      endpoint: CORPORATE_VPN.tag,
      accept_default_resolvers: false, accept_search_domain: true,
    });
  }

  if (includeRussiaChain) {
    // The second-hop VLESS endpoint must be resolved through the first-hop
    // Russia transport. The Russia nodes themselves keep direct Bootstrap DNS.
    servers.push(
      dnsDoh(RUSSIA_CHAIN.dnsServers[0], '1.1.1.1', 'cloudflare-dns.com', RUSSIA_CHAIN.transportTag),
      dnsDoh(RUSSIA_CHAIN.dnsServers[1], '8.8.8.8', 'dns.google', RUSSIA_CHAIN.transportTag),
      dnsGroup(RUSSIA_CHAIN.resolverTag, RUSSIA_CHAIN.dnsServers),
    );
  }

  const proxyDomainTags = SRS.proxy.filter((item) => item.kind === 'domain').map((item) => item.tag);
  const directDomainTags = SRS.direct.filter((item) => item.kind === 'domain').map((item) => item.tag);
  const rules = [];
  if (includeTailscale) {
    // Only names preferred by Tailscale use MagicDNS. Other queries continue
    // through the existing proxy/direct DNS cascade.
    rules.push({
      preferred_by: 'tailscale-dns', action: 'route', server: 'tailscale-dns',
      disable_optimistic_cache: true,
    });
  }

  // Gateway authentication bootstrap uses the OS resolver and DIRECT.
  // Each hostname is included only with its matching independent endpoint.
  if (includeCorp || includeDemo) {
    rules.push({
      domain: [
        ...(includeCorp ? CORPORATE_DIRECT.ssoDomains : []),
        ...(includeDemo ? [CORPORATE_VPN.demoHost] : []),
      ],
      action: 'route', server: 'local', disable_optimistic_cache: true,
    });
  }
  // The internal Rubytech split-DNS zone belongs only to the primary tunnel.
  if (includeCorp) {
    if (corpDnsDynamic) {
      // Optional gateway-pushed split zones, ahead of the static R10 catch-all.
      rules.push({
        preferred_by: 'corp-dns-dynamic', action: 'route',
        server: 'corp-dns-dynamic', disable_optimistic_cache: true,
      });
    }
    rules.push({
      domain_suffix: [CORPORATE_DIRECT.domainSuffix],
      action: 'route', server: CORPORATE_VPN.dnsTag,
      disable_optimistic_cache: true,
    });
  }

  // Standalone DNS-router requests for VLESS endpoint names retain the
  // explicit primary -> reserve cascade. VLESS dialers use the nested
  // bootstrap-resolver group below because domain_resolver bypasses rules.
  if (bootstrapDomains.length) {
    addDnsCascade(rules, { domain: bootstrapDomains }, 'bootstrap', DNS_TAGS.bootstrap.group, DNS_TAGS.bootstrap.reserve);
  }

  // Clash API calls the Proxy mode "Global". Rule is the default mode.
  addDnsCascade(rules, { clash_mode: 'Direct' }, 'mode-direct', DNS_TAGS.direct.primary, DNS_TAGS.direct.reserve);
  addDnsCascade(rules, { clash_mode: 'Global' }, 'mode-proxy', DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve);
  // Explicit Apple exception resolves DIRECT, even if a generic proxy SRS matches.
  // Direct/Global mode selectors above keep their established DNS overrides.
  addDnsCascade(rules, { rule_set: [APPLE_SRS.tag] }, 'apple-direct', DNS_TAGS.direct.primary, DNS_TAGS.direct.reserve);
  // Generic PROXY SRS still outranks generic DIRECT SRS.
  addDnsCascade(rules, { rule_set: proxyDomainTags }, 'proxy-srs', DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve);
  addDnsCascade(rules, { rule_set: directDomainTags }, 'direct-srs', DNS_TAGS.direct.primary, DNS_TAGS.direct.reserve);
  // Unmatched DNS requests use Proxy primary -> Proxy reserve -> emergency Direct reserve.
  // The direct tier is intentionally limited to this default catch-all path.
  addDnsCascade(rules, {}, 'default-proxy', DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve, DNS_TAGS.direct.reserve);

  return {
    servers,
    rules,
    final: DNS_TAGS.proxy.primary,
    strategy: 'ipv4_only',
    timeout: DNS_TIMEOUT,
    cache_capacity: 4096,
  };
}

function buildRouteConfiguration(includeCorp = false, includeDemo = false, torrentDirect = false, includeTailscale = false, includeLocalDev = false) {
  const directTags = SRS.direct.map((item) => item.tag);
  const proxyTags = SRS.proxy.map((item) => item.tag);
  const allSets = [...SRS.direct, APPLE_SRS, ...SRS.proxy].map((item) => ({
    type: 'remote',
    tag: item.tag,
    format: 'binary',
    url: item.url,
    update_interval: '24h',
    http_client: 'rules-direct',
  }));

  return {
    // Nested LX group covers both Bootstrap primary and reserve for dialers.
    default_domain_resolver: { server: DNS_TAGS.bootstrap.resolver },
    default_http_client: 'rules-direct',
    auto_detect_interface: true,
    final: 'Стратегия',
    rules: [
      // TCP loopback is intercepted by the TUN stack before routing. Reject
      // residual peer traffic (including UDP) rather than sending it outside.
      ...(includeLocalDev ? [{ ip_cidr: [LOCALDEV_CIDR], action: 'reject' }] : []),
      { action: 'sniff' },
      { type: 'logical', mode: 'or', rules: [{ protocol: 'dns' }, { port: 53 }], action: 'hijack-dns' },
      // Gateway bootstrap hosts bypass VPNs and resolve through the current
      // network. Each hostname is included only with its matching endpoint.
      ...(includeCorp || includeDemo ? [{
        domain: [
          ...(includeCorp ? CORPORATE_DIRECT.ssoDomains : []),
          ...(includeDemo ? [CORPORATE_VPN.demoHost] : []),
        ], action: 'route', outbound: 'direct',
      }] : []),
      // The two local /24s override the broad /16 advertised by the demo VPN.
      ...(includeDemo ? [{
        ip_cidr: [...CORPORATE_VPN.lanDirect], action: 'route', outbound: 'direct',
      }] : []),
      // Primary corporate routes and demo CD secured routes are independent.
      ...(includeCorp ? [
        { ip_cidr: [...CORPORATE_DIRECT.cidrs], action: 'route', outbound: CORPORATE_VPN.tag },
      ] : []),
      ...(includeDemo ? [
        { ip_cidr: [...CORPORATE_VPN.demoCidrs], action: 'route', outbound: CORPORATE_VPN.demoTag },
      ] : []),
      ...(includeCorp ? [
        { domain_suffix: [CORPORATE_DIRECT.domainSuffix], action: 'route', outbound: CORPORATE_VPN.tag },
      ] : []),
      // Always protect loopback/link-local and home/hotspot LAN in every mode.
      // Corporate and CD routes are resolved above this local guard.
      { ip_cidr: [
        '127.0.0.0/8', '169.254.0.0/16',
        '192.168.0.0/24', '192.168.1.0/24',
        '::1/128', 'fe80::/10', 'ff02::/16',
      ], action: 'route', outbound: 'direct' },
      // Preserve tailnet access across Rule, Direct and Global modes while
      // keeping corporate and local LAN rules above it.
      ...(includeTailscale ? [{
        ip_cidr: ['100.64.0.0/10', 'fd7a:115c:a1e0::/48'],
        action: 'route', outbound: 'tailscale',
      }] : []),
      // Explicit opt-in: sniffed BitTorrent bypasses all public proxy modes.
      // Corporate and LAN protections above retain their precedence.
      ...(torrentDirect ? [{ protocol: 'bittorrent', action: 'route', outbound: 'direct' }] : []),
      // Global must win BEFORE the generic ip_is_private fallback. Otherwise
      // non-LAN RFC1918 destinations silently escape the Global proxy route.
      { clash_mode: 'Direct', action: 'route', outbound: 'direct' },
      { clash_mode: 'Global', action: 'route', outbound: 'Стратегия' },
      // Rule and G-modes retain the previous private-IP DIRECT fallback.
      { ip_is_private: true, action: 'route', outbound: 'direct' },
      // Apple DIRECT takes precedence over generic PROXY SRS, but not over
      // the explicit Clash Global mode rule above. Also applies in G-modes.
      { rule_set: [APPLE_SRS.tag], action: 'route', outbound: 'direct' },
      // Generic PROXY SRS still wins conflicts with generic DIRECT SRS.
      { rule_set: proxyTags, action: 'route', outbound: 'Стратегия' },
      { rule_set: directTags, action: 'route', outbound: 'direct' },
    ],
    rule_set: allSets,
  };
}

// Opt-in R10 Google policy. This function is called only when gmode=true,
// AFTER the base profile passes the unchanged v2.0-alpha validators.
function enableGeminiProfile(profile, subscriptionNodes, env, geminiDns = false, interrupt = false, tolerance = undefined, studio = null, geminiTags = null) {
  const keywords = parseNameParts(env.GEMINI_NODES, '');
  if (!studio?.active && (!keywords.length || keywords.length > 32 || String(env.GEMINI_NODES).length > 1024)) {
    throw new Error('GEMINI_NODES_NOT_CONFIGURED');
  }
  const toleranceOption = { tolerance: false };
  const outbounds = profile.outbounds;
  const byTag = new Map(outbounds.map((item) => [item.tag, item]));
  const strategy = byTag.get('Стратегия');
  const strategyLeaves = strategy.outbounds
    .map((tag) => byTag.get(tag))
    .filter((item) => item?.type === 'vless' && !item.detour);
  const exits = strategyLeaves.filter((item) => studio?.active ? geminiTags.has(item.tag) : nameMatchesLiteral(item.tag, keywords));
  if (!exits.length) throw new Error('NO_GEMINI_NODES_MATCHED');

  const G = Object.freeze({
    selector: 'Gemini', auto: 'Gemini • Авто',
    ruTransport: RUSSIA_CHAIN.transportTag,
    ruAuto: RUSSIA_CHAIN.transportAutoTag, testUrl: 'https://gemini.google.com/',
  });
  const used = new Set(outbounds.map((node) => node.tag.toLocaleLowerCase('ru-RU')));
  const reserve = (tag) => {
    if (used.has(tag.toLocaleLowerCase('ru-RU'))) throw new Error('GEMINI_RESERVED_TAG_COLLISION');
    used.add(tag.toLocaleLowerCase('ru-RU'));
  };
  // A ruchain profile already owns these bridge tags; reuse rather than
  // treating the shared bridge as a Gemini-name collision.
  Object.values(G).filter((item) => typeof item === 'string' && item !== G.testUrl)
    .forEach((tag) => {
      if ((tag === G.ruTransport || tag === G.ruAuto) && byTag.has(tag)) return;
      reserve(tag);
    });
  const createUrlTest = (tag, members, url = G.testUrl, interval = AUTO_INTERVAL) => ({
    type: 'urltest', tag, outbounds: [...members], mode: 'fastest',
    url, interval,
    idle_timeout: interval === CHAIN_URLTEST_INTERVAL ? CHAIN_URLTEST_IDLE_TIMEOUT : AUTO_IDLE_TIMEOUT,
    ...toleranceOption,
    interrupt_exist_connections: interrupt,
  });

  // Three egress forms: direct, through Russia, and through the selected Strategy.
  // Strategy can itself select a Russia chain, yielding a three-hop route.
  const direct = exits.map((node) => node.tag);
  const viaRussia = [];
  const viaStrategy = [];
  const strategyResolver = DNS_TAGS.proxy.primary;

  // The independent Russia transport exists even when ruchain=false. When
  // ruchain=true, reuse its tested first-hop selector/resolver exactly.
  let russiaTransport = RUSSIA_CHAIN.transportTag;
  let russiaResolver = RUSSIA_CHAIN.resolverTag;
  const additionalRussia = [];
  const additionalRussiaDns = [];
  const createdRussia = !byTag.has(russiaTransport);
  if (createdRussia) {
    russiaTransport = G.ruTransport;
    russiaResolver = 'gemini-russia-resolver';
    const russiaParts = parseNameParts(env.RUSSIA_CHAIN_NODE_NAME_PARTS, DEFAULT_RUSSIA_CHAIN_NODE_NAME_PARTS);
    const whitelistParts = parseNameParts(env.WHITELIST_NODE_NAME_PARTS, DEFAULT_WHITELIST_NODE_NAME_PARTS);
    const sourceRussia = studio ? studio.bridge : subscriptionNodes.filter((node) =>
      nameMatchesLiteral(node.tag, russiaParts) &&
      !nameMatches(node.tag, whitelistParts) &&
      !nameMatches(node.tag, ['выбор', 'осталось', 'список', 'списки']));
    if (!sourceRussia.length) throw new Error('GEMINI_RUSSIA_TRANSPORT_MISSING');
    const ruNodes = sourceRussia.map((node) => {
      const copy = structuredClone(node);
      // Show the original Russian node name for manual bridge selection.
      copy.tag = uniqueOutboundTag(copy.tag, used);
      if(studio)studio.outboundIDs.set(copy.tag,studio.decisions.get(node)?.id);
      if (isIP(copy.server) === 0) copy.domain_resolver = { server: DNS_TAGS.bootstrap.resolver };
      return copy;
    });
    additionalRussia.push(
      createUrlTest(G.ruAuto, ruNodes.map((node) => node.tag), AUTO_TEST_URL),
      { type: 'selector', tag: russiaTransport,
        outbounds: [G.ruAuto, ...ruNodes.map((node) => node.tag)],
        default: G.ruAuto, interrupt_exist_connections: interrupt },
      ...ruNodes,
    );
    additionalRussiaDns.push(
      dnsDoh('gemini-russia-cf', '1.1.1.1', 'cloudflare-dns.com', russiaTransport),
      dnsDoh('gemini-russia-google', '8.8.8.8', 'dns.google', russiaTransport),
      dnsGroup(russiaResolver, ['gemini-russia-cf', 'gemini-russia-google']),
    );
  }
  for (const exit of exits) {
    const node = structuredClone(exit);
    node.tag = uniqueOutboundTag('Gemini R 🔗 ' + exit.tag, used);
    if(studio)studio.outboundIDs.set(node.tag,studio.outboundIDs.get(exit.tag));
    node.detour = russiaTransport;
    node.connect_timeout = VLESS_CONNECT_TIMEOUT;
    delete node.tcp_concurrent;
    // Preserve the pre-LX.35 automatic detour fragmentation explicitly.
    if (node.tls?.enabled) node.tls = { ...node.tls, record_fragment: true };
    if (isIP(exit.server) === 0) node.domain_resolver = { server: russiaResolver };
    viaRussia.push(node);
    const strategyNode = structuredClone(node);
    strategyNode.tag = uniqueOutboundTag('Gemini S 🔗 ' + exit.tag, used);
    if(studio)studio.outboundIDs.set(strategyNode.tag,studio.outboundIDs.get(exit.tag));
    strategyNode.detour = 'Стратегия';
    if (isIP(exit.server) === 0) strategyNode.domain_resolver = { server: strategyResolver };
    viaStrategy.push(strategyNode);
  }
  outbounds.push(...additionalRussia, ...viaRussia, ...viaStrategy);
  profile.dns.servers.push(...additionalRussiaDns);

  // Auto is latency-based, NOT a direct-first priority. The user can now
  // manually pin any direct, Russia-detoured or Strategy-detoured route in the MAIN selector.
  // This mirrors the single-level Стратегия UI and removes the redundant
  // nested 'Gemini • Выбор' selector without adding URLTest probes.
  const paths = [...direct, ...viaRussia.map((node) => node.tag), ...viaStrategy.map((node) => node.tag)];
  const groups = [
    createUrlTest(G.auto, paths, G.testUrl, CHAIN_URLTEST_INTERVAL),
    { type: 'selector', tag: G.selector,
      outbounds: [G.auto, ...paths],
      default: G.auto, interrupt_exist_connections: interrupt },
  ];
  outbounds.push(...groups);

  // Search and Gmail DIRECT in G-Smart; only Gmail DIRECT in G-Gemini.
  // YouTube always Strategy; other Google -> Gemini in Smart/G-Gemini.
  // G-Direct/G-Proxy explicitly override Smart for Google domains.
  const search = [
    'google.com', 'www.google.com', 'google.ru', 'www.google.ru',
    'search.google.com', 'images.google.com', 'lens.google.com',
  ];
  const searchRegex = ['^(?:www\\.)?google\\.(?:[a-z]{2}|com|cat|(?:co|com)\\.[a-z]{2})$'];
  const gmail = [
    'mail.google.com', 'mail-attachment.google.com',
    'mail-attachment.googleusercontent.com', 'mail.googleusercontent.com',
    'gmail.googleapis.com', 'inbox.google.com',
  ];
  const gmailSuffix = ['gmail.com', 'googlemail.com'];
  const googleSuffix = [
    'google.com', 'googleapis.com', 'gstatic.com',
    'googleusercontent.com', ...gmailSuffix, 'gemini.google',
    'notebooklm.google', 'notebooklm.google.com', 'notebook.google',
    'generativeai.google', 'aistudio.google.com', 'makersuite.google.com',
  ];
  const googleExact = [
    'ai.google.dev', 'one.google.com', 'payments.google.com',
    'share.gemini.google', 'robinfrontend-pa.googleapis.com',
    'webchannel-robinfrontend-pa.googleapis.com',
    'generativelanguage.googleapis.com',
    'subscriptionsfirstparty-pa.googleapis.com',
    'growth-pa.googleapis.com', 'applecommerce-pa.googleapis.com',
    ...search, ...gmail,
  ];
  // R10: YouTube first. Never let Google-wide rules take its API/asset hosts.
  const youtube = {
    domain_suffix: [
      'googlevideo.com', 'youtube.com', 'ytimg.com', 'youtube-nocookie.com',
      'youtubei.googleapis.com', 'youtube.googleapis.com',
      'youtubeembeddedplayer.googleapis.com', 'iosantiabuse-pa.googleapis.com',
      'yt3.ggpht.com', 'yt3.googleusercontent.com', 'youtu.be',
    ],
  };
  // R10 r8: mode-local Google suffixes include all first-party services.
  // Alpha.25 accidentally used only Gmail suffixes; NotebookLM / Google APIs
  // then fell through when absent from google-domains SRS.
  const googleModeLocal = {
    domain: [...googleExact],
    domain_suffix: [...new Set(googleSuffix)],
    domain_regex: [...searchRegex],
  };
  const googleGeminiLocal = {
    ...googleModeLocal,
    domain_suffix: [...googleModeLocal.domain_suffix, 'recaptcha.net', 'app-analytics-services.com'],
    // R10 G-Gemini includes Google ccTLD subdomains.
    domain_regex: [
      ...searchRegex,
      '^(?:[a-z0-9-]+\\.)+google\\.(?:[a-z]{2}|com|cat|(?:co|com)\\.[a-z]{2})$',
    ],
  };
  const mode = (name, outbound, matcher = googleModeLocal) => [
    { ...structuredClone(matcher), clash_mode: name, action: 'route', outbound },
    // SRS remains a SEPARATE additive OR matcher, not a substitute for local
    // first-party domains and not a single combined rule.
    { rule_set: ['google-domains'], clash_mode: name, action: 'route', outbound },
  ];
  const searchDirect = (clashMode) => ({
    domain: search, domain_regex: searchRegex,
    ...(clashMode ? { clash_mode: clashMode } : {}),
    action: 'route', outbound: 'direct',
  });
  const gmailDirect = (clashMode) => ({
    domain: gmail, domain_suffix: gmailSuffix,
    ...(clashMode ? { clash_mode: clashMode } : {}),
    action: 'route', outbound: 'direct',
  });
  // This follows the R10 Google policy, not the alpha.28 FakeIP experiment.
  // YouTube's three independent branches are ALWAYS before Google modes.
  // The G-Gemini Gmail exception precedes the broad G-Gemini route.
  // Google GeoIP is Gemini in G-Gemini, Strategy otherwise.
  const googleRules = [
    { ...youtube, action: 'route', outbound: 'Стратегия' },
    { rule_set: ['youtube-domains'], action: 'route', outbound: 'Стратегия' },
    { ip_cidr: ['173.194.48.132/32'], action: 'route', outbound: 'Стратегия' },
    gmailDirect('G-Gemini'),
    ...mode('G-Direct', 'direct'),
    ...mode('G-Gemini', G.selector, googleGeminiLocal),
    ...mode('G-Proxy', 'Стратегия'),
    // G-Smart fixed exceptions; G-* overrides sit above them.
    searchDirect(), gmailDirect(),
    { domain: ['accounts.google.com'], action: 'route', outbound: 'direct' },
    { domain: [
      'one.google.com', 'payments.google.com', 'play.google.com',
      'subscriptionsfirstparty-pa.googleapis.com',
      'growth-pa.googleapis.com', 'applecommerce-pa.googleapis.com',
    ], action: 'route', outbound: G.selector },
    { domain: [
      'gemini.google.com', 'aistudio.google.com', 'ai.google.dev',
      'aisandbox-pa.googleapis.com', 'robinfrontend-pa.googleapis.com',
      'alkalimakersuite-pa.clients6.google.com',
      'alkalicore-pa.clients6.google.com', 'aida.googleapis.com',
      'aicode.googleapis.com', 'jnn-pa.googleapis.com',
    ], domain_suffix: [
      'gemini.google.com', 'aistudio.google.com', 'bard.google.com',
      'makersuite.google.com', 'generativelanguage.googleapis.com',
      'geller-pa.googleapis.com', 'proactivebackend-pa.googleapis.com',
      'generativeai.google', 'notebooklm.google', 'notebooklm.google.com',
      'notebook.google',
    ], action: 'route', outbound: G.selector },
    // R10 explicit product hosts include share.gemini.google outside the
    // four broad Google suffixes. Earlier Search/Gmail/OAuth rules still win.
    { domain: [...googleExact], action: 'route', outbound: G.selector },
    { domain_suffix: ['google.com', 'googleapis.com', 'gstatic.com', 'googleusercontent.com',
      'app-analytics-services.com'],
      action: 'route', outbound: G.selector },
    { rule_set: ['google-domains'], action: 'route', outbound: G.selector },
    // G-Gemini: NotebookLM can reach Google IPs without a recoverable hostname.
    // Recognized YouTube/Gmail domain exceptions already precede this.
    // A bare shared Google IP cannot be reliably classified by product.
    { rule_set: ['google-ip'], clash_mode: 'G-Gemini',
      action: 'route', outbound: G.selector },
    // Keep G-Smart, Rule and all other modes on the established Strategy fallback.
    { rule_set: ['google-ip'], action: 'route', outbound: 'Стратегия' },
  ];
  // Put Google before general Proxy/Direct SRS. Corporate, private LAN and
  // system-level Direct/Global precedence remain unchanged.
  const rules = profile.route.rules;
  const anchor = rules.findIndex((item) =>
    Array.isArray(item.rule_set) && item.rule_set.includes(SRS.proxy[0].tag));
  if (anchor < 0) throw new Error('GEMINI_ROUTE_ANCHOR_MISSING');
  const preset = {id:'google-gemini',routeRules:googleRules,dnsCascades:[]};
  let presetDnsAnchor=profile.dns.rules.length;
  // R10's GeoSite and GeoIP are independent. Only gmode=true adds them.
  for (const [tag, resource] of [
    ['google-domains', 'geo/geosite/google.srs'],
    ['google-ip', 'geo/geoip/google.srs'],
    ['youtube-domains', 'geo/geosite/youtube.srs'],
  ]) {
    profile.route.rule_set.push({
      type: 'remote', tag, format: 'binary',
      url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/' + resource,
      update_interval: '24h', http_client: 'rules-direct',
    });
  }
  // Opt-in A/B: mirror domain-level G-Gemini routes in DNS only.
  // Preserve corporate/bootstrap and Direct/Global priority. IP-only routes
  // cannot match a DNS question; endpoint domain_resolver stays unchanged.
  if (geminiDns) {
    const primary = 'gemini-google-doh';
    const reserve = 'gemini-cloudflare-doh';
    profile.dns.servers.push(
      dnsDoh(primary, '8.8.8.8', 'dns.google', G.selector),
      dnsDoh(reserve, '1.1.1.1', 'cloudflare-dns.com', G.selector),
    );
    const inMode = (matcher) => ({ ...structuredClone(matcher), clash_mode: 'G-Gemini' });
    const cascade = (matcher, id, first, second) =>
      preset.dnsCascades.push({id,scope:inMode(matcher),servers:[first,second]});
    cascade(youtube, 'gemini-youtube-local', DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve);
    cascade({ rule_set: ['youtube-domains'] }, 'gemini-youtube-srs', DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve);
    cascade({ domain: gmail, domain_suffix: gmailSuffix }, 'gemini-gmail', DNS_TAGS.direct.primary, DNS_TAGS.direct.reserve);
    cascade(googleGeminiLocal, 'gemini-google-local', primary, reserve);
    cascade({ rule_set: ['google-domains'] }, 'gemini-google-srs', primary, reserve);
    const dnsAnchor = profile.dns.rules.findIndex(rule => rule.tag === 'dns-eval-apple-direct');
    if (dnsAnchor < 0) throw new Error('GEMINI_DNS_ANCHOR_MISSING');
    presetDnsAnchor=dnsAnchor;
  }
  const compiledPreset=compilePresetRules(profile,preset,{route:anchor,dns:presetDnsAnchor});
  profile.route.rules=compiledPreset.route.rules;
  profile.dns.rules=compiledPreset.dns.rules;
  profile.experimental.clash_api.default_mode = 'G-Smart';

  // The stage-2 validator uses this construction context only after emission.
  return { G, exits, viaRussia, viaStrategy, russiaTransport, russiaResolver, createdRussia };
}

// Add logical pairs only after the original profile and Gemini graph have
// passed their existing validators. Leaves and masks remain unchanged.
function groupProviderFallbacks(profile, pairs, accepted, chainSourceByTag, interrupt) {
  const byTag = new Map(profile.outbounds.map(n => [n.tag,n]));
  const occupied = new Set([...byTag.keys(), ...(profile.endpoints || []).map(n=>n.tag)]
    .map(t=>t.toLocaleLowerCase('ru-RU')));
  const base = byTag.get('Авто · Базовая');
  const strategy = byTag.get('Стратегия');
  const directMembers = new Set(base?.outbounds || []);
  const chainTags = new Map([...chainSourceByTag].map(([tag,source])=>[source,tag]));
  const family = tag => tag.replace(/ #\d+$/, '').toLocaleLowerCase('ru-RU');
  const used = new Set();
  let grouped = 0;
  const add = (name, primary, backup, parents, interval, idleTimeout) => {
    if (!name || name.length > 150 || occupied.has(name.toLocaleLowerCase('ru-RU')) ||
        !primary || !backup || primary === backup ||
        byTag.get(primary)?.type !== 'vless' || byTag.get(backup)?.type !== 'vless' ||
        parents.some(p => !p || !p.outbounds.includes(primary) || !p.outbounds.includes(backup))) return false;
    // One logical outbound using LX.40 fastest with explicit hold. Initial selection
    // uses healthy RTT, then holds until failure or confirmed degradation.
    // No provider-priority preference or automatic failback. The leaves stay intact.
    const group = {type:'urltest',tag:name,outbounds:[primary,backup],
      mode:'fastest',tolerance:false,url:AUTO_TEST_URL,
      interval,idle_timeout:idleTimeout,interrupt_exist_connections:interrupt};
    // Preserve the first position of the pair and all other members.
    for (const parent of parents) {
      const first = Math.min(parent.outbounds.indexOf(primary),parent.outbounds.indexOf(backup));
      parent.outbounds = parent.outbounds.filter(t=>t!==primary && t!==backup);
      parent.outbounds.splice(first,0,name);
      if (parent.default === primary || parent.default === backup) parent.default = name;
    }
    profile.outbounds.push(group);
    byTag.set(name,group);
    occupied.add(name.toLocaleLowerCase('ru-RU'));
    return true;
  };
  for (const pair of pairs) {
    const primary = accepted.get(pair.primary);
    const backup = accepted.get(pair.backup);
    if (!primary || !backup || used.has(primary) || used.has(backup) ||
        !directMembers.has(primary) || !directMembers.has(backup) ||
        family(primary)!==family(pair.name) || family(backup)!==family(pair.name)) continue;
    // Ambiguous repeated associations remain flat. Never guess roles.
    if (pairs.filter(p=>family(p.name)===family(pair.name)).length !== 1) continue;
    if (!add(pair.name,primary,backup,[base,strategy],'30s',AUTO_IDLE_TIMEOUT)) continue;
    used.add(primary); used.add(backup); grouped++;
    const chainPrimary = chainTags.get(primary), chainBackup = chainTags.get(backup);
    if (chainPrimary && chainBackup) {
      const chainAuto = byTag.get(RUSSIA_CHAIN.groupTag), chainManual = byTag.get(RUSSIA_CHAIN.manualTag);
      add('Ru 🔗 '+pair.name,chainPrimary,chainBackup,[chainAuto,chainManual],
        chainAuto?.interval || AUTO_INTERVAL,chainAuto?.idle_timeout || AUTO_IDLE_TIMEOUT);
    }
  }
  // Validate the new graph independently without weakening pre-existing
  // validators. No generated group may reference missing nodes or itself.
  for (const n of profile.outbounds) {
    if (!Array.isArray(n.outbounds)) continue;
    if (new Set(n.outbounds).size !== n.outbounds.length || n.outbounds.some(t=>!byTag.has(t)||t===n.tag) ||
        (n.default && !n.outbounds.includes(n.default)) ||
        (n.priority_outbounds || []).some(t=>!n.outbounds.includes(t))) throw Error('PROVIDER_FALLBACK_GRAPH_INVALID');
  }
  console.warn('PROVIDER_FALLBACK_AUDIT',JSON.stringify({grouped}));
}

// GEN-002 (Issue #30, item 3): drop exact-domain entries that an earlier
// unconditional domain-family route rule already matches with the SAME
// outbound. sing-box evaluates route rules first-match, and inside one rule
// the domain-family fields are OR-combined, so such entries are
// behavior-neutral duplicates. Entries shadowed by a DIFFERENT outbound are
// kept: they document intentional precedence (Search/Gmail/OAuth before the
// broad Google route). Rules are never created or reordered; a rule left
// without any domain-family matcher is removed entirely. Mode-scoped
// (clash_mode) and non-pure rules are never touched.
function dedupeRouteExactDomains(profile) {
  const rules = profile.route.rules;
  const allowedKeys = new Set(['action', 'outbound', 'domain', 'domain_suffix', 'domain_keyword', 'domain_regex']);
  const isPureDomainRule = (rule) => rule.action === 'route' && rule.clash_mode === undefined &&
    rule.invert === undefined &&
    Object.keys(rule).every((key) => allowedKeys.has(key)) &&
    Boolean(rule.domain || rule.domain_suffix || rule.domain_keyword || rule.domain_regex);
  const covers = [];
  let dropped = 0;
  const provenance = [];
  for (let index = 0; index < rules.length; index++) {
    const rule = rules[index];
    if (!isPureDomainRule(rule)) continue;
    if (Array.isArray(rule.domain) && rule.domain.length) {
      const kept = [];
      for (const domain of rule.domain) {
        const cover = covers.find((entry) => entry.exact.has(domain) ||
          entry.suffixes.some((suffix) => domain === suffix || domain.endsWith('.' + suffix)));
        if (cover && cover.outbound === rule.outbound) {
          dropped++;
          provenance.push({ domain, outbound: rule.outbound });
        } else {
          kept.push(domain);
        }
      }
      if (kept.length !== rule.domain.length) {
        if (kept.length) {
          rule.domain = kept;
        } else if (rule.domain_suffix || rule.domain_keyword || rule.domain_regex) {
          delete rule.domain;
        } else {
          rules.splice(index, 1);
          index--;
          continue;
        }
      }
    }
    covers.push({ exact: new Set(rule.domain || []), suffixes: rule.domain_suffix || [], outbound: rule.outbound });
  }
  if (dropped) console.warn('ROUTE_DEDUPE_SOURCE_AUDIT', JSON.stringify({ dropped, provenance }));
}

function buildProfile(subscription, env = process.env, options = {}) {
  const interrupt = options.interrupt === true;
  const tolerance = options.tolerance;
  if (tolerance !== undefined && (!Number.isInteger(tolerance) || tolerance < 1 || tolerance > 65535)) {
    throw new Error('INVALID_URLTEST_TOLERANCE');
  }
  const toleranceOption = { tolerance: false };
  const whiteEnabled = options.white !== false;
  const ruchainEnabled = options.ruchain === true;
  // Primary Rubytech access and demo CD are independent opt-in tunnels.
  const includeCorp = options.corp === true;
  const includeDemo = options.corpDemo === true;
  const windows = options.platform === 'windows';
  const tailEnabled = options.tail === true;
  const tailVpn = options.tailVpn === true;
  if (tailVpn && !tailEnabled) throw new Error('TAIL_VPN_REQUIRES_TAIL');
  const localdevEnabled = options.localdev === true;
  if (windows && localdevEnabled) throw new Error('LOCALDEV_IOS_ONLY');
  const corpDnsDynamic = includeCorp &&
    (env.CORP_DNS_DYNAMIC === true ||
     String(env.CORP_DNS_DYNAMIC ?? '').toLowerCase() === 'true');
  // A/B diagnostics: only direct Base VLESS dialers change; White, Russia
  // first-hop and second-hop chain copies retain the production 2s timeout.
  const diagTimeout = options.diagTimeout === undefined ? 2 : options.diagTimeout;
  if (diagTimeout !== 2 && diagTimeout !== 6) throw new Error('INVALID_DIAG_TIMEOUT');
  const diagLog = options.diagLog === true;
  const diagUkIps = options.diagUkIps === true;
  // Opt-in for the experimental LX core; stock LX rejects this dialer field.
  const ipRace = options.ipRace === true;
  // A/B test: apply the same record-level ClientHello fragmentation used by detours
  // to direct TLS+REALITY Base/White nodes only; default profile is unchanged.
  const directFrag = options.directFrag === true;
  // Independent A/B switch; preserves explicitly classical nodes and verified
  // unsupported uTLS fingerprints rather than breaking the entire pool.
  const hybridCheck = options.hybridCheck === true;
  // Filter by normalized transport before building any Base, White, Ru or Gemini graph.
  const noXhttp = options.noXhttp === true;
  const excludedParts = parseNameParts(env.EXCLUDED_NODE_NAME_PARTS, DEFAULT_EXCLUDED_NODE_NAME_PARTS);
  const whitelistParts = parseNameParts(env.WHITELIST_NODE_NAME_PARTS, DEFAULT_WHITELIST_NODE_NAME_PARTS);
  const russiaParts = parseNameParts(env.RUSSIA_CHAIN_NODE_NAME_PARTS, DEFAULT_RUSSIA_CHAIN_NODE_NAME_PARTS);
  const hardExcluded = parseNameParts(HARD_SERVICE_MARKERS.join('|'), '');
  // Source providers label valid White VLESS servers as "Белый список …".
  // Broad service tokens "список/списки" must not delete such nodes.
  const listMarkers = new Set(['список', 'списки']);
  const strictServiceMarkers = hardExcluded.filter((part) => !listMarkers.has(part));
  const listServiceMarkers = hardExcluded.filter((part) => listMarkers.has(part));
  const usedTags = new Set([
    'direct', 'стратегия', 'авто · базовая', 'авто · белые',
    'авто · база → белые', RUSSIA_CHAIN.transportTag,
    RUSSIA_CHAIN.transportAutoTag, RUSSIA_CHAIN.groupTag, RUSSIA_CHAIN.manualTag,
    UK_IP_DIAGNOSTIC.autoTag, UK_IP_DIAGNOSTIC.selectorTag,
    CORPORATE_VPN.tag, CORPORATE_VPN.demoTag,
    ...(tailEnabled ? ['tailscale'] : []),
  ].map((tag) => tag.toLocaleLowerCase('ru-RU')));
  const nodes = [];
  const russiaNodes = [];

  const studio=options.studio||null;
  const providerPairs = studio ? studio.pairs : options.fallback === true ? [] : null;
  const acceptedSourceTags = new Map(), studioWhiteTags=new Set(), studioGeminiTags=new Set(), studioClaudeTags=new Set();
  const subscriptionNodes = studio ? studio.accepted : parseSubscription(subscription, options.finalMaskExtended === true, options.dedup === true, providerPairs).filter((node) =>
    !noXhttp || node.transport?.type !== 'xhttp');
  if(studio)for(const n of studio.bridge){if(!studio.accepted.includes(n)){delete n.sourceFinalMask;delete n.sourceFinalMaskExt;}}
  const finalMaskByTag = new Map();
  const extendedMaskByTag = new Map();
  const seenConnections = new Set();
  const geminiKeywords = parseNameParts(env.GEMINI_NODES, '');
  for (const node of subscriptionNodes) {
    const sourceFinalMask = node.sourceFinalMask;
    delete node.sourceFinalMask;
    const sourceFinalMaskExt = node.sourceFinalMaskExt;
    delete node.sourceFinalMaskExt;
    // Russia extraction is opt-in and uses literal node-name text, not a flag.
    // A White node may carry a Russian flag without being a Russia transport.
    const decision=studio?.decisions.get(node);
    const isRussiaNode = decision ? decision.russia : ruchainEnabled && nameMatchesLiteral(node.tag, russiaParts);
    const isWhiteNode = decision ? decision.white : nameMatches(node.tag, whitelistParts);
    if(!studio){
    if (isWhiteNode && !whiteEnabled) continue;
    if (!isRussiaNode && nameMatches(node.tag, excludedParts)) continue;
    if (nameMatches(node.tag, strictServiceMarkers)) continue;
    if (!isWhiteNode && nameMatches(node.tag, listServiceMarkers)) continue;
    }

    // Deduplicate only identical, same-name-family eligible source nodes.
    // Keep the first original tag (including #1), distinct aliases/pools,
    // SNI, transports, credentials and source mask differences. Run before
    // chain/diagnostic cloning and never deduplicate generated detours.
    if (!studio && options.dedup === true) {
      const family = node.tag.replace(/ #\d+$/, '').toLocaleLowerCase('ru-RU');
      const gemini = options.gmode === true && nameMatches(node.tag, geminiKeywords);
      const key = JSON.stringify([family, isRussiaNode, isWhiteNode, gemini,
        createArchiveFingerprint({...node, sourceFinalMask, sourceFinalMaskExt})]);
      if (seenConnections.has(key)) continue;
      seenConnections.add(key);
    }
    const tag = uniqueOutboundTag(node.tag, usedTags);
    const normalizedNode = { ...node, tag };
    if (providerPairs && (!studio||decision.legacy) && !isRussiaNode && !isWhiteNode) acceptedSourceTags.set(node.tag,tag);
    if(studio)studio.outboundIDs.set(tag,decision.id);
    if(studio&&(studio.active?isWhiteNode:nameMatches(tag,whitelistParts)))studioWhiteTags.add(tag);
    if(studio&&decision.gemini)studioGeminiTags.add(tag);
    if(studio&&decision.claude)studioClaudeTags.add(tag);
    if (isIP(node.server) === 0) normalizedNode.domain_resolver = { server: DNS_TAGS.bootstrap.resolver };
    if (isRussiaNode) russiaNodes.push(normalizedNode);
    else {
      nodes.push(normalizedNode);
      if (sourceFinalMaskExt) extendedMaskByTag.set(tag,sourceFinalMaskExt);
      if (sourceFinalMask && normalizedNode.tls?.enabled && !normalizedNode.transport && !normalizedNode.detour) {
        finalMaskByTag.set(tag, sourceFinalMask);
      }
    }
  }

  if (!nodes.length) throw new Error('NO_NODES_AFTER_EXCLUSIONS');

  // Keep the established Base/White source pools. White defaults to enabled
  // for backward compatibility and can be explicitly disabled with white=false.
  const baseNodes = nodes.filter((node) => studio ? !studioWhiteTags.has(node.tag) : !nameMatches(node.tag, whitelistParts));
  const whiteNodes = nodes.filter((node) => studio ? studioWhiteTags.has(node.tag) : nameMatches(node.tag, whitelistParts));

  // Compare nine fixed IPs of the SAME UK server, never changing the VLESS
  // credentials, TLS/REALITY decoy, transport or flow. Bypass DNS for this
  // diagnostic leg while keeping the source domain/SNI semantics intact.
  const ukSource = diagUkIps
    ? baseNodes.find((node) => node.server === UK_IP_DIAGNOSTIC.host)
    : undefined;
  if (diagUkIps && !ukSource) throw new Error('UK_IP_DIAGNOSTIC_SOURCE_MISSING');
  const ukIpNodes = ukSource
    ? UK_IP_DIAGNOSTIC.addresses.map((address, index) => {
      const node = structuredClone(ukSource);
      node.tag = uniqueOutboundTag(
        '🇬🇧 IP' + String(index + 1).padStart(2, '0') + ' · ' + address, usedTags);
      if(studio)studio.outboundIDs.set(node.tag,studio.outboundIDs.get(ukSource.tag));
      node.server = address;
      node.connect_timeout = VLESS_CONNECT_TIMEOUT;
      delete node.domain_resolver;
      // If the source omitted server_name, its former effective TLS hostname
      // was its VLESS domain; never let the diagnostic IP become the SNI.
      if (node.tls?.enabled && !node.tls.server_name) node.tls.server_name = ukSource.server;
      return node;
    })
    : [];
  if (ruchainEnabled && !russiaNodes.length) throw new Error('RUSSIA_CHAIN_NODES_MISSING');
  if (ruchainEnabled && !baseNodes.length) throw new Error('RUSSIA_CHAIN_BASE_NODES_MISSING');

  // The second hop mirrors Авто · Базовая exactly: White exits never enter it.
  // Each copy preserves the source VLESS payload and uses standard detour.
  const chainSourceByTag = new Map();
  const chainOutbounds = ruchainEnabled
    ? baseNodes.map((node) => {
      const tag = uniqueOutboundTag('Ru 🔗 ' + node.tag, usedTags);
      chainSourceByTag.set(tag, node.tag);
      if(studio)studio.outboundIDs.set(tag,studio.outboundIDs.get(node.tag));
      const chainNode = {
        ...node,
        tag,
        detour: RUSSIA_CHAIN.transportTag,
      };
      // LX.35 no longer enables record fragmentation automatically on detours.
      if (node.tls?.enabled) chainNode.tls = { ...node.tls, record_fragment: true };
      if (node.domain_resolver) {
        chainNode.domain_resolver = { server: RUSSIA_CHAIN.resolverTag };
      }
      return chainNode;
    })
    : [];

  // Clone chain exits first, then change only direct Base dialers for the
  // 6-second experiment. This preserves the existing 2s chain baseline.
  if (diagTimeout === 6) {
    for (const node of baseNodes) node.connect_timeout = '6s';
  }

  // Enable only on DIRECT Base outbounds with DNS hostnames, after creating
  // Russia detour and fixed-IP diagnostic copies. Old clients remain supported
  // when ip_race is omitted; White/Russia/second hops are never raced.
  if (ipRace) {
    for (const node of baseNodes) {
      if (isIP(node.server) === 0 && node.detour === undefined && node.tcp_fast_open !== true) {
        node.tcp_concurrent = true;
      }
    }
  }

  // Apply after building Russia-chain and fixed-IP diagnostic copies: those
  // stay untouched, so the A/B experiment changes only ordinary direct paths.
  if (directFrag) {
    for (const node of [...baseNodes, ...whiteNodes]) {
      if (node.tls?.enabled && node.tls.reality?.enabled && !node.transport && !node.detour) {
        // Clone nested TLS config: Ru 🔗 copies retain the original object.
        // Mutating it would unintentionally enable the experiment on detours.
        node.tls = { ...node.tls, record_fragment: true };
      }
    }
  }

  // Apply strict hybrid verification only after chain and fixed-IP clones are made.
  // Clone both nested layers so the experiment cannot leak into Ru 🔗 copies.
  if (hybridCheck) {
    const counts = {};
    let enforced = 0, skipped = 0, classical = 0;
    for (const node of [...baseNodes, ...whiteNodes]) {
      if (node.tls?.reality?.enabled !== true) continue;
      const fp = String(node.tls.utls?.fingerprint || '(missing)').toLowerCase();
      counts[fp] = (counts[fp] || 0) + 1;
      if (node.tls.reality.key_share === 'classical') { classical++; continue; }
      if (!eligibleDirectHybrid(node)) { skipped++; continue; }
      node.tls = { ...node.tls, reality: { ...node.tls.reality, key_share: 'hybrid' } };
      enforced++;
    }
    // Never print node tags, subscription URLs, credentials or endpoint addresses.
    console.warn('HYBRID_FINGERPRINT_AUDIT', JSON.stringify({ counts, enforced, skipped, classical }));
  }

  const outbounds = [{ type: 'direct', tag: 'direct' }];
  const selectorOutbounds = [];

  for (const [tag, members] of [
    ['Авто · Базовая', baseNodes],
    ['Авто · Белые', whiteNodes],
  ]) {
    if (!members.length) continue;
    selectorOutbounds.push(tag);
    outbounds.push({
      type: 'urltest',
      tag,
      outbounds: members.map((node) => node.tag),
      mode: 'fastest',
      url: AUTO_TEST_URL,
      interval: AUTO_INTERVAL,
      idle_timeout: AUTO_IDLE_TIMEOUT,
      ...toleranceOption,
      interrupt_exist_connections: interrupt,
    });
  }

  if (ruchainEnabled) {
    // First-hop control: Auto URLTest is one option, both Russia nodes remain
    // independently selectable so a successful probe is never the only choice.
    outbounds.push({
      type: 'urltest',
      tag: RUSSIA_CHAIN.transportAutoTag,
      outbounds: russiaNodes.map((node) => node.tag),
      mode: 'fastest',
      url: AUTO_TEST_URL,
      interval: AUTO_INTERVAL,
      idle_timeout: AUTO_IDLE_TIMEOUT,
      ...toleranceOption,
      interrupt_exist_connections: interrupt,
    });
    outbounds.push({
      type: 'selector',
      tag: RUSSIA_CHAIN.transportTag,
      outbounds: [RUSSIA_CHAIN.transportAutoTag, ...russiaNodes.map((node) => node.tag)],
      default: RUSSIA_CHAIN.transportAutoTag,
      interrupt_exist_connections: interrupt,
    });

    // Second-hop Auto tests complete VLESS-detour paths through the selected
    // first hop. The sibling selector exposes the same exits for manual choice.
    outbounds.push({
      type: 'urltest',
      tag: RUSSIA_CHAIN.groupTag,
      outbounds: chainOutbounds.map((item) => item.tag),
      mode: 'fastest',
      url: AUTO_TEST_URL,
      // Preserve gmode=false byte-for-byte (including standalone ruchain=true).
      interval: options.gmode === true ? CHAIN_URLTEST_INTERVAL : AUTO_INTERVAL,
      idle_timeout: options.gmode === true ? CHAIN_URLTEST_IDLE_TIMEOUT : AUTO_IDLE_TIMEOUT,
      ...toleranceOption,
      interrupt_exist_connections: interrupt,
    });
    outbounds.push({
      type: 'selector',
      tag: RUSSIA_CHAIN.manualTag,
      outbounds: chainOutbounds.map((item) => item.tag),
      default: chainOutbounds[0].tag,
      interrupt_exist_connections: interrupt,
    });
    selectorOutbounds.push(RUSSIA_CHAIN.groupTag, RUSSIA_CHAIN.manualTag);
  }

  if (ukIpNodes.length) {
    outbounds.push({
      type: 'urltest',
      tag: UK_IP_DIAGNOSTIC.autoTag,
      outbounds: ukIpNodes.map((node) => node.tag),
      mode: 'fastest',
      url: AUTO_TEST_URL,
      interval: AUTO_INTERVAL,
      idle_timeout: AUTO_IDLE_TIMEOUT,
      ...toleranceOption,
      interrupt_exist_connections: interrupt,
    });
    outbounds.push({
      type: 'selector',
      tag: UK_IP_DIAGNOSTIC.selectorTag,
      outbounds: [UK_IP_DIAGNOSTIC.autoTag, ...ukIpNodes.map((node) => node.tag)],
      default: UK_IP_DIAGNOSTIC.autoTag,
      interrupt_exist_connections: interrupt,
    });
    selectorOutbounds.push(UK_IP_DIAGNOSTIC.selectorTag);
  }

  // Keep automatic controls first; direct Base leaves (including resolved FB
  // aliases) precede White leaves, regardless of subscription ordering.
  selectorOutbounds.push(...baseNodes.map((node) => node.tag), ...whiteNodes.map((node) => node.tag));
  outbounds.splice(1, 0, {
    type: 'selector',
    tag: 'Стратегия',
    outbounds: selectorOutbounds,
    default: baseNodes.length ? 'Авто · Базовая' : 'Авто · Белые',
    interrupt_exist_connections: interrupt,
  });
  outbounds.push(...russiaNodes, ...nodes, ...chainOutbounds, ...ukIpNodes);

  const bootstrapDomains = [...new Set(
    [...nodes, ...russiaNodes]
      .filter((node) => isIP(node.server) === 0)
      .map((node) => node.server),
  )];
  const profile = {
    log: { level: diagLog ? 'debug' : 'info', timestamp: true },
    inbounds: [{
      type: 'tun',
      tag: 'iphone-tun',
      address: ['172.19.0.1/30'],
      auto_route: true,
      dns_mode: 'hijack',
      ...(localdevEnabled ? { loopback_address: [LOCALDEV_PEER] } : {}),
      ...(windows ? { strict_route: true } : {}),
    }],
    outbounds,
    ...((includeCorp || includeDemo || tailEnabled) ? {
      endpoints: [
        ...(includeCorp ? [corporateEndpoint()] : []),
        ...(includeDemo ? [corporateEndpoint(true)] : []),
        ...(tailEnabled ? [tailscaleEndpoint(options.tailVpn === true)] : []),
      ],
    } : {}),
    dns: buildDnsConfiguration(bootstrapDomains, chainOutbounds.length > 0, includeCorp, includeDemo, corpDnsDynamic, tailEnabled),
    route: buildRouteConfiguration(includeCorp, includeDemo, options.torrentDirect === true, tailEnabled, localdevEnabled),
    http_clients: [{ tag: 'rules-direct' }],
    ...(options.sniffGuard === true ? {
      lx: { sniff_guard: {
        nodes: { outbound_type: ['vless'], sni_mismatch: true },
        override: false,
        tls: { method: 'record_fragment' },
      } },
    } : {}),
    experimental: {
      clash_api: {
        external_controller: '127.0.0.1:9090',
        default_mode: 'Rule',
      },
      cache_file: {
        enabled: true,
        store_dns: false,
      },
    },
  };

  validateGeneratedProfile(profile, chainSourceByTag, {
    diagTimeout, diagLog, diagUkIps, ipRace, directFrag, hybridCheck, interrupt, tolerance,
    corp: includeCorp, corpDemo: includeDemo, corpDnsDynamic, windows, tail: tailEnabled, tailVpn, localdev: localdevEnabled,
  });
  if (options.gmode === true) {
    // Stage 1 remains the original base-profile validator. Stage 2 validates
    // the complete Gemini graph before the independent direct FinalMask A/B.
    const geminiContext = enableGeminiProfile(profile, subscriptionNodes, env, options.geminiDns === true, interrupt, tolerance, studio, studioGeminiTags);
    validateGeminiExtension(profile, geminiContext, { diagTimeout, ipRace, directFrag, hybridCheck, interrupt, tolerance });
  }
  if (options.cmode === true) {
    // SVC-001: independent Claude preset, validated as its own stage 2 graph.
    const claudeContext = enableClaudeProfile(profile, subscriptionNodes, env, interrupt, tolerance, studio, studioClaudeTags);
    validateClaudeExtension(profile, claudeContext, { interrupt, tolerance });
  }
  if (options.finalMaskExtended === true) {
    let applied = 0, skipped = 0;
    for (const node of profile.outbounds) {
      const mask = extendedMaskByTag.get(node.tag);
      if (!mask || node.type !== 'vless') continue;
      if (applyExtendedFinalMask(node,mask,options)) applied++; else skipped++;
    }
    console.warn('FINALMASK_EXTENDED_SOURCE_AUDIT', JSON.stringify({applied,skipped}));
  } else if (options.finalMask === true) {
    let applied = 0;
    for (const node of profile.outbounds) {
      const mask = finalMaskByTag.get(node.tag);
      if (mask && node.type === 'vless' && node.tls?.enabled && !node.detour && !node.transport) {
        node.tls = { ...node.tls, finalmask_fragment: { ...mask } };
        applied++;
      }
    }
    // No endpoint, credential or subscription information in diagnostics.
    console.warn('FINALMASK_SOURCE_AUDIT', JSON.stringify({ applied }));
  }
  if (providerPairs) groupProviderFallbacks(profile,providerPairs,acceptedSourceTags,chainSourceByTag,interrupt);
  if (profile.outbounds.some((node) => ['selector', 'urltest'].includes(node.type) &&
      node.interrupt_exist_connections !== interrupt)) {
    throw new Error('INTERRUPT_POLICY_MISMATCH');
  }
  // GEN-002 (#30 item 3): run after every extension so the whole emitted
  // rule list is deduplicated deterministically. Output-only pass.
  dedupeRouteExactDomains(profile);
  return profile;
}



// V2-19: independent post-Gemini validation. The legacy/base validator is
// deliberately NOT widened; gmode=false is built by the original path.
function validateGeminiExtension(profile, context, options = {}) {
  const { G, exits, viaRussia, viaStrategy, russiaTransport, russiaResolver, createdRussia } = context;
  const outbounds = profile.outbounds || [];
  const byTag = new Map(outbounds.map((node) => [node.tag, node]));
  const endpoints = profile.endpoints || [];
  const endpointTags = new Set(endpoints.map((node) => node.tag));
  const names = [...byTag.keys(), ...endpointTags];
  if (byTag.size !== outbounds.length || new Set(names).size !== names.length ||
      new Set(names.map((x) => x.toLocaleLowerCase('ru-RU'))).size !== names.length) {
    throw new Error('GEMINI_DUPLICATE_OUTBOUND_TAG');
  }
  const selector = byTag.get(G.selector);
  const auto = byTag.get(G.auto);
  const directTags = exits.map((node) => node.tag);
  const chainTags = viaRussia.map((node) => node.tag);
  const strategyTags = viaStrategy.map((node) => node.tag);
  const expectedPaths = [...directTags, ...chainTags, ...strategyTags];
  const expectedSelector = [G.auto, ...expectedPaths];
  const equals = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  if (!directTags.length || directTags.length !== chainTags.length || directTags.length !== strategyTags.length ||
      selector?.type !== 'selector' || selector.default !== G.auto ||
      !equals(selector.outbounds, expectedSelector) ||
      selector.interrupt_exist_connections !== (options.interrupt === true)) {
    throw new Error('GEMINI_SELECTOR_TOPOLOGY_INVALID');
  }
  if (auto?.type !== 'urltest' || auto.mode !== 'fastest' ||
      auto.url !== G.testUrl || !auto.outbounds?.length ||
      auto.idle_timeout !== CHAIN_URLTEST_IDLE_TIMEOUT ||
      auto.interrupt_exist_connections !== (options.interrupt === true)) {
    throw new Error('GEMINI_URLTEST_INVALID');
  }
  if (auto.interval !== CHAIN_URLTEST_INTERVAL) throw new Error('GEMINI_CHAIN_INTERVAL_INVALID');
  if (outbounds.filter((item) => item.type === 'urltest').some((item) => item.tolerance !== false)) {
    throw new Error('GEMINI_URLTEST_TOLERANCE_INVALID');
  }
  // Same exact path list is available in Auto and directly under Gemini,
  // without another selector layer. The array order is a stable UI contract,
  // NOT a guaranteed direct-first failover priority.
  if (!equals(auto.outbounds, expectedPaths)) {
    throw new Error('GEMINI_GROUP_MEMBERSHIP_INVALID');
  }
  if (outbounds.some((node) => node.tag === 'Gemini • Выбор' ||
      node.tag === 'Gemini • Прямые' ||
      node.tag === 'Gemini • Через Россию')) {
    throw new Error('GEMINI_REDUNDANT_URLTEST_GROUP');
  }
  if (outbounds.some((node) => node.tag === 'Gemini • Через Стратегию' ||
      String(node.tag).startsWith('Gemini • Транспорт '))) {
    throw new Error('GEMINI_REDUNDANT_STRATEGY_GROUP');
  }

  const strategy = byTag.get('Стратегия');
  const sourcePools = ['Авто · Базовая', 'Авто · Белые'].map((tag) => byTag.get(tag)).filter(Boolean);
  const strip = ({ tag, detour, domain_resolver, connect_timeout, tcp_concurrent, ...rest }) => rest;
  const chains = [
    { clones: viaRussia, detour: russiaTransport, resolver: russiaResolver },
    { clones: viaStrategy, detour: 'Стратегия', resolver: DNS_TAGS.proxy.primary },
  ];
  for (const { clones, detour, resolver } of chains) {
    for (const [index, clone] of clones.entries()) {
      const emitted = byTag.get(clone.tag);
      const source = byTag.get(exits[index].tag);
      if (!emitted || !source || emitted.type !== 'vless' || source.type !== 'vless' ||
          emitted.detour !== detour ||
          emitted.connect_timeout !== VLESS_CONNECT_TIMEOUT) {
        throw new Error('GEMINI_CHAIN_DETOUR_INVALID');
      }
      if (emitted.tcp_concurrent !== undefined) {
        throw new Error('GEMINI_CHAIN_EXPERIMENT_LEAK');
      }
      const expectedPayload = strip(source);
      if (expectedPayload.tls?.enabled) {
        expectedPayload.tls = { ...expectedPayload.tls, record_fragment: true };
        if (emitted.tls?.record_fragment !== true) throw new Error('GEMINI_CHAIN_FRAGMENT_REQUIRED');
      } else if (emitted.tls?.record_fragment !== undefined) {
        throw new Error('GEMINI_CHAIN_EXPERIMENT_LEAK');
      }
      if (!equals(strip(emitted), expectedPayload)) throw new Error('GEMINI_CHAIN_PAYLOAD_MISMATCH');
      if (isIP(emitted.server) === 0 ?
          emitted.domain_resolver?.server !== resolver :
          emitted.domain_resolver !== undefined) throw new Error('GEMINI_CHAIN_RESOLVER_INVALID');
      if (strategy.outbounds.includes(emitted.tag) ||
          sourcePools.some((pool) => pool.outbounds.includes(emitted.tag))) {
        throw new Error('GEMINI_CLONE_IN_SOURCE_POOL');
      }
    }
  }
  for (const exit of exits) {
    const node = byTag.get(exit.tag);
    if (!node || node.type !== 'vless' || node.detour !== undefined) {
      throw new Error('GEMINI_DIRECT_EXIT_INVALID');
    }
  }
  const transport = byTag.get(russiaTransport);
  if (transport?.type !== 'selector' || !transport.outbounds?.length ||
      strategy.outbounds.includes(G.selector) ||
      strategy.outbounds.includes(russiaTransport)) {
    throw new Error('GEMINI_RUSSIA_TRANSPORT_INVALID');
  }
  if (createdRussia === true) {
    const firstHopTest = byTag.get(G.ruAuto);
    if (transport.default !== G.ruAuto ||
        firstHopTest?.type !== 'urltest' ||
        firstHopTest.interval !== AUTO_INTERVAL ||
        firstHopTest.url !== AUTO_TEST_URL ||
        !equals(firstHopTest.outbounds, transport.outbounds.slice(1))) {
      throw new Error('GEMINI_RUSSIA_FIRST_HOP_INVALID');
    }
    for (const tag of firstHopTest.outbounds) {
      const node = byTag.get(tag);
      if (node?.type !== 'vless' || node.detour !== undefined) {
        throw new Error('GEMINI_RUSSIA_FIRST_HOP_INVALID');
      }
    }
  } else if (russiaTransport !== RUSSIA_CHAIN.transportTag ||
      transport.default !== RUSSIA_CHAIN.transportAutoTag ||
      byTag.get(RUSSIA_CHAIN.groupTag)?.interval !== CHAIN_URLTEST_INTERVAL ||
      byTag.get(RUSSIA_CHAIN.groupTag)?.idle_timeout !== CHAIN_URLTEST_IDLE_TIMEOUT) {
    throw new Error('GEMINI_RUCHAIN_REUSE_INVALID');
  }

  // Check full post-extension references and selector/urltest graph for cycles.
  const dns = profile.dns;
  const dnsTags = new Set(dns.servers.map((server) => server.tag));
  if (dnsTags.size !== dns.servers.length) throw new Error('GEMINI_DUPLICATE_DNS_TAG');
  const ruleSets = profile.route.rule_set;
  const ruleSetTags = new Set(ruleSets.map((set) => set.tag));
  if (ruleSetTags.size !== ruleSets.length) throw new Error('GEMINI_DUPLICATE_RULESET_TAG');
  const requireOutbound = (tag) => {
    if (!byTag.has(tag) && !endpointTags.has(tag)) throw new Error('GEMINI_OUTBOUND_REFERENCE_MISSING');
  };
  for (const item of outbounds) {
    if (item.detour) requireOutbound(item.detour);
    if (item.domain_resolver && !dnsTags.has(item.domain_resolver.server)) {
      throw new Error('GEMINI_OUTBOUND_RESOLVER_MISSING');
    }
    if (item.type === 'urltest' || item.type === 'selector') {
      if (!item.outbounds?.length || new Set(item.outbounds).size !== item.outbounds.length) {
        throw new Error('GEMINI_GROUP_REFERENCE_INVALID');
      }
      for (const tag of item.outbounds) requireOutbound(tag);
      if (item.default && !item.outbounds.includes(item.default)) {
        throw new Error('GEMINI_GROUP_DEFAULT_INVALID');
      }
    }
  }
  const outboundEdges = (tag) => {
    const item = byTag.get(tag);
    return item ? [...(item.outbounds || []), ...(item.detour ? [item.detour] : [])].filter((ref) => byTag.has(ref)) : [];
  };
  const visited = new Set(), visiting = new Set();
  const walk = (tag) => {
    if (visiting.has(tag)) throw new Error('GEMINI_OUTBOUND_CYCLE');
    if (visited.has(tag)) return;
    visiting.add(tag);
    for (const next of outboundEdges(tag)) walk(next);
    visiting.delete(tag); visited.add(tag);
  };
  for (const tag of byTag.keys()) walk(tag);
  for (const item of dns.servers) {
    if (item.detour) requireOutbound(item.detour);
    if (item.type === 'group' &&
        (!item.servers?.length || item.servers.some((tag) => !dnsTags.has(tag)))) {
      throw new Error('GEMINI_DNS_GROUP_REFERENCE_INVALID');
    }
  }
  for (const item of dns.rules) {
    if (item.server && !dnsTags.has(item.server)) throw new Error('GEMINI_DNS_RULE_SERVER_MISSING');
    if (item.rule_set && item.rule_set.some((tag) => !ruleSetTags.has(tag))) {
      throw new Error('GEMINI_DNS_RULESET_MISSING');
    }
  }
  if (viaRussia.some((item) => isIP(item.server) === 0) && !dnsTags.has(russiaResolver)) {
    throw new Error('GEMINI_RUSSIA_RESOLVER_MISSING');
  }
  for (const tag of ['google-domains', 'google-ip', 'youtube-domains']) {
    const set = ruleSets.find((item) => item.tag === tag);
    if (!set || set.type !== 'remote' || set.format !== 'binary' ||
        set.http_client !== 'rules-direct' || !set.url.startsWith('https://')) {
      throw new Error('GEMINI_RULESET_INVALID');
    }
  }
  const rules = profile.route.rules;
  for (const rule of rules) {
    if (rule.outbound && !byTag.has(rule.outbound) && !endpointTags.has(rule.outbound)) {
      throw new Error('GEMINI_ROUTE_OUTBOUND_MISSING');
    }
    if (rule.rule_set && !rule.rule_set.every((tag) => ruleSetTags.has(tag))) {
      throw new Error('GEMINI_ROUTE_RULESET_MISSING');
    }
  }
  const modeIdx = (mode) => rules.flatMap((rule, index) =>
    rule.clash_mode === mode && rule.action === 'route' ? [index] : []);
  const gGemini = modeIdx('G-Gemini');
  const gDirect = modeIdx('G-Direct');
  const gProxy = modeIdx('G-Proxy');
  if (gDirect.length !== 2 || gProxy.length !== 2 || gGemini.length !== 4) {
    throw new Error('GEMINI_MODE_RULE_COUNT_INVALID');
  }
  for (const index of [...gDirect, ...gGemini, ...gProxy]) {
    const rule = rules[index];
    if ((rule.domain || rule.domain_suffix || rule.domain_regex) &&
        Array.isArray(rule.rule_set)) throw new Error('GEMINI_MODE_COMBINED_MATCHER_FORBIDDEN');
  }
  const broad = gGemini.filter((i) => rules[i].outbound === G.selector);
  const exceptions = gGemini.filter((i) => rules[i].outbound === 'direct');
  const youtubeDomainIndex = rules.findIndex((rule) => rule.domain_suffix?.includes('googlevideo.com'));
  const youtubeSrsIndex = rules.findIndex((rule) => rule.rule_set?.includes('youtube-domains'));
  if (broad.length !== 3 || exceptions.length !== 1 ||
       !rules[exceptions[0]]?.domain_suffix?.includes('gmail.com') ||
      Math.max(...exceptions) >= Math.min(...broad) ||
      youtubeDomainIndex < 0 || youtubeSrsIndex < 0 ||
      Math.max(youtubeDomainIndex, youtubeSrsIndex) >= Math.min(...gGemini, ...gDirect, ...gProxy)) {
    throw new Error('GEMINI_MODE_ORDER_INVALID');
  }
  const geminiIpIndex = rules.findIndex((rule) =>
    rule.clash_mode === 'G-Gemini' &&
    rule.rule_set?.includes('google-ip') && rule.outbound === G.selector);
  const fallbackIpIndex = rules.findIndex((rule) =>
    !rule.clash_mode && rule.rule_set?.includes('google-ip') &&
    rule.outbound === 'Стратегия');
  const googleDomainsIndex = rules.findIndex((rule) =>
    !rule.clash_mode && rule.rule_set?.includes('google-domains') &&
    rule.outbound === G.selector);
  if (geminiIpIndex < 0 || fallbackIpIndex < 0 || googleDomainsIndex < 0 ||
      googleDomainsIndex >= geminiIpIndex || geminiIpIndex >= fallbackIpIndex ||
      Math.max(...exceptions) >= geminiIpIndex) {
    throw new Error('GEMINI_GOOGLE_IP_MODE_ORDER_INVALID');
  }
  if (profile.experimental.clash_api.default_mode !== 'G-Smart') {
    throw new Error('GEMINI_DEFAULT_MODE_INVALID');
  }
}

// SVC-001 opt-in Claude preset. Mirrors the Gemini egress model: every
// selected exit gets direct, Russia-detoured and Strategy-detoured routes,
// all selectable in one flat selector with a single service URLTest. No
// country or node tag is hardcoded; CLAUDE_NODES follows the same literal
// name-parts contract as GEMINI_NODES. An empty selection is an explicit
// error, never a silent fallback to another pool.
function enableClaudeProfile(profile, subscriptionNodes, env, interrupt = false, tolerance = undefined, studio = null, claudeTags = null) {
  const keywords = parseNameParts(env.CLAUDE_NODES, '');
  if (!studio?.active && (!keywords.length || keywords.length > 32 || String(env.CLAUDE_NODES).length > 1024)) {
    throw new Error('CLAUDE_NODES_NOT_CONFIGURED');
  }
  const toleranceOption = { tolerance: false };
  const outbounds = profile.outbounds;
  const byTag = new Map(outbounds.map((item) => [item.tag, item]));
  const strategy = byTag.get('Стратегия');
  const strategyLeaves = strategy.outbounds
    .map((tag) => byTag.get(tag))
    .filter((item) => item?.type === 'vless' && !item.detour);
  const exits = strategyLeaves.filter((item) => studio?.active ? claudeTags.has(item.tag) : nameMatchesLiteral(item.tag, keywords));
  if (!exits.length) throw new Error('NO_CLAUDE_NODES_MATCHED');

  const C = Object.freeze({
    selector: 'Claude', auto: 'Claude • Авто',
    ruTransport: RUSSIA_CHAIN.transportTag,
    ruAuto: RUSSIA_CHAIN.transportAutoTag, testUrl: 'https://claude.ai/',
  });
  const used = new Set(outbounds.map((node) => node.tag.toLocaleLowerCase('ru-RU')));
  const reserve = (tag) => {
    if (used.has(tag.toLocaleLowerCase('ru-RU'))) throw new Error('CLAUDE_RESERVED_TAG_COLLISION');
    used.add(tag.toLocaleLowerCase('ru-RU'));
  };
  // A ruchain or Gemini profile already owns these bridge tags; reuse the
  // shared bridge rather than treating it as a Claude-name collision.
  Object.values(C).filter((item) => typeof item === 'string' && item !== C.testUrl)
    .forEach((tag) => {
      if ((tag === C.ruTransport || tag === C.ruAuto) && byTag.has(tag)) return;
      reserve(tag);
    });
  const createUrlTest = (tag, members, url = C.testUrl, interval = AUTO_INTERVAL) => ({
    type: 'urltest', tag, outbounds: [...members], mode: 'fastest',
    url, interval,
    idle_timeout: interval === CHAIN_URLTEST_INTERVAL ? CHAIN_URLTEST_IDLE_TIMEOUT : AUTO_IDLE_TIMEOUT,
    ...toleranceOption,
    interrupt_exist_connections: interrupt,
  });

  // Three egress forms: direct, through the shared Russia bridge and through
  // the selected Strategy. No bare Strategy, Russia or direct route is a
  // Claude exit on its own.
  const direct = exits.map((node) => node.tag);
  const viaRussia = [];
  const viaStrategy = [];
  const strategyResolver = DNS_TAGS.proxy.primary;

  // The Russia bridge is shared with ruchain and Gemini; it is created only
  // when absent, never duplicated per service.
  let russiaTransport = RUSSIA_CHAIN.transportTag;
  let russiaResolver = RUSSIA_CHAIN.resolverTag;
  const additionalRussia = [];
  const additionalRussiaDns = [];
  const createdRussia = !byTag.has(russiaTransport);
  if (createdRussia) {
    russiaTransport = C.ruTransport;
    russiaResolver = 'claude-russia-resolver';
    const russiaParts = parseNameParts(env.RUSSIA_CHAIN_NODE_NAME_PARTS, DEFAULT_RUSSIA_CHAIN_NODE_NAME_PARTS);
    const whitelistParts = parseNameParts(env.WHITELIST_NODE_NAME_PARTS, DEFAULT_WHITELIST_NODE_NAME_PARTS);
    const sourceRussia = studio ? studio.bridge : subscriptionNodes.filter((node) =>
      nameMatchesLiteral(node.tag, russiaParts) &&
      !nameMatches(node.tag, whitelistParts) &&
      !nameMatches(node.tag, ['выбор', 'осталось', 'список', 'списки']));
    if (!sourceRussia.length) throw new Error('CLAUDE_RUSSIA_TRANSPORT_MISSING');
    const ruNodes = sourceRussia.map((node) => {
      const copy = structuredClone(node);
      // Show the original Russian node name for manual bridge selection.
      copy.tag = uniqueOutboundTag(copy.tag, used);
      if(studio)studio.outboundIDs.set(copy.tag,studio.decisions.get(node)?.id);
      if (isIP(copy.server) === 0) copy.domain_resolver = { server: DNS_TAGS.bootstrap.resolver };
      return copy;
    });
    additionalRussia.push(
      createUrlTest(C.ruAuto, ruNodes.map((node) => node.tag), AUTO_TEST_URL),
      { type: 'selector', tag: russiaTransport,
        outbounds: [C.ruAuto, ...ruNodes.map((node) => node.tag)],
        default: C.ruAuto, interrupt_exist_connections: interrupt },
      ...ruNodes,
    );
    additionalRussiaDns.push(
      dnsDoh('claude-russia-cf', '1.1.1.1', 'cloudflare-dns.com', russiaTransport),
      dnsDoh('claude-russia-google', '8.8.8.8', 'dns.google', russiaTransport),
      dnsGroup(russiaResolver, ['claude-russia-cf', 'claude-russia-google']),
    );
  } else if (!profile.dns.servers.some((server) => server.tag === RUSSIA_CHAIN.resolverTag)) {
    // The bridge exists but was created by Gemini, whose dedicated resolver
    // carries a different tag. Add an independent Claude resolver through
    // the same shared bridge instead of reusing or duplicating it.
    russiaResolver = 'claude-russia-resolver';
    additionalRussiaDns.push(
      dnsDoh('claude-russia-cf', '1.1.1.1', 'cloudflare-dns.com', russiaTransport),
      dnsDoh('claude-russia-google', '8.8.8.8', 'dns.google', russiaTransport),
      dnsGroup(russiaResolver, ['claude-russia-cf', 'claude-russia-google']),
    );
  }
  for (const exit of exits) {
    const node = structuredClone(exit);
    node.tag = uniqueOutboundTag('Claude R 🔗 ' + exit.tag, used);
    if(studio)studio.outboundIDs.set(node.tag,studio.outboundIDs.get(exit.tag));
    node.detour = russiaTransport;
    node.connect_timeout = VLESS_CONNECT_TIMEOUT;
    delete node.tcp_concurrent;
    // Preserve the pre-LX.35 automatic detour fragmentation explicitly.
    if (node.tls?.enabled) node.tls = { ...node.tls, record_fragment: true };
    if (isIP(exit.server) === 0) node.domain_resolver = { server: russiaResolver };
    viaRussia.push(node);
    const strategyNode = structuredClone(node);
    strategyNode.tag = uniqueOutboundTag('Claude S 🔗 ' + exit.tag, used);
    if(studio)studio.outboundIDs.set(strategyNode.tag,studio.outboundIDs.get(exit.tag));
    strategyNode.detour = 'Стратегия';
    if (isIP(exit.server) === 0) strategyNode.domain_resolver = { server: strategyResolver };
    viaStrategy.push(strategyNode);
  }
  outbounds.push(...additionalRussia, ...viaRussia, ...viaStrategy);
  profile.dns.servers.push(...additionalRussiaDns);

  // Auto is latency-based, NOT a direct-first priority. The user can
  // manually pin any direct, Russia-detoured or Strategy-detoured route in
  // the MAIN selector, mirroring the single-level Gemini UI.
  const paths = [...direct, ...viaRussia.map((node) => node.tag), ...viaStrategy.map((node) => node.tag)];
  const groups = [
    createUrlTest(C.auto, paths, C.testUrl, CHAIN_URLTEST_INTERVAL),
    { type: 'selector', tag: C.selector,
      outbounds: [C.auto, ...paths],
      default: C.auto, interrupt_exist_connections: interrupt },
  ];
  outbounds.push(...groups);

  // Service domains verified against https://code.claude.com/docs/en/network-config
  // (2026-12-18): first-party hosts plus the sign-in challenge/OAuth hosts.
  // Generic third-party telemetry intake is deliberately NOT intercepted.
  const claudeLocal = {
    domain_suffix: [
      'anthropic.com', 'claude.ai', 'claude.com',
      'claudeusercontent.com', 'claudemcpcontent.com',
      'hcaptcha.com', 'challenges.cloudflare.com',
    ],
  };
  const claudeRules = [
    { ...structuredClone(claudeLocal), action: 'route', outbound: C.selector },
    { rule_set: ['anthropic-domains'], action: 'route', outbound: C.selector },
  ];
  profile.route.rule_set.push({
    type: 'remote', tag: 'anthropic-domains', format: 'binary',
    url: 'https://cdn.jsdelivr.net/gh/KaringX/karing-ruleset@sing/geo/geosite/anthropic.srs',
    update_interval: '24h', http_client: 'rules-direct',
  });
  // Claude service domains resolve through the existing Proxy DNS cascade,
  // without the default catch-all's direct fallback.
  const preset = {
    id: 'anthropic-claude',
    routeRules: claudeRules,
    dnsCascades: [
      { id: 'claude-local', scope: structuredClone(claudeLocal), servers: [DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve] },
      { id: 'claude-srs', scope: { rule_set: ['anthropic-domains'] }, servers: [DNS_TAGS.proxy.primary, DNS_TAGS.proxy.reserve] },
    ],
  };
  // Route after any Gemini rules, before generic Proxy SRS; Direct/Global
  // clash modes keep their established priority above this anchor.
  const rules = profile.route.rules;
  const routeAnchor = rules.findIndex((item) =>
    Array.isArray(item.rule_set) && item.rule_set.includes(SRS.proxy[0].tag));
  if (routeAnchor < 0) throw new Error('CLAUDE_ROUTE_ANCHOR_MISSING');
  const dnsAnchor = profile.dns.rules.findIndex(rule => rule.tag === 'dns-eval-apple-direct');
  if (dnsAnchor < 0) throw new Error('CLAUDE_DNS_ANCHOR_MISSING');
  const compiledPreset = compilePresetRules(profile, preset, { route: routeAnchor, dns: dnsAnchor });
  profile.route.rules = compiledPreset.route.rules;
  profile.dns.rules = compiledPreset.dns.rules;
  // The default clash mode is deliberately untouched: Direct/Global keep
  // their semantics and no Claude-specific mode is introduced.

  return { C, exits, viaRussia, viaStrategy, russiaTransport, russiaResolver, createdRussia };
}

// SVC-001 stage-2 validator; the base validator stays untouched and
// cmode=false profiles are built by the original path.
function validateClaudeExtension(profile, context, options = {}) {
  const { C, exits, viaRussia, viaStrategy, russiaTransport, russiaResolver, createdRussia } = context;
  const outbounds = profile.outbounds || [];
  const byTag = new Map(outbounds.map((node) => [node.tag, node]));
  const endpoints = profile.endpoints || [];
  const endpointTags = new Set(endpoints.map((node) => node.tag));
  const names = [...byTag.keys(), ...endpointTags];
  if (byTag.size !== outbounds.length || new Set(names).size !== names.length ||
      new Set(names.map((x) => x.toLocaleLowerCase('ru-RU'))).size !== names.length) {
    throw new Error('CLAUDE_DUPLICATE_OUTBOUND_TAG');
  }
  const selector = byTag.get(C.selector);
  const auto = byTag.get(C.auto);
  const directTags = exits.map((node) => node.tag);
  const chainTags = viaRussia.map((node) => node.tag);
  const strategyTags = viaStrategy.map((node) => node.tag);
  const expectedPaths = [...directTags, ...chainTags, ...strategyTags];
  const expectedSelector = [C.auto, ...expectedPaths];
  const equals = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  if (!directTags.length || directTags.length !== chainTags.length || directTags.length !== strategyTags.length ||
      selector?.type !== 'selector' || selector.default !== C.auto ||
      !equals(selector.outbounds, expectedSelector) ||
      selector.interrupt_exist_connections !== (options.interrupt === true)) {
    throw new Error('CLAUDE_SELECTOR_TOPOLOGY_INVALID');
  }
  if (auto?.type !== 'urltest' || auto.mode !== 'fastest' ||
      auto.url !== C.testUrl || !auto.outbounds?.length ||
      auto.idle_timeout !== CHAIN_URLTEST_IDLE_TIMEOUT ||
      auto.interrupt_exist_connections !== (options.interrupt === true)) {
    throw new Error('CLAUDE_URLTEST_INVALID');
  }
  if (auto.interval !== CHAIN_URLTEST_INTERVAL) throw new Error('CLAUDE_CHAIN_INTERVAL_INVALID');
  if (outbounds.filter((item) => item.type === 'urltest').some((item) => item.tolerance !== false)) {
    throw new Error('CLAUDE_URLTEST_TOLERANCE_INVALID');
  }
  // Same exact path list is available in Auto and directly under Claude,
  // without another selector layer. The array order is a stable UI contract,
  // NOT a guaranteed direct-first priority.
  if (!equals(auto.outbounds, expectedPaths)) {
    throw new Error('CLAUDE_GROUP_MEMBERSHIP_INVALID');
  }
  if (outbounds.some((node) => node.tag === 'Claude • Выбор' ||
      node.tag === 'Claude • Прямые' ||
      node.tag === 'Claude • Через Россию')) {
    throw new Error('CLAUDE_REDUNDANT_URLTEST_GROUP');
  }
  if (outbounds.some((node) => node.tag === 'Claude • Через Стратегию' ||
      String(node.tag).startsWith('Claude • Транспорт '))) {
    throw new Error('CLAUDE_REDUNDANT_STRATEGY_GROUP');
  }

  const strategy = byTag.get('Стратегия');
  const sourcePools = ['Авто · Базовая', 'Авто · Белые'].map((tag) => byTag.get(tag)).filter(Boolean);
  const strip = ({ tag, detour, domain_resolver, connect_timeout, tcp_concurrent, ...rest }) => rest;
  const chains = [
    { clones: viaRussia, detour: russiaTransport, resolver: russiaResolver },
    { clones: viaStrategy, detour: 'Стратегия', resolver: DNS_TAGS.proxy.primary },
  ];
  for (const { clones, detour, resolver } of chains) {
    for (const [index, clone] of clones.entries()) {
      const emitted = byTag.get(clone.tag);
      const source = byTag.get(exits[index].tag);
      if (!emitted || !source || emitted.type !== 'vless' || source.type !== 'vless' ||
          emitted.detour !== detour ||
          emitted.connect_timeout !== VLESS_CONNECT_TIMEOUT) {
        throw new Error('CLAUDE_CHAIN_DETOUR_INVALID');
      }
      if (emitted.tcp_concurrent !== undefined) {
        throw new Error('CLAUDE_CHAIN_EXPERIMENT_LEAK');
      }
      const expectedPayload = strip(source);
      if (expectedPayload.tls?.enabled) {
        expectedPayload.tls = { ...expectedPayload.tls, record_fragment: true };
        if (emitted.tls?.record_fragment !== true) throw new Error('CLAUDE_CHAIN_FRAGMENT_REQUIRED');
      } else if (emitted.tls?.record_fragment !== undefined) {
        throw new Error('CLAUDE_CHAIN_EXPERIMENT_LEAK');
      }
      if (!equals(strip(emitted), expectedPayload)) throw new Error('CLAUDE_CHAIN_PAYLOAD_MISMATCH');
      if (isIP(emitted.server) === 0 ?
          emitted.domain_resolver?.server !== resolver :
          emitted.domain_resolver !== undefined) throw new Error('CLAUDE_CHAIN_RESOLVER_INVALID');
      if (strategy.outbounds.includes(emitted.tag) ||
          sourcePools.some((pool) => pool.outbounds.includes(emitted.tag))) {
        throw new Error('CLAUDE_CLONE_IN_SOURCE_POOL');
      }
    }
  }
  for (const exit of exits) {
    const node = byTag.get(exit.tag);
    if (!node || node.type !== 'vless' || node.detour !== undefined) {
      throw new Error('CLAUDE_DIRECT_EXIT_INVALID');
    }
  }
  const transport = byTag.get(russiaTransport);
  if (transport?.type !== 'selector' || !transport.outbounds?.length ||
      strategy.outbounds.includes(C.selector) ||
      strategy.outbounds.includes(russiaTransport)) {
    throw new Error('CLAUDE_RUSSIA_TRANSPORT_INVALID');
  }
  if (createdRussia === true) {
    const firstHopTest = byTag.get(C.ruAuto);
    if (transport.default !== C.ruAuto ||
        firstHopTest?.type !== 'urltest' ||
        firstHopTest.interval !== AUTO_INTERVAL ||
        firstHopTest.url !== AUTO_TEST_URL ||
        !equals(firstHopTest.outbounds, transport.outbounds.slice(1))) {
      throw new Error('CLAUDE_RUSSIA_FIRST_HOP_INVALID');
    }
    for (const tag of firstHopTest.outbounds) {
      const node = byTag.get(tag);
      if (node?.type !== 'vless' || node.detour !== undefined) {
        throw new Error('CLAUDE_RUSSIA_FIRST_HOP_INVALID');
      }
    }
  } else {
    // The bridge is reused, not created here: either the ruchain form or the
    // identical construction emitted by the Gemini preset. Both must keep
    // their first-hop invariants; anything else is a corruption.
    const firstHopTest = byTag.get(C.ruAuto);
    const createdForm = transport.default === C.ruAuto &&
      firstHopTest?.type === 'urltest' &&
      firstHopTest.interval === AUTO_INTERVAL &&
      firstHopTest.url === AUTO_TEST_URL &&
      equals(firstHopTest.outbounds, transport.outbounds.slice(1));
    const ruchainForm = russiaTransport === RUSSIA_CHAIN.transportTag &&
      transport.default === RUSSIA_CHAIN.transportAutoTag &&
      byTag.get(RUSSIA_CHAIN.groupTag)?.interval === CHAIN_URLTEST_INTERVAL &&
      byTag.get(RUSSIA_CHAIN.groupTag)?.idle_timeout === CHAIN_URLTEST_IDLE_TIMEOUT;
    if (!createdForm && !ruchainForm) {
      throw new Error('CLAUDE_RUSSIA_REUSE_INVALID');
    }
  }

  // Check full post-extension references and selector/urltest graph for cycles.
  const dns = profile.dns;
  const dnsTags = new Set(dns.servers.map((server) => server.tag));
  if (dnsTags.size !== dns.servers.length) throw new Error('CLAUDE_DUPLICATE_DNS_TAG');
  const ruleSets = profile.route.rule_set;
  const ruleSetTags = new Set(ruleSets.map((set) => set.tag));
  if (ruleSetTags.size !== ruleSets.length) throw new Error('CLAUDE_DUPLICATE_RULESET_TAG');
  const requireOutbound = (tag) => {
    if (!byTag.has(tag) && !endpointTags.has(tag)) throw new Error('CLAUDE_OUTBOUND_REFERENCE_MISSING');
  };
  for (const item of outbounds) {
    if (item.detour) requireOutbound(item.detour);
    if (item.domain_resolver && !dnsTags.has(item.domain_resolver.server)) {
      throw new Error('CLAUDE_OUTBOUND_RESOLVER_MISSING');
    }
    if (item.type === 'urltest' || item.type === 'selector') {
      if (!item.outbounds?.length || new Set(item.outbounds).size !== item.outbounds.length) {
        throw new Error('CLAUDE_GROUP_REFERENCE_INVALID');
      }
      for (const tag of item.outbounds) requireOutbound(tag);
      if (item.default && !item.outbounds.includes(item.default)) {
        throw new Error('CLAUDE_GROUP_DEFAULT_INVALID');
      }
    }
  }
  const outboundEdges = (tag) => {
    const item = byTag.get(tag);
    return item ? [...(item.outbounds || []), ...(item.detour ? [item.detour] : [])].filter((ref) => byTag.has(ref)) : [];
  };
  const visited = new Set(), visiting = new Set();
  const walk = (tag) => {
    if (visiting.has(tag)) throw new Error('CLAUDE_OUTBOUND_CYCLE');
    if (visited.has(tag)) return;
    visiting.add(tag);
    for (const next of outboundEdges(tag)) walk(next);
    visiting.delete(tag); visited.add(tag);
  };
  for (const tag of byTag.keys()) walk(tag);
  for (const item of dns.servers) {
    if (item.detour) requireOutbound(item.detour);
    if (item.type === 'group' &&
        (!item.servers?.length || item.servers.some((tag) => !dnsTags.has(tag)))) {
      throw new Error('CLAUDE_DNS_GROUP_REFERENCE_INVALID');
    }
  }
  for (const item of dns.rules) {
    if (item.server && !dnsTags.has(item.server)) throw new Error('CLAUDE_DNS_RULE_SERVER_MISSING');
    if (item.rule_set && item.rule_set.some((tag) => !ruleSetTags.has(tag))) {
      throw new Error('CLAUDE_DNS_RULESET_MISSING');
    }
  }
  if (viaRussia.some((item) => isIP(item.server) === 0) && !dnsTags.has(russiaResolver)) {
    throw new Error('CLAUDE_RUSSIA_RESOLVER_MISSING');
  }
  const claudeSet = ruleSets.find((item) => item.tag === 'anthropic-domains');
  if (!claudeSet || claudeSet.type !== 'remote' || claudeSet.format !== 'binary' ||
      claudeSet.http_client !== 'rules-direct' || !claudeSet.url.startsWith('https://')) {
    throw new Error('CLAUDE_RULESET_INVALID');
  }
  const rules = profile.route.rules;
  for (const rule of rules) {
    if (rule.outbound && !byTag.has(rule.outbound) && !endpointTags.has(rule.outbound)) {
      throw new Error('CLAUDE_ROUTE_OUTBOUND_MISSING');
    }
    if (rule.rule_set && !rule.rule_set.every((tag) => ruleSetTags.has(tag))) {
      throw new Error('CLAUDE_ROUTE_RULESET_MISSING');
    }
  }
  // No Claude-specific clash modes: rules sit below Direct/Global and above
  // the generic Proxy SRS catch-all, in the preset emission order.
  const claudeLocalIndex = rules.findIndex(rule =>
    !rule.clash_mode && rule.domain_suffix?.includes('claude.ai') && rule.outbound === C.selector);
  const claudeSrsIndex = rules.findIndex(rule =>
    !rule.clash_mode && rule.rule_set?.includes('anthropic-domains') && rule.outbound === C.selector);
  const proxySrsIndex = rules.findIndex(rule =>
    !rule.clash_mode && Array.isArray(rule.rule_set) && rule.rule_set.includes(SRS.proxy[0].tag) &&
    rule.outbound === 'Стратегия');
  if (claudeLocalIndex < 0 || claudeSrsIndex < 0 || proxySrsIndex < 0 ||
      claudeLocalIndex >= claudeSrsIndex || claudeSrsIndex >= proxySrsIndex) {
    throw new Error('CLAUDE_RULE_ORDER_INVALID');
  }
  const claudeDnsLocal = profile.dns.rules.findIndex(rule => rule.tag === 'dns-eval-claude-local');
  const claudeDnsSrs = profile.dns.rules.findIndex(rule => rule.tag === 'dns-eval-claude-srs');
  const dnsAppleDirect = profile.dns.rules.findIndex(rule => rule.tag === 'dns-eval-apple-direct');
  if (claudeDnsLocal < 0 || claudeDnsSrs < 0 || dnsAppleDirect < 0 ||
      Math.max(claudeDnsLocal, claudeDnsSrs) >= dnsAppleDirect) {
    throw new Error('CLAUDE_DNS_ORDER_INVALID');
  }
}

function validateGeneratedProfile(profile, chainSourceByTag = new Map(), options = {}) {
  const outbounds = profile.outbounds || [];
  const tags = outbounds.map((item) => item.tag);
  if (new Set(tags).size !== tags.length) throw new Error('DUPLICATE_OUTBOUND_TAG');

  const selectors = outbounds.filter((item) => item.type === 'selector');
  const selector = selectors.find((item) => item.tag === 'Стратегия');
  if (!selector) throw new Error('STRATEGY_SELECTOR_MISSING');
  const russiaTransportSelector = selectors.find((item) => item.tag === RUSSIA_CHAIN.transportTag);
  const manualChainSelector = selectors.find((item) => item.tag === RUSSIA_CHAIN.manualTag);
  const ukDiagnosticSelector = selectors.find((item) => item.tag === UK_IP_DIAGNOSTIC.selectorTag);
  const urltests = outbounds.filter((item) => item.type === 'urltest');
  const allowedUrlTestTags = new Set([
    'Авто · Базовая', 'Авто · Белые',
    RUSSIA_CHAIN.transportAutoTag, RUSSIA_CHAIN.groupTag,
    UK_IP_DIAGNOSTIC.autoTag,
  ]);
  if (urltests.length < 1 || urltests.length > 5 || urltests.some((item) => !allowedUrlTestTags.has(item.tag))) {
    throw new Error('IOS_SOURCE_POOL_TOPOLOGY_MISMATCH');
  }
  if (urltests.some((item) => item.tolerance !== false)) {
    throw new Error('URLTEST_TOLERANCE_MISMATCH');
  }
  if (outbounds.some((item) => item.type === 'openconnect')) throw new Error('OPENCONNECT_MUST_BE_ENDPOINT');
  if (outbounds.some((item) => item.type === 'chain')) throw new Error('NATIVE_CHAIN_OUTBOUND_FORBIDDEN');
  const legacyGoogleModes = new Set(['g-smart', 'g-direct', 'g-gemini', 'g-proxy']);
  if (outbounds.some((item) => legacyGoogleModes.has(String(item.tag || '').toLocaleLowerCase('en-US')))) {
    throw new Error('LEGACY_GOOGLE_MODE_FOUND');
  }
  if (profile.inbounds.length !== 1 || profile.inbounds[0].tag !== 'iphone-tun') throw new Error('TUN_INBOUND_MISMATCH');
  if ((profile.inbounds[0].strict_route === true) !== (options.windows === true)) {
    throw new Error('WINDOWS_STRICT_ROUTE_MISMATCH');
  }
  const tun = profile.inbounds[0];
  const peerRules = profile.route.rules.filter(rule => rule.ip_cidr?.includes(LOCALDEV_CIDR));
  if (options.localdev === true) {
    if (options.windows === true || JSON.stringify(tun.loopback_address) !== JSON.stringify([LOCALDEV_PEER]) ||
        tun.auto_route !== true || tun.route_address !== undefined || tun.route_exclude_address !== undefined ||
        JSON.stringify(profile.route.rules[0]) !== JSON.stringify({ ip_cidr: [LOCALDEV_CIDR], action: 'reject' }) || peerRules.length !== 1) {
      throw new Error('LOCALDEV_LOOPBACK_GUARD_MISMATCH');
    }
  } else if (Object.hasOwn(tun, 'loopback_address') || peerRules.length) {
    throw new Error('LOCALDEV_DISABLED_COMPONENT_LEAK');
  }
  if (profile.route.final !== 'Стратегия') throw new Error('FINAL_ROUTE_MISMATCH');

  const dnsTags = new Set(profile.dns.servers.map((item) => item.tag));
  if (!dnsTags.has(profile.dns.final)) throw new Error('DNS_FINAL_SERVER_MISSING');
  const bootstrapResolver = profile.dns.servers.find((item) => item.tag === DNS_TAGS.bootstrap.resolver);
  if (profile.route.default_domain_resolver?.server !== DNS_TAGS.bootstrap.resolver ||
      !bootstrapResolver || !bootstrapResolver.servers.includes(DNS_TAGS.bootstrap.group) ||
      !bootstrapResolver.servers.includes(DNS_TAGS.bootstrap.reserve)) {
    throw new Error('BOOTSTRAP_RESOLVER_MISSING');
  }

  const urltestByTag = new Map(urltests.map((item) => [item.tag, item]));
  const autoRussiaGroup = urltestByTag.get(RUSSIA_CHAIN.transportAutoTag);
  const throughRussiaGroup = urltestByTag.get(RUSSIA_CHAIN.groupTag);
  const ukDiagnosticGroup = urltestByTag.get(UK_IP_DIAGNOSTIC.autoTag);
  const ukDiagnosticTags = new Set(ukDiagnosticGroup?.outbounds || []);
  const chainMemberTags = new Set(throughRussiaGroup?.outbounds || []);
  const chainOutbounds = outbounds.filter((item) => chainMemberTags.has(item.tag));
  const hasRussiaChain = Boolean(russiaTransportSelector || manualChainSelector || autoRussiaGroup || throughRussiaGroup);
  const expectedSelectorTags = [
    'Стратегия',
    ...(hasRussiaChain ? [RUSSIA_CHAIN.transportTag, RUSSIA_CHAIN.manualTag] : []),
    ...(ukDiagnosticGroup || ukDiagnosticSelector ? [UK_IP_DIAGNOSTIC.selectorTag] : []),
  ];
  if (selectors.length !== expectedSelectorTags.length ||
      expectedSelectorTags.some((tag) => !selectors.some((item) => item.tag === tag))) {
    throw new Error('SELECTOR_TOPOLOGY_MISMATCH');
  }
  if (hasRussiaChain !== Boolean(
    russiaTransportSelector && manualChainSelector && autoRussiaGroup && throughRussiaGroup
  )) {
    throw new Error('RUSSIA_CHAIN_GROUP_PAIR_MISMATCH');
  }

  for (const node of outbounds.filter((item) =>
    item.type === 'vless' && !chainMemberTags.has(item.tag) && isIP(item.server) === 0)) {
    if (node.domain_resolver?.server !== DNS_TAGS.bootstrap.resolver) throw new Error('NODE_BOOTSTRAP_RESOLVER_MISSING');
  }

  // Exact R10 AnyConnect flavor and interactive-auth behavior are contractually
  // fixed. Neither username nor password may appear in the generated profile.
  const includeCorp = options.corp === true;
  const includeDemo = options.corpDemo === true;
  const endpoints = profile.endpoints || [];
  const tailEnabled = options.tail === true;
  if (!includeCorp && !includeDemo && !tailEnabled && endpoints.length) throw new Error('CORPORATE_DISABLED_ENDPOINT_LEAK');
  const expectedEndpoints = [
    ...(includeCorp ? [corporateEndpoint()] : []),
    ...(includeDemo ? [corporateEndpoint(true)] : []),
    ...(tailEnabled ? [tailscaleEndpoint(options.tailVpn === true)] : []),
  ];
  if (JSON.stringify(endpoints) !== JSON.stringify(expectedEndpoints)) {
    throw new Error(tailEnabled ? 'TAILSCALE_ENDPOINT_MISMATCH' : 'CORPORATE_ENDPOINT_MISMATCH');
  }
  if (tailEnabled) {
    const tailscaleDns = profile.dns.servers.find((item) => item.tag === 'tailscale-dns');
    const tailscaleDnsRule = profile.dns.rules.find((rule) => rule.preferred_by === 'tailscale-dns');
    const tailscaleRoute = profile.route.rules.find((rule) => rule.outbound === 'tailscale');
    if (!tailscaleDns || tailscaleDns.type !== 'tailscale' || tailscaleDns.endpoint !== 'tailscale' ||
        !tailscaleDnsRule || tailscaleDnsRule.server !== 'tailscale-dns' ||
        !tailscaleRoute || JSON.stringify(tailscaleRoute.ip_cidr) !== JSON.stringify(['100.64.0.0/10', 'fd7a:115c:a1e0::/48'])) {
      throw new Error('TAILSCALE_ROUTE_OR_DNS_MISMATCH');
    }
  } else if (profile.dns.servers.some((item) => item.type === 'tailscale') ||
             profile.route.rules.some((rule) => rule.outbound === 'tailscale')) {
    throw new Error('TAILSCALE_DISABLED_COMPONENT_LEAK');
  }
  if (JSON.stringify(endpoints).match(/"username"|"password"|"cookie"/)) {
    throw new Error('CORPORATE_CREDENTIALS_MUST_BE_INTERACTIVE');
  }
  const dynamic = profile.dns.servers.filter((item) => item.tag === 'corp-dns-dynamic');
  if (options.corpDnsDynamic === true) {
    if (dynamic.length !== 1 || JSON.stringify(dynamic[0]) !== JSON.stringify({
      type: 'openconnect', tag: 'corp-dns-dynamic', endpoint: CORPORATE_VPN.tag,
      accept_default_resolvers: false, accept_search_domain: true,
    }) || !profile.dns.rules.some((rule) =>
      rule.preferred_by === 'corp-dns-dynamic' && rule.server === 'corp-dns-dynamic')) {
      throw new Error('CORPORATE_DYNAMIC_DNS_INVALID');
    }
  } else if (dynamic.length || profile.dns.rules.some((rule) =>
    rule.server === 'corp-dns-dynamic' || rule.preferred_by === 'corp-dns-dynamic')) {
    throw new Error('CORPORATE_DYNAMIC_DNS_LEAK');
  }
  const corporateDns = profile.dns.servers.find((item) => item.tag === CORPORATE_VPN.dnsTag);
  const corporateDomainNames = (rules) => rules.some((rule) =>
    [...(rule.domain || []), ...(rule.domain_suffix || [])].some((name) => {
      const normalized = String(name).toLowerCase().replace(/\.$/, '');
      return normalized === CORPORATE_DIRECT.domainSuffix ||
        CORPORATE_DIRECT.ssoDomains.includes(normalized) ||
        (normalized.endsWith('.' + CORPORATE_DIRECT.domainSuffix) &&
          normalized !== CORPORATE_VPN.demoHost);
    }));
  const corporateCidrRoute = profile.route.rules.find((rule) =>
    rule.ip_cidr?.includes(CORPORATE_DIRECT.cidrs[0]) &&
    rule.ip_cidr?.includes(CORPORATE_DIRECT.cidrs[1]));
  const corporateZoneRoute = profile.route.rules.find((rule) =>
    rule.domain_suffix?.includes(CORPORATE_DIRECT.domainSuffix));
  const localDns = profile.dns.servers.some((item) => item.type === 'local' && item.tag === 'local');

  if (includeCorp || includeDemo) {
    if (!localDns) throw new Error('CORPORATE_SSO_LOCAL_DNS_MISSING');
  } else if (localDns) {
    throw new Error('PERSONAL_CORPORATE_LOCAL_DNS_LEAK');
  }

  if (includeCorp) {
    if (!corporateDns || corporateDns.type !== 'udp' ||
        corporateDns.server !== CORPORATE_DIRECT.dnsServer ||
        corporateDns.server_port !== 53 || corporateDns.detour !== CORPORATE_VPN.tag) {
      throw new Error('CORPORATE_DNS_MISMATCH');
    }
    const corporateZoneRules = profile.dns.rules.filter((rule) =>
      rule.domain_suffix?.includes(CORPORATE_DIRECT.domainSuffix));
    if (corporateZoneRules.length !== 1 || corporateZoneRules[0].action !== 'route' ||
        corporateZoneRules[0].server !== CORPORATE_VPN.dnsTag ||
        corporateZoneRules[0].disable_optimistic_cache !== true) {
      throw new Error('CORPORATE_DNS_FALLBACK_FORBIDDEN');
    }
  } else {
    const forbiddenDnsTags = new Set(['corp-dns-online', 'corp-dns-direct', 'corp-dns-dynamic']);
    if (profile.dns.servers.some((item) => forbiddenDnsTags.has(item.tag)) ||
        corporateDomainNames(profile.dns.rules) ||
        profile.dns.servers.some((item) => item.server === CORPORATE_DIRECT.dnsServer) ||
        profile.route.rules.some((rule) =>
          rule.ip_cidr?.includes(CORPORATE_DIRECT.cidrs[0]) ||
          rule.ip_cidr?.includes(CORPORATE_DIRECT.cidrs[1])) ||
        corporateDomainNames(profile.route.rules)) {
      throw new Error('PERSONAL_CORPORATE_DNS_LEAK');
    }
  }

  const bootstrapDomains = [
    ...(includeCorp ? CORPORATE_DIRECT.ssoDomains : []),
    ...(includeDemo ? [CORPORATE_VPN.demoHost] : []),
  ];
  const corporateSsoRules = bootstrapDomains.length
    ? profile.dns.rules.filter((rule) => bootstrapDomains.every((domain) => rule.domain?.includes(domain)))
    : [];
  if (includeCorp || includeDemo) {
    if (corporateSsoRules.length !== 1 || corporateSsoRules[0].action !== 'route' ||
        corporateSsoRules[0].server !== 'local' ||
        corporateSsoRules[0].disable_optimistic_cache !== true ||
        !profile.route.rules.some((rule) =>
          rule.outbound === 'direct' && bootstrapDomains.every((domain) => rule.domain?.includes(domain)))) {
      throw new Error('CORPORATE_SSO_BOOTSTRAP_MISMATCH');
    }
  } else if (corporateSsoRules.length) {
    throw new Error('PERSONAL_CORPORATE_SSO_LEAK');
  }
  if (outbounds.some((item) => item.type === 'vless' && isCorporateServerHost(item.server))) {
    throw new Error('CORPORATE_VLESS_SERVER_FORBIDDEN');
  }
  if (includeCorp) {
    if (corporateCidrRoute?.outbound !== CORPORATE_VPN.tag ||
        corporateZoneRoute?.outbound !== CORPORATE_VPN.tag) {
      throw new Error('CORPORATE_ROUTE_MISMATCH');
    }
  } else if (corporateCidrRoute || corporateZoneRoute) {
    throw new Error('PERSONAL_CORPORATE_ROUTE_LEAK');
  }
  if (includeDemo) {
    const lanIndex = profile.route.rules.findIndex((rule) =>
      JSON.stringify(rule.ip_cidr) === JSON.stringify(CORPORATE_VPN.lanDirect) && rule.outbound === 'direct');
    const corpIndex = profile.route.rules.indexOf(corporateCidrRoute);
    const cdIndex = profile.route.rules.findIndex((rule) =>
      rule.outbound === CORPORATE_VPN.demoTag);
    const privateIndex = profile.route.rules.findIndex((rule) =>
      rule.ip_is_private === true && rule.outbound === 'direct');
    const routeOrderValid = includeCorp
      ? lanIndex >= 0 && lanIndex < corpIndex && corpIndex < cdIndex && cdIndex < privateIndex
      : lanIndex >= 0 && lanIndex < cdIndex && cdIndex < privateIndex;
    if (!routeOrderValid ||
        JSON.stringify(profile.route.rules[cdIndex].ip_cidr) !== JSON.stringify(CORPORATE_VPN.demoCidrs) ||
        CORPORATE_VPN.demoCidrs.length !== 26) {
      throw new Error('CD_SECURED_ROUTES_MISMATCH');
    }
  } else if (profile.route.rules.some((rule) => rule.outbound === CORPORATE_VPN.demoTag)) {
    throw new Error('CD_ROUTE_LEAK');
  }


  if (selector.default && !selector.outbounds.includes(selector.default)) throw new Error('SELECTOR_DEFAULT_MISSING');
  const baseGroup = urltestByTag.get('Авто · Базовая');
  const whiteGroup = urltestByTag.get('Авто · Белые');
  const baseNodeTagsForTimeout = new Set(baseGroup?.outbounds || []);
  const expectedBaseTimeout = options.diagTimeout === 6 ? '6s' : VLESS_CONNECT_TIMEOUT;
  for (const item of outbounds.filter((entry) => entry.type === 'vless')) {
    const expected = baseNodeTagsForTimeout.has(item.tag) ? expectedBaseTimeout : VLESS_CONNECT_TIMEOUT;
    if (item.connect_timeout !== expected) throw new Error('DIAG_TIMEOUT_SCOPE_MISMATCH');
  }
  if (profile.log.level !== (options.diagLog === true ? 'debug' : 'info')) {
    throw new Error('DIAG_LOG_SCOPE_MISMATCH');
  }
  const chainTags = new Set(throughRussiaGroup?.outbounds || []);
  // Experimental option may occur only on direct DNS-addressed Base leaves.
  const eligibleRaceTags = new Set((baseGroup?.outbounds || []).filter((tag) => {
    const node = outbounds.find((item) => item.type === 'vless' && item.tag === tag);
    return node && isIP(node.server) === 0 && !node.detour && !node.tcp_fast_open;
  }));
  for (const item of outbounds.filter((node) => node.type === 'vless')) {
    const shouldRace = options.ipRace === true && eligibleRaceTags.has(item.tag);
    if (item.tcp_concurrent !== (shouldRace ? true : undefined)) {
      throw new Error('IP_RACE_SCOPE_MISMATCH');
    }
  }
  const directFragmentTags = new Set([...(baseGroup?.outbounds || []), ...(whiteGroup?.outbounds || [])]
    .filter((tag) => {
      const node = outbounds.find((item) => item.type === 'vless' && item.tag === tag);
      return node?.tls?.enabled && node.tls.reality?.enabled && !node.transport && !node.detour;
    }));
  for (const item of outbounds.filter((entry) => entry.type === 'vless')) {
    const shouldFragment = (chainTags.has(item.tag) && item.tls?.enabled === true) ||
      (options.directFrag === true && directFragmentTags.has(item.tag));
    if (item.tls?.record_fragment !== (shouldFragment ? true : undefined)) {
      throw new Error('DIRECT_FRAGMENT_SCOPE_MISMATCH');
    }
  }

  // Hybrid verification is deliberately limited to direct REALITY with
  // fingerprints proven by the core wire-ClientHello regression suite.
  if (options.hybridCheck === true) {
    for (const tag of [...(baseGroup?.outbounds || []), ...(whiteGroup?.outbounds || [])]) {
      const node = outbounds.find((item) => item.type === 'vless' && item.tag === tag);
      if (eligibleDirectHybrid(node) && node.tls.reality.key_share !== 'hybrid') {
        throw new Error('HYBRID_CHECK_SCOPE_MISMATCH');
      }
    }
  }

  const normalNodeTags = new Set();
  for (const group of [baseGroup, whiteGroup].filter(Boolean)) {
    if (!selector.outbounds.includes(group.tag)) throw new Error('IOS_POOL_NOT_IN_STRATEGY');
    if (!group.outbounds.length || group.mode !== 'fastest') throw new Error('IOS_POOL_INVALID');
    for (const tag of group.outbounds) {
      if (!outbounds.some((item) => item.type === 'vless' && item.tag === tag)) {
        throw new Error('URLTEST_NODE_REFERENCE_MISSING');
      }
      if (normalNodeTags.has(tag)) throw new Error('IOS_SOURCE_POOLS_OVERLAP');
      normalNodeTags.add(tag);
    }
  }

  const leaves = outbounds.filter((item) => item.type === 'vless' && !chainMemberTags.has(item.tag) && !ukDiagnosticTags.has(item.tag));
  const availableLeaves = new Set(leaves.map((item) => item.tag));
  const hasUkDiagnostic = Boolean(ukDiagnosticGroup || ukDiagnosticSelector);
  if (hasUkDiagnostic !== (options.diagUkIps === true)) {
    throw new Error('UK_IP_DIAGNOSTIC_FLAG_MISMATCH');
  }
  if (hasUkDiagnostic) {
    const ipTags = ukDiagnosticGroup?.outbounds || [];
    if (!ukDiagnosticSelector || ukDiagnosticSelector.type !== 'selector' ||
        !ukDiagnosticGroup || ukDiagnosticGroup.mode !== 'fastest' ||
        ukDiagnosticSelector.default !== UK_IP_DIAGNOSTIC.autoTag ||
        ukDiagnosticSelector.interrupt_exist_connections !== (options.interrupt === true) ||
        !selector.outbounds.includes(UK_IP_DIAGNOSTIC.selectorTag) ||
        selector.outbounds.some((tag) => ipTags.includes(tag)) ||
        ipTags.length !== UK_IP_DIAGNOSTIC.addresses.length ||
        new Set(ipTags).size !== ipTags.length ||
        JSON.stringify(ukDiagnosticSelector.outbounds) !==
          JSON.stringify([UK_IP_DIAGNOSTIC.autoTag, ...ipTags])) {
      throw new Error('UK_IP_DIAGNOSTIC_TOPOLOGY_INVALID');
    }
    const source = outbounds.find((node) =>
      node.type === 'vless' && node.server === UK_IP_DIAGNOSTIC.host &&
      normalNodeTags.has(node.tag));
    if (!source) throw new Error('UK_IP_DIAGNOSTIC_SOURCE_MISSING');
    for (const [index, tag] of ipTags.entries()) {
      const node = outbounds.find((item) => item.type === 'vless' && item.tag === tag);
      if (!node || node.server !== UK_IP_DIAGNOSTIC.addresses[index] ||
          node.detour !== undefined || node.domain_resolver !== undefined ||
          node.connect_timeout !== VLESS_CONNECT_TIMEOUT ||
          normalNodeTags.has(tag) || chainMemberTags.has(tag)) {
        throw new Error('UK_IP_DIAGNOSTIC_NODE_INVALID');
      }
      const expected = structuredClone(source);
      expected.tag = tag;
      expected.server = UK_IP_DIAGNOSTIC.addresses[index];
      expected.connect_timeout = VLESS_CONNECT_TIMEOUT;
      delete expected.domain_resolver;
      delete expected.tcp_concurrent;
      // Fixed-IP diagnostics were copied before the direct-frag A/B tweak.
      if (options.directFrag === true && expected.tls) delete expected.tls.record_fragment;
      // The UK fixed-IP diagnostic was created before hybrid A/B changes.
      if (options.hybridCheck === true &&
          expected.tls?.reality?.key_share === 'hybrid' &&
          node.tls?.reality?.key_share !== 'hybrid') {
        expected.tls.reality.key_share = node.tls?.reality?.key_share;
        if (expected.tls.reality.key_share === undefined) delete expected.tls.reality.key_share;
      }
      if (expected.tls?.enabled && !expected.tls.server_name) {
        expected.tls.server_name = UK_IP_DIAGNOSTIC.host;
      }
      if (JSON.stringify(node) !== JSON.stringify(expected)) {
        throw new Error('UK_IP_DIAGNOSTIC_PAYLOAD_MISMATCH');
      }
    }
  }
  const russiaNodeTags = new Set();
  if (hasRussiaChain) {
    if (russiaTransportSelector.type !== 'selector' ||
        russiaTransportSelector.default !== RUSSIA_CHAIN.transportAutoTag ||
        !russiaTransportSelector.outbounds.includes(RUSSIA_CHAIN.transportAutoTag) ||
        russiaTransportSelector.interrupt_exist_connections !== (options.interrupt === true) ||
        !autoRussiaGroup.outbounds.length || autoRussiaGroup.mode !== 'fastest' ||
        throughRussiaGroup.mode !== 'fastest' || !throughRussiaGroup.outbounds.length) {
      throw new Error('RUSSIA_TRANSPORT_SELECTOR_INVALID');
    }
    for (const tag of russiaTransportSelector.outbounds) {
      if (tag === RUSSIA_CHAIN.transportAutoTag) continue;
      if (!availableLeaves.has(tag) || normalNodeTags.has(tag) || russiaNodeTags.has(tag)) {
        throw new Error('RUSSIA_TRANSPORT_NODE_REFERENCE_INVALID');
      }
      russiaNodeTags.add(tag);
    }
    if (!russiaNodeTags.size ||
        russiaTransportSelector.outbounds.length !== russiaNodeTags.size + 1 ||
        new Set(autoRussiaGroup.outbounds).size !== autoRussiaGroup.outbounds.length ||
        russiaNodeTags.size !== autoRussiaGroup.outbounds.length ||
        autoRussiaGroup.outbounds.some((tag) => !russiaNodeTags.has(tag)) ||
        autoRussiaGroup.outbounds.some((tag) => !availableLeaves.has(tag))) {
      throw new Error('RUSSIA_AUTO_NODE_COVERAGE_MISMATCH');
    }
    if (manualChainSelector.type !== 'selector' ||
        manualChainSelector.default !== throughRussiaGroup.outbounds[0] ||
        manualChainSelector.outbounds.length !== throughRussiaGroup.outbounds.length ||
        manualChainSelector.outbounds.some((tag) => !throughRussiaGroup.outbounds.includes(tag)) ||
        throughRussiaGroup.outbounds.some((tag) => !manualChainSelector.outbounds.includes(tag))) {
      throw new Error('RUSSIA_MANUAL_EXIT_SELECTOR_MISMATCH');
    }
    if (!selector.outbounds.includes(throughRussiaGroup.tag) ||
        !selector.outbounds.includes(manualChainSelector.tag) ||
        selector.outbounds.includes(russiaTransportSelector.tag) ||
        russiaTransportSelector.outbounds.some((tag) => selector.outbounds.includes(tag))) {
      throw new Error('RUSSIA_CHAIN_GROUP_NOT_SELECTABLE');
    }
    if (normalNodeTags.size + russiaNodeTags.size !== leaves.length) {
      throw new Error('IOS_SOURCE_POOL_MEMBERS_MISSING');
    }
    if (Array.from(normalNodeTags).some((tag) => !selector.outbounds.includes(tag))) {
      throw new Error('MANUAL_NODE_MISSING_FROM_SELECTOR');
    }

    const baseNodeTags = new Set(baseGroup?.outbounds || []);
    if (!baseNodeTags.size || chainTags.size !== baseNodeTags.size ||
        throughRussiaGroup.outbounds.length !== chainTags.size ||
        chainSourceByTag.size !== chainOutbounds.length ||
        chainOutbounds.length !== baseNodeTags.size ||
        chainOutbounds.some((item) => !chainTags.has(item.tag))) {
      throw new Error('RUSSIA_CHAIN_BASE_COVERAGE_MISMATCH');
    }
    const chainTargets = new Set();
    for (const item of chainOutbounds) {
      const sourceTag = chainSourceByTag.get(item.tag);
      const source = outbounds.find((candidate) =>
        candidate.type === 'vless' && candidate.tag === sourceTag && baseNodeTags.has(candidate.tag));
      if (item.type !== 'vless' || item.detour !== RUSSIA_CHAIN.transportTag ||
          !source || chainTargets.has(sourceTag)) {
        throw new Error('RUSSIA_CHAIN_PATH_INVALID');
      }
      const { tag: sourceOutboundTag, domain_resolver: sourceResolver, connect_timeout: sourceTimeout, tcp_concurrent: sourceRace, ...sourcePayload } = source;
      const { tag: chainOutboundTag, detour, domain_resolver, connect_timeout: chainTimeout, ...chainPayload } = item;
      // Preserve the explicit detour default independently of direct_frag.
      if (sourcePayload.tls?.enabled) {
        sourcePayload.tls = { ...sourcePayload.tls, record_fragment: true };
      }
      if (options.hybridCheck === true &&
          sourcePayload.tls?.reality?.key_share === 'hybrid' &&
          chainPayload.tls?.reality?.key_share !== 'hybrid') {
        sourcePayload.tls = { ...sourcePayload.tls, reality: { ...sourcePayload.tls.reality } };
        sourcePayload.tls.reality.key_share = chainPayload.tls?.reality?.key_share;
        if (sourcePayload.tls.reality.key_share === undefined) delete sourcePayload.tls.reality.key_share;
      }
      if (sourceTimeout !== expectedBaseTimeout || chainTimeout !== VLESS_CONNECT_TIMEOUT) {
        throw new Error('RUSSIA_CHAIN_TIMEOUT_BASELINE_CHANGED');
      }
      if (JSON.stringify(chainPayload) !== JSON.stringify(sourcePayload)) {
        throw new Error('RUSSIA_CHAIN_SOURCE_MISMATCH');
      }
      if (isIP(item.server) === 0 && domain_resolver?.server !== RUSSIA_CHAIN.resolverTag) {
        throw new Error('RUSSIA_CHAIN_DIALER_POLICY_INVALID');
      }
      if (isIP(item.server) !== 0 && domain_resolver !== undefined) {
        throw new Error('RUSSIA_CHAIN_DIALER_POLICY_INVALID');
      }
      chainTargets.add(sourceTag);
    }
    if (chainTargets.size !== baseNodeTags.size ||
        Array.from(baseNodeTags).some((tag) => !chainTargets.has(tag))) {
      throw new Error('RUSSIA_CHAIN_EXIT_COVERAGE_MISMATCH');
    }
    const chainResolver = profile.dns.servers.find((item) => item.tag === RUSSIA_CHAIN.resolverTag);
    if (!chainResolver || chainResolver.type !== 'group' || chainResolver.mode !== 'fastest' ||
        JSON.stringify(chainResolver.servers) !== JSON.stringify(RUSSIA_CHAIN.dnsServers)) {
      throw new Error('RUSSIA_CHAIN_DNS_RESOLVER_MISSING');
    }
    for (const tag of RUSSIA_CHAIN.dnsServers) {
      const server = profile.dns.servers.find((item) => item.tag === tag);
      if (!server || server.detour !== RUSSIA_CHAIN.transportTag) {
        throw new Error('RUSSIA_CHAIN_DNS_DETOUR_MISMATCH');
      }
    }
  } else {
    if (chainOutbounds.length || chainSourceByTag.size ||
        selectors.length !== (hasUkDiagnostic ? 2 : 1) ||
        profile.dns.servers.some((item) =>
          item.tag === RUSSIA_CHAIN.resolverTag || RUSSIA_CHAIN.dnsServers.includes(item.tag))) {
      throw new Error('ORPHAN_RUSSIA_CHAIN_COMPONENT');
    }
    if (normalNodeTags.size !== leaves.length ||
        Array.from(normalNodeTags).some((tag) => !selector.outbounds.includes(tag))) {
      throw new Error('IOS_SOURCE_POOL_MEMBERS_MISSING');
    }
  }

  const defaultPool = baseGroup ? 'Авто · Базовая' : 'Авто · Белые';
  if (selector.default !== defaultPool) throw new Error('IOS_DEFAULT_POOL_MISMATCH');
  if (tags.includes('Авто · База → Белые')) throw new Error('IOS_SMART_MUST_BE_CLIENT_GENERATED');
  for (const server of profile.dns.servers) {
    if (server.type === 'group') {
      if (!['fastest'].includes(server.mode)) throw new Error('INVALID_LX_DNS_GROUP_MODE');
      if (!server.servers.every((tag) => dnsTags.has(tag))) throw new Error('DNS_GROUP_MEMBER_MISSING');
    }
    if (server.detour && !tags.includes(server.detour) &&
        !endpoints.some((item) => item.tag === server.detour)) {
      throw new Error('DNS_DETOUR_MISSING');
    }
  }
  const evaluatedDnsTags = new Set(profile.dns.rules.filter((rule) => rule.action === 'evaluate' && rule.tag).map((rule) => rule.tag));
  const defaultDnsIndex = profile.dns.rules.findIndex((rule) => rule.tag === 'dns-eval-default-proxy');
  const defaultDnsChain = profile.dns.rules.slice(defaultDnsIndex, defaultDnsIndex + 7);
  if (defaultDnsIndex < 0 ||
      defaultDnsChain[0]?.action !== 'evaluate' || defaultDnsChain[0]?.server !== DNS_TAGS.proxy.primary ||
      defaultDnsChain[1]?.match_response !== 'dns-eval-default-proxy' || defaultDnsChain[1]?.response_rcode !== 'NOERROR' ||
      defaultDnsChain[2]?.match_response !== 'dns-eval-default-proxy' || defaultDnsChain[2]?.response_rcode !== 'NXDOMAIN' ||
      defaultDnsChain[3]?.action !== 'evaluate' || defaultDnsChain[3]?.server !== DNS_TAGS.proxy.reserve ||
      defaultDnsChain[3]?.tag !== 'dns-eval-default-proxy-reserve' ||
      defaultDnsChain[4]?.match_response !== 'dns-eval-default-proxy-reserve' || defaultDnsChain[4]?.response_rcode !== 'NOERROR' ||
      defaultDnsChain[5]?.match_response !== 'dns-eval-default-proxy-reserve' || defaultDnsChain[5]?.response_rcode !== 'NXDOMAIN' ||
      defaultDnsChain[6]?.action !== 'route' || defaultDnsChain[6]?.server !== DNS_TAGS.direct.reserve ||
      profile.dns.final !== DNS_TAGS.proxy.primary) {
    throw new Error('DEFAULT_DNS_EMERGENCY_FALLBACK_MISSING');
  }
  for (const rule of profile.dns.rules) {
    if (rule.server && !dnsTags.has(rule.server)) throw new Error('DNS_RULE_SERVER_MISSING');
    if (Array.isArray(rule.response_rcode)) throw new Error('DNS_RCODE_MUST_BE_SCALAR');
    if (typeof rule.match_response === 'string' && !evaluatedDnsTags.has(rule.match_response)) {
      throw new Error('DNS_RESPONSE_REFERENCE_MISSING');
    }
    if (rule.rule_set && !rule.rule_set.every((tag) => profile.route.rule_set.some((set) => set.tag === tag))) {
      throw new Error('DNS_RULESET_REFERENCE_MISSING');
    }
  }
  const routeRuleSetTags = new Set(profile.route.rule_set.map((set) => set.tag));
  for (const rule of profile.route.rules) {
    if (rule.rule_set && !rule.rule_set.every((tag) => routeRuleSetTags.has(tag))) throw new Error('ROUTE_RULESET_REFERENCE_MISSING');
  }
  for (const set of profile.route.rule_set) {
    if (!set.url.startsWith('https://') || set.format !== 'binary' || set.http_client !== 'rules-direct') {
      throw new Error('INVALID_REMOTE_RULE_SET');
    }
  }
}

// Happ iOS client identity: preferred source. Do not fabricate HWIDs; a
// provider may bind them to real device slots. A matching HWID may be supplied
// through SUBSCRIPTION_HAPP_HWID in Yandex Cloud environment settings.

function optionsFor(query) {
 const head=false;
  if (Object.keys(query).some((key) => !['key', 'core', 'white', 'ruchain', 'corp', 'corp_demo', 'platform', 'diag_timeout', 'diag_log', 'diag_uk_ips', 'ip_race', 'direct_frag', 'hybrid_check', 'sniff_guard', 'finalmask', 'dedup', 'fallback', 'no_xhttp', 'gmode', 'gemini_dns', 'cmode', 'torrent', 'int', 'tol', 'tail', 'tail_vpn', 'localdev'].includes(key))) {
    return response(400, { error: 'Unsupported query parameter' }, head);
  }
  if (query.core !== undefined && query.core !== 'lx') {
    return response(400, { error: 'Only core=lx is supported' }, head);
  }
  if (query.platform !== undefined && query.platform !== 'windows') {
    return response(400, { error: 'Only platform=windows is supported, or omit it for iOS' }, head);
  }
  if (query.torrent !== undefined && query.torrent !== 'direct') {
    return response(400, { error: 'torrent must be direct, or omit it' }, head);
  }
  const torrentDirect = query.torrent === 'direct';
  const white = parseBooleanFlag(query.white, true);
  const ruchain = parseBooleanFlag(query.ruchain, false);
  const corp = parseBooleanFlag(query.corp, false);
  const corpDemo = parseBooleanFlag(query.corp_demo, false);
  const diagLog = parseBooleanFlag(query.diag_log, false);
  const diagUkIps = parseBooleanFlag(query.diag_uk_ips, false);
  const ipRace = parseBooleanFlag(query.ip_race, false);
  const directFrag = parseBooleanFlag(query.direct_frag, false);
  const hybridCheck = parseBooleanFlag(query.hybrid_check, false);
  const sniffGuard = parseBooleanFlag(query.sniff_guard, false);
  const finalMaskExtended = query.finalmask === 'extended';
  const finalMask = finalMaskExtended ? false : parseBooleanFlag(query.finalmask, false);
  const dedup = parseBooleanFlag(query.dedup, false);
  const fallback = parseBooleanFlag(query.fallback, false);
  const noXhttp = parseBooleanFlag(query.no_xhttp, false);
  const gmode = parseBooleanFlag(query.gmode, false);
  const geminiDns = parseBooleanFlag(query.gemini_dns, false);
  const cmode = parseBooleanFlag(query.cmode, false);
  const interrupt = parseBooleanFlag(query.int, false);
  const tail = parseBooleanFlag(query.tail, false);
  const tailVpn = parseBooleanFlag(query.tail_vpn, false);
  if (tailVpn === null) return response(400, { error: 'tail_vpn must be true or false' }, head);
  if (tailVpn && tail !== true) return response(400, { error: 'tail_vpn=true requires tail=true' }, head);
  const localdev = parseBooleanFlag(query.localdev, false);
  if (localdev === null) return response(400, { error: 'localdev must be true or false' }, head);
  if (localdev && query.platform === 'windows') return response(400, { error: 'localdev=true is supported only for iOS' }, head);
  if (white === null || ruchain === null || corp === null || corpDemo === null || diagLog === null || diagUkIps === null || ipRace === null || directFrag === null || hybridCheck === null || sniffGuard === null || finalMask === null || dedup === null || fallback === null || noXhttp === null || gmode === null || geminiDns === null || cmode === null || interrupt === null || tail === null) {
    return response(400, { error: 'white, ruchain, corp, corp_demo, diag_log, diag_uk_ips, ip_race, direct_frag, hybrid_check, sniff_guard, dedup, fallback, no_xhttp, gmode, gemini_dns, cmode, int and tail must be true or false; finalmask must be true, false or extended' }, head);
  }
  if (geminiDns && !gmode) return response(400, { error: 'gemini_dns=true requires gmode=true' }, head);
  if (query.diag_timeout !== undefined && !['2', '6'].includes(query.diag_timeout)) {
    return response(400, { error: 'diag_timeout must be 2 or 6' }, head);
  }
  const diagTimeout = query.diag_timeout === '6' ? 6 : 2;
  let tolerance;
  if (query.tol !== undefined) {
    const rawTolerance = String(query.tol);
    tolerance = Number(rawTolerance);
    if (!/^\d+$/.test(rawTolerance) || !Number.isSafeInteger(tolerance) || tolerance < 1 || tolerance > 65535) {
      return response(400, { error: 'tol must be an integer from 1 to 65535 milliseconds' }, head);
    }
  }

 return {status:200,value:{ white, ruchain, corp, corpDemo, platform: query.platform, diagTimeout, diagLog, diagUkIps, ipRace, directFrag, hybridCheck, sniffGuard, finalMask, finalMaskExtended, dedup, fallback, noXhttp, gmode, geminiDns, cmode, torrentDirect, interrupt, tolerance, tail, tailVpn, localdev }};
}
// CS2 portable policy overlay; synchronized with ConfigStudio2/policy-compiler.mjs.
function compilePolicyRules(input) {
  const copy = value => JSON.parse(JSON.stringify(value));
  const fail = (code, detail) => { throw new Error(`${code}: ${detail}`); };
  const validId = id => typeof id === "string" && id.trim().length > 0;
  if (!input || input.version !== 1) fail("POLICY_VERSION", "expected version 1");
  const { profile, baseRuleIds, policies } = input;
  if (!profile || !Array.isArray(profile.route?.rules) || !Array.isArray(profile.dns?.rules) || !Array.isArray(policies)) fail("POLICY_INPUT", "invalid rule arrays");
  const result = copy(profile);
  const tags = new Set([...(profile.outbounds || []), ...(profile.endpoints || [])].map(x => x.tag));
  const dnsTags = new Set((profile.dns.servers || []).map(x => x.tag));
  const sets = new Set((profile.route.rule_set || []).map(x => x.tag));
  const allIds = new Set();
  const register = id => {
    if (!validId(id) || allIds.has(id)) fail("POLICY_ID", String(id));
    allIds.add(id);
  };
  const base = {};
  for (const layer of ["route", "dns"]) {
    const ids = baseRuleIds?.[layer];
    if (!Array.isArray(ids) || ids.length !== profile[layer].rules.length) fail("POLICY_BASE_IDS", layer);
    base[layer] = new Map();
    ids.forEach((id, i) => { register(id); base[layer].set(id, i); });
  }
  const locked = input.lockedPrefix ?? {};
  for (const layer of ["route", "dns"]) {
    const n = locked[layer] ?? 0;
    if (!Number.isInteger(n) || n < 0 || n > profile[layer].rules.length) fail("POLICY_LOCKED_PREFIX", layer);
  }
  const additions = {route: new Map(), dns: new Map()};
  const usedDnsRuleTags = new Set(profile.dns.rules.map(r=>r.tag).filter(Boolean));
  function validateCondition(rule, path) {
    if (!rule || typeof rule !== "object" || Array.isArray(rule)) fail("POLICY_RULE", path);
    if (rule.rule_set !== undefined) {
      const refs = Array.isArray(rule.rule_set) ? rule.rule_set : [rule.rule_set];
      for (const ref of refs) if (!sets.has(ref)) fail("POLICY_RULE_SET", `${path}/${ref}`);
    }
    if (rule.type === "logical") {
      if (!["and","or"].includes(rule.mode) || !Array.isArray(rule.rules) || !rule.rules.length) fail("POLICY_LOGIC", path);
      rule.rules.forEach((child, index) => validateCondition(child, `${path}/${index}`));
    }
  }
  for (const policy of policies) {
    if (!policy || typeof policy !== "object") fail("POLICY_INPUT", "invalid policy");
    register(policy.id);
    if (policy.enabled !== undefined && typeof policy.enabled !== "boolean") fail("POLICY_ENABLED", policy.id);
    if (!Array.isArray(policy.rules)) fail("POLICY_RULES", policy.id);
    for (const item of policy.rules) {
      if (!item || typeof item !== "object") fail("POLICY_RULE", policy.id);
      register(item.id);
      if (!["route","dns"].includes(item.layer)) fail("POLICY_LAYER", item.id);
      if (policy.enabled === false || item.enabled === false) continue;
      if (item.enabled !== undefined && typeof item.enabled !== "boolean") fail("POLICY_ENABLED", item.id);
      const layer = item.layer;
      const anchor = item.before;
      const index = anchor === null ? profile[layer].rules.length : base[layer].get(anchor);
      if (index === undefined) fail("POLICY_ANCHOR_MISSING", item.id);
      if (index < (locked[layer] ?? 0)) fail("POLICY_SYSTEM_PRIORITY", item.id);
      if (item.kind === "dnsCascade") {
        if (layer !== "dns" || item.rule !== undefined) fail("POLICY_DNS_CASCADE_LAYER", item.id);
        validateCondition(item.scope,item.id);
        if (!Object.keys(item.scope).length) fail("POLICY_DNS_SCOPE",item.id);
        if (!Array.isArray(item.servers) || item.servers.some(server=>!dnsTags.has(server))) fail("POLICY_DNS_MISSING",item.id);
        const rules = buildDnsCascade(item.scope,item.id,item.servers,item.timeout);
        for (const rule of rules) {
          if (rule.tag) {
            if (usedDnsRuleTags.has(rule.tag)) fail("POLICY_DNS_TAG_COLLISION",rule.tag);
            usedDnsRuleTags.add(rule.tag);
          }
        }
        const bucket=additions.dns.get(index)??[];
        bucket.push(...copy(rules)); additions.dns.set(index,bucket);
        continue;
      }
      if (item.kind !== undefined && item.kind !== "rule") fail("POLICY_KIND_UNSUPPORTED",item.id);
      const rule = item.rule;
      validateCondition(rule, item.id);
      // Only the safe portable action subset is accepted in this first compiler.
      // More action schemas must be registered explicitly, never silently dropped.
      const action = rule.action ?? "route";
      if (layer === "route") {
        if (!["route","reject"].includes(action)) fail("POLICY_ACTION_UNSUPPORTED", item.id);
        if (action === "route" && !tags.has(rule.outbound)) fail("POLICY_TARGET_MISSING", item.id);
        if (action === "reject" && rule.outbound !== undefined) fail("POLICY_ACTION_TARGET", item.id);
      } else {
        if (action !== "route") fail("POLICY_ACTION_UNSUPPORTED", item.id);
        if (!dnsTags.has(rule.server)) fail("POLICY_DNS_MISSING", item.id);
      }
      const bucket = additions[layer].get(index) ?? [];
      bucket.push(copy(rule)); additions[layer].set(index, bucket);
    }
  }
  for (const layer of ["route", "dns"]) {
    const rules = [];
    profile[layer].rules.forEach((rule,index) => {
      rules.push(...(additions[layer].get(index) ?? []), copy(rule));
    });
    rules.push(...(additions[layer].get(profile[layer].rules.length) ?? []));
    result[layer].rules = rules;
  }
  return result;
}

function resolveAddressGroups(groups) {
  const fail=code=>{throw new Error(code);};
  if(groups===undefined||groups===null)return new Map();
  if(!Array.isArray(groups)||groups.length>128)fail("CS2_ADDRESS_GROUP_SIZE");
  const registry=new Map(), memo=new Map(), active=new Set();
  for(const group of groups){
    if(!group||typeof group.id!=="string"||!group.id.trim()||registry.has(group.id)||typeof group.title!=="string"||!group.title.trim()||!["and","or"].includes(group.logic)||!Array.isArray(group.conditions)||!group.conditions.length||group.conditions.length>64)fail("CS2_ADDRESS_GROUP_INVALID");
    registry.set(group.id,group);
  }
  const routeFields=new Set(["domain","domain_suffix","domain_keyword","domain_regex","ip_cidr","source_ip_cidr","rule_set","port","port_range","protocol","network"]);
  const dnsFields=new Set(["domain","domain_suffix","domain_keyword","domain_regex","rule_set"]);
  function resolve(id){
    if(active.has(id))fail("CS2_ADDRESS_GROUP_CYCLE");
    if(memo.has(id))return memo.get(id);
    const group=registry.get(id);if(!group)fail("CS2_ADDRESS_GROUP_MISSING");
    active.add(id);
    let dnsCompatible=true;
    const rules=group.conditions.map(condition=>{
      if(!condition||typeof (condition.negated??false)!=="boolean")fail("CS2_ADDRESS_CONDITION");
      let scope;
      if(condition.kind==="group"){
        const child=resolve(condition.groupId);
        dnsCompatible=dnsCompatible&&child.dnsCompatible;
        scope=JSON.parse(JSON.stringify(child.scope));
      }else{
        const kind=condition.kind,values=condition.values;
        if(!routeFields.has(kind)||!Array.isArray(values)||!values.length||values.length>256||values.some(x=>typeof x!=="string"||!x.trim()||x.length>1024))fail("CS2_ADDRESS_CONDITION");
        dnsCompatible=dnsCompatible&&dnsFields.has(kind);
        let normalized=values;
        if(kind==="port"){
          normalized=values.map(x=>Number(x));
          if(normalized.some(x=>!Number.isInteger(x)||x<1||x>65535))fail("CS2_ADDRESS_PORT");
        }
        if(kind==="network"&&values.some(x=>!["tcp","udp","icmp"].includes(x)))fail("CS2_ADDRESS_NETWORK");
        scope={[kind]:normalized};
      }
      if(condition.negated)scope.invert=!scope.invert;
      return scope;
    });
    const scope=rules.length===1?rules[0]:{type:"logical",mode:group.logic,rules};
    const result={scope,dnsCompatible};
    active.delete(id);memo.set(id,result);return result;
  }
  for(const id of registry.keys())resolve(id);
  return memo;
}

function compileServicePolicies(profile, services, anchors, addressGroups) {
  const fail = code => {throw new Error(code);};
  if (!Array.isArray(services) || services.length>128) fail("POLICY_SERVICES_INVALID");
  const addressRegistry=resolveAddressGroups(addressGroups);
  if (!services.length) return profile;
  const baseRuleIds={}, lockedPrefix={};
  for(const layer of ["route","dns"]){
    const index=anchors[layer], length=profile[layer].rules.length;
    if(!Number.isInteger(index)||index<0||index>=length)fail("POLICY_ANCHOR_MISSING");
    baseRuleIds[layer]=profile[layer].rules.map((_,i)=>"base:"+layer+":"+i);
    lockedPrefix[layer]=index;
  }
  const knownKinds=new Set(["domain","domain_suffix","domain_keyword","domain_regex","ip_cidr","rule_set"]);
  const dnsKinds=new Set(["domain","domain_suffix","domain_keyword","domain_regex","rule_set"]);
  const policies=services.map(service=>{
    if(!service||typeof service.id!=="string"||!/^[a-zA-Z0-9_-]{1,100}$/.test(service.id))fail("POLICY_SERVICE_ID");
    if(typeof service.enabled!=="boolean"||typeof service.reject!=="boolean")fail("POLICY_ENABLED");
    if(!Array.isArray(service.dnsServers)||service.dnsServers.length>3)fail("POLICY_DNS_MISSING");
    const policy={id:service.id,enabled:service.enabled,rules:[]};
    if(!service.enabled)return policy;
    let scope, dnsCompatible;
    if(service.addressGroupId){
      const group=addressRegistry.get(service.addressGroupId);
      if(!group)fail("CS2_ADDRESS_GROUP_MISSING");
      scope=JSON.parse(JSON.stringify(group.scope));dnsCompatible=group.dnsCompatible;
    }else{
      if(!knownKinds.has(service.conditionKind)||!Array.isArray(service.values)||!service.values.length||service.values.length>256||
        service.values.some(x=>typeof x!=="string"||!x.trim()||x.length>1024))fail("POLICY_CONDITION_INVALID");
      scope={[service.conditionKind]:service.values};dnsCompatible=dnsKinds.has(service.conditionKind);
    }
    if(service.mode){
      if(!["Rule","G-Smart","G-Direct","G-Proxy","G-Gemini"].includes(service.mode))fail("POLICY_MODE_INVALID");
      if(scope.type==="logical"||scope.invert)scope={type:"logical",mode:"and",rules:[scope,{clash_mode:service.mode}]};
      else scope.clash_mode=service.mode;
    }
    if(service.reject&&service.outbound)fail("POLICY_ACTION_TARGET");
    if(service.outbound||service.reject){
      policy.rules.push({id:"route-"+service.id,layer:"route",before:baseRuleIds.route[anchors.route],
        rule:{...scope,action:service.reject?"reject":"route",...(service.reject?{}:{outbound:service.outbound})}});
    }
    if(service.dnsServers.length){
      if(!dnsCompatible)fail("POLICY_DNS_SCOPE");
      if(service.dnsServers.length===1)policy.rules.push({id:"dns-"+service.id,layer:"dns",before:baseRuleIds.dns[anchors.dns],
        rule:{...scope,action:"route",server:service.dnsServers[0]}});
      else policy.rules.push({id:"dns-"+service.id,kind:"dnsCascade",layer:"dns",before:baseRuleIds.dns[anchors.dns],scope,servers:service.dnsServers});
    }
    if(!policy.rules.length)fail("POLICY_ACTION_MISSING");
    return policy;
  });
  try{return compilePolicyRules({version:1,profile,baseRuleIds,lockedPrefix,policies});}
  catch(e){const code=String(e.message).split(":")[0];fail(/^[A-Z0-9_]+$/.test(code)?code:"POLICY_COMPILE_FAILED");}
}

function compilePresetRules(profile,preset,anchors) {
  if(!preset||typeof preset.id!=="string"||!Array.isArray(preset.routeRules)||!Array.isArray(preset.dnsCascades))throw new Error("CS2_PRESET_INVALID");
  const baseRuleIds={},lockedPrefix={};
  for(const layer of ["route","dns"]){
    const n=profile[layer].rules.length,i=anchors[layer];
    if(!Number.isInteger(i)||i<0||i>n)throw new Error("CS2_PRESET_ANCHOR_MISSING");
    baseRuleIds[layer]=profile[layer].rules.map((_,j)=>"base:"+layer+":"+j);
    lockedPrefix[layer]=i;
  }
  const before=layer=>baseRuleIds[layer][anchors[layer]]??null;
  const rules=preset.routeRules.map((rule,i)=>({id:preset.id+"-route-"+i,layer:"route",before:before("route"),rule}));
  for(const item of preset.dnsCascades)rules.push({id:item.id,kind:"dnsCascade",layer:"dns",before:before("dns"),scope:item.scope,servers:item.servers,timeout:item.timeout});
  return compilePolicyRules({version:1,profile,baseRuleIds,lockedPrefix,policies:[{id:"preset:"+preset.id,rules}]});
}

function resolvePresetOptions(options,selections) {
  if(selections===undefined||selections===null)return options;
  if(!Array.isArray(selections)||selections.length>32)throw new Error("CS2_PRESET_SELECTION");
  const seen=new Set(), result={...options};
  // The registry adapts old query flags; a preset is not a separate UI mode.
  const registry={"google-gemini":{enabled:"gmode",dnsEnabled:"geminiDns"},"anthropic-claude":{enabled:"cmode"}};
  for(const choice of selections){
    if(!choice||!Object.hasOwn(registry,choice.id)||seen.has(choice.id))throw new Error("CS2_PRESET_SELECTION");
    seen.add(choice.id);
    const fields=registry[choice.id];
    for(const [field,key] of Object.entries(fields)){
      if(choice[field]!==undefined&&choice[field]!==null){
        if(typeof choice[field]!=="boolean")throw new Error("CS2_PRESET_SELECTION");
        result[key]=choice[field];
      }
    }
    if(fields.dnsEnabled!==undefined&&result[fields.enabled]!==true)result[fields.dnsEnabled]=false;
  }
  return result;
}

// CS2 topology compiler: exact portable source.
// Portable Config Studio topology compiler. No I/O and no credential logging.
function compileTopology(profile, topology, context={}) {
  const fail = code => {throw new Error(code);};
  const copy = x => JSON.parse(JSON.stringify(x));
  const idValid=x=>typeof x==="string"&&/^[A-Za-z0-9_-]{1,100}$/.test(x);
  const unique=x=>[...new Set(x)];
  if(!topology||topology.version!==1)fail("CS2_TOPOLOGY_VERSION");
  const groups=topology.groups??[], strategies=topology.strategies??[], chains=topology.chains??[];
  if(![groups,strategies,chains].every(x=>Array.isArray(x)&&x.length<=64))fail("CS2_TOPOLOGY_SIZE");
  if(!groups.length&&!strategies.length&&!chains.length)return profile;
  const out=copy(profile), all=[...(out.outbounds??[]),...(out.endpoints??[])];
  const builtins=new Map(all.map(n=>[n.tag,n]));
  const outputs=new Map(builtins);
  const registry=new Map();
  for(const [kind,list] of [["group",groups],["strategy",strategies],["chain",chains]]){
    for(const item of list){
      if(!item||!idValid(item.id)||registry.has(item.id)||typeof item.title!=="string"||!item.title.trim()||item.title.length>120)fail("CS2_TOPOLOGY_ID");
      registry.set(item.id,{kind,item});
    }
  }
  const inheritedInterrupt=out.outbounds.find(x=>x.tag==="Стратегия")?.interrupt_exist_connections===true;
  const dnsTags=new Set((out.dns?.servers??[]).map(x=>x.tag));
  const leafByOccurrence=new Map();
  const occurrenceByTag=context.occurrenceByTag??{};
  const rows=new Map((context.rows??[]).map(x=>[x.id,x]));
  for(const node of out.outbounds){
    if(node.type!=="vless"||node.detour)continue;
    const occurrence=occurrenceByTag[node.tag];
    if(typeof occurrence!=="string")continue;
    const list=leafByOccurrence.get(occurrence)??[];
    list.push(node.tag);leafByOccurrence.set(occurrence,list);
  }
  const append=node=>{
    if(outputs.has(node.tag)||outputs.size>=8192)fail("CS2_OUTBOUND_COLLISION_OR_LIMIT");
    outputs.set(node.tag,node);out.outbounds.push(node);return node.tag;
  };
  const duration=(x,fallback)=>{
    const n=x??fallback;
    if(!Number.isInteger(n)||n<1||n>86400)fail("CS2_STRATEGY_DURATION");
    return n;
  };
  const strategy=(tag,members,spec)=>{
    if(!members.length)fail("CS2_EMPTY_GROUP");
    const mode=spec.mode??"manual";
    const interrupt=spec.interrupt??inheritedInterrupt;
    if(typeof interrupt!=="boolean")fail("CS2_STRATEGY_INTERRUPT");
    if(mode==="manual")return append({type:"selector",tag,outbounds:members,default:members[0],interrupt_exist_connections:interrupt});
    if(!["fastest","hold","failover","balancer","roundRobin"].includes(mode))fail("CS2_STRATEGY_MODE");
    const interval=duration(spec.intervalSeconds,60),idle=duration(spec.idleSeconds,Math.max(interval,180));
    if(idle<interval)fail("CS2_STRATEGY_INTERVAL");
    const url=spec.probeURL??"https://www.gstatic.com/generate_204";
    if(typeof url!=="string"||!/^https?:\/\/[^/\s@?#]+(?:[/?#][^\s]*)?$/.test(url)||url.length>2048)fail("CS2_STRATEGY_PROBE");
    const result={type:"urltest",tag,outbounds:members,mode:mode==="hold"?"fastest":mode==="roundRobin"?"balancer":mode,url,interval:interval+"s",idle_timeout:idle+"s",interrupt_exist_connections:interrupt};
    if(mode==="hold")result.tolerance=false;
    if(mode==="fastest"){
      const tolerance=spec.tolerance??50;
      if(!Number.isInteger(tolerance)||tolerance<0||tolerance>65535)fail("CS2_STRATEGY_TOLERANCE");
      result.tolerance=tolerance;
    }
    if(mode==="balancer"||mode==="roundRobin"){
      const pool=spec.pool??3, poolTolerance=spec.poolTolerance??0;
      if(!Number.isInteger(pool)||pool<1||pool>128||!Number.isInteger(poolTolerance)||poolTolerance<0||poolTolerance>65535)fail("CS2_STRATEGY_POOL");
      const sticky=mode==="roundRobin"?["none"]:spec.sticky??["domain"];
      if(!Array.isArray(sticky)||!sticky.length||sticky.some(x=>!["process","domain","source_ip","dest_ip","dest_port","none"].includes(x))||(sticky.includes("none")&&sticky.length!==1))fail("CS2_STRATEGY_STICKY");
      result.balancer={pool,pool_tolerance:poolTolerance,sticky_hash:sticky};
    }
    return append(result);
  };
  const refs=context.identityRefs??{};
  const resolveIdentity=(kind,id)=>{
    const occurrences=refs[kind+":"+id];
    if(!Array.isArray(occurrences)||!occurrences.length)fail("CS2_IDENTITY_MISSING");
    const members=unique(occurrences.flatMap(x=>leafByOccurrence.get(x)??[]));
    if(!members.length)fail("CS2_IDENTITY_UNAVAILABLE");
    // One technical connection may occur more than once; keep the accepted
    // first alias, while a logical node intentionally exposes its variants.
    if(kind==="connection")return members.slice(0,1);
    const seen=new Set();
    return members.filter(tag=>{
      const row=rows.get(occurrenceByTag[tag]);const key=row?.fingerprint??tag;
      if(seen.has(key))return false;seen.add(key);return true;
    });
  };
  const dynamic=group=>{
    const filters=group.filters??[];
    if(!Array.isArray(filters)||filters.length>64||typeof (group.matchAll??true)!=="boolean"||typeof (group.includeAll??false)!=="boolean")fail("CS2_FILTER");
    if(!group.includeAll&&!filters.length)return [];
    const fields=new Set(["name","country","protocol","transport","security","labels","white","russia","gemini","claude","catalogBase"]);
    for(const filter of filters){
      if(!filter||!fields.has(filter.field)||!["contains","exact","prefix","suffix","regex"].includes(filter.match)||!["include","exclude"].includes(filter.action)||typeof filter.value!=="string"||!filter.value.trim()||filter.value.length>256)fail("CS2_FILTER");
      if(filter.match==="regex"){try{new RegExp(filter.value,"iu");}catch{fail("CS2_FILTER_REGEX");}}
    }
    const matches=(filter,row)=>{
      const raw=row[filter.field], values=Array.isArray(raw)?raw:[raw];
      return values.some(v=>{
        const a=String(v??"").toLowerCase(),b=filter.value.toLowerCase();
        if(filter.match==="regex")return new RegExp(filter.value,"iu").test(String(v??""));
        if(filter.match==="exact")return a===b;
        if(filter.match==="prefix")return a.startsWith(b);
        if(filter.match==="suffix")return a.endsWith(b);
        return a.includes(b);
      });
    };
    const include=filters.filter(x=>x.action==="include"),exclude=filters.filter(x=>x.action==="exclude");
    const seen=new Set(),members=[];
    for(const [occurrence,tags] of leafByOccurrence){
      const row=rows.get(occurrence);
      if(!row||row.userAllowed===false||row.profileTechnical===true)continue;
      if(exclude.some(x=>matches(x,row)))continue;
      if(include.length && !(group.matchAll===false?include.some(x=>matches(x,row)):include.every(x=>matches(x,row))))continue;
      if(!include.length&&!group.includeAll)continue;
      const key=row.fingerprint??occurrence;
      if(seen.has(key))continue;seen.add(key);members.push(tags[0]);
    }
    return members;
  };
  const active=new Set(),memo=new Map();
  function resolve(kind,id){
    if(kind==="builtin"){
      if(!builtins.has(id))fail("CS2_BUILTIN_MISSING");
      return [id];
    }
    if(kind==="connection"||kind==="logical")return resolveIdentity(kind,id);
    if(!["group","strategy","chain"].includes(kind))fail("CS2_REFERENCE_KIND");
    const entry=registry.get(id);
    if(!entry||entry.kind!==kind)fail("CS2_REFERENCE_MISSING");
    const key=kind+":"+id;
    if(active.has(key))fail("CS2_DEPENDENCY_CYCLE");
    if(memo.has(key))return memo.get(key);
    active.add(key);
    const item=entry.item;
    let result;
    if(kind==="group"){
      const members=item.members??[];
      if(!Array.isArray(members)||members.length>1024)fail("CS2_GROUP_MEMBERS");
      result=unique([...members.flatMap(ref=>{
        if(!ref||typeof ref.kind!=="string"||typeof ref.id!=="string")fail("CS2_REFERENCE_KIND");
        return resolve(ref.kind,ref.id);
      }),...dynamic(item)]);
    }else if(kind==="strategy"){
      result=[strategy("cs2-strategy-"+id,resolve("group",item.groupId),item)];
    }else{
      const hops=item.hops;
      if(!Array.isArray(hops)||hops.length<2||hops.length>8)fail("CS2_CHAIN_HOPS");
      let previous=null;
      hops.forEach((hop,index)=>{
        if(!hop||typeof hop.groupId!=="string")fail("CS2_CHAIN_HOP");
        let members=resolve("group",hop.groupId);
        if(!members.length)fail("CS2_EMPTY_GROUP");
        const overrides=hop.overrides??{};
        if(!overrides||typeof overrides!=="object"||Array.isArray(overrides)||Object.keys(overrides).some(k=>!["recordFragment","keyShare","tcpConcurrent","connectTimeoutSeconds","dnsResolver"].includes(k)))fail("CS2_HOP_OVERRIDE");
        if(index>0||Object.keys(overrides).length){
          // Do not flatten an existing strategy or take over shared nodes.
          // Copy direct VLESS leaves; every copied hop has isolated settings.
          members=members.map((tag,memberIndex)=>{
            const original=outputs.get(tag);
            if(!original||original.type!=="vless"||original.detour)fail("CS2_CHAIN_REQUIRES_LEAF");
            const n=copy(original);n.tag="cs2-hop-"+id+"-"+index+"-"+memberIndex;
            if(previous){
              n.detour=previous;n.connect_timeout="2s";delete n.tcp_concurrent;
              if(n.tls?.enabled){n.tls.record_fragment=true;delete n.tls.finalmask_fragment;}
              // Source extended FinalMask can be represented outside TLS.
              // Detour copies must not inherit a direct-only extension.
              delete n.finalmask;delete n.finalmask_tcp;
              if(n.transport){delete n.transport.finalmask_udp;delete n.transport.quic_params;}
            }
            if(overrides.recordFragment!==undefined){
              if(typeof overrides.recordFragment!=="boolean"||!n.tls?.enabled)fail("CS2_HOP_FRAGMENT");
              n.tls.record_fragment=overrides.recordFragment;
            }
            if(overrides.keyShare!==undefined){
              if(!["hybrid","classical"].includes(overrides.keyShare)||!n.tls?.reality?.enabled)fail("CS2_HOP_KEY_SHARE");
              n.tls.reality.key_share=overrides.keyShare;
            }
            if(overrides.tcpConcurrent!==undefined){
              if(typeof overrides.tcpConcurrent!=="boolean"||(previous&&overrides.tcpConcurrent))fail("CS2_HOP_RACE");
              if(overrides.tcpConcurrent)n.tcp_concurrent=true;else delete n.tcp_concurrent;
            }
            if(overrides.connectTimeoutSeconds!==undefined)n.connect_timeout=duration(overrides.connectTimeoutSeconds,2)+"s";
            if(overrides.dnsResolver!==undefined){
              if(!dnsTags.has(overrides.dnsResolver))fail("CS2_HOP_DNS");
              n.domain_resolver={server:overrides.dnsResolver};
            }
            return append(n);
          });
        }
        const tag=index===hops.length-1?"cs2-chain-"+id:"cs2-chain-"+id+"-hop-"+index;
        previous=strategy(tag,members,hop);
      });
      result=[previous];
    }
    active.delete(key);memo.set(key,result);return result;
  }
  for(const group of groups)resolve("group",group.id);
  for(const item of strategies)resolve("strategy",item.id);
  for(const item of chains)resolve("chain",item.id);
  // Cross-layer dependency validation for the newly compiled graph. Base
  // graph already passed legacy validation; detect only cycles touching CS2
  // objects, avoiding invented edges through runtime traffic rules.
  const deps=new Map();
  const edge=(key,targets)=>deps.set(key,targets.filter(x=>typeof x==="string"));
  for(const [tag,node] of outputs){
    edge("out:"+tag,[...(node.outbounds??[]).map(t=>"out:"+t),...(node.detour?["out:"+node.detour]:[]),...(node.domain_resolver?.server?["dns:"+node.domain_resolver.server]:[])]);
  }
  for(const server of out.dns?.servers??[]){
    edge("dns:"+server.tag,[...(server.servers??[]).map(t=>"dns:"+t),...(server.detour?["out:"+server.detour]:[]),...(server.domain_resolver?.server?["dns:"+server.domain_resolver.server]:[])]);
  }
  const visited=new Set(),stack=new Set();
  const walk=key=>{
    if(stack.has(key))fail("CS2_DEPENDENCY_CYCLE");
    if(visited.has(key))return;
    stack.add(key);for(const next of deps.get(key)??[])walk(next);stack.delete(key);visited.add(key);
  };
  for(const tag of outputs.keys())if(!builtins.has(tag))walk("out:"+tag);
  return out;
}

// CS2 resource compiler: exact portable source.
// Portable CS2 resolver, DNS scheme and remote rule-set compiler.
function compileResources(profile, resources) {
  const fail=code=>{throw new Error(code);};
  if(!resources||resources.version!==1)fail("CS2_RESOURCES_VERSION");
  const servers=resources.dnsServers??[],schemes=resources.dnsSchemes??[],sets=resources.ruleSets??[];
  if(![servers,schemes,sets].every(x=>Array.isArray(x)&&x.length<=128))fail("CS2_RESOURCES_SIZE");
  const ids=new Set();
  for(const item of [...servers,...schemes,...sets]){
    if(!item||typeof item.id!=="string"||!/^[a-zA-Z0-9_-]{1,100}$/.test(item.id)||ids.has(item.id)||typeof item.title!=="string"||!item.title.trim()||item.title.length>120)fail("CS2_RESOURCE_ID");
    ids.add(item.id);
  }
  const out=JSON.parse(JSON.stringify(profile));
  const dnsTags=new Set((out.dns.servers??[]).map(x=>x.tag));
  const setTags=new Set((out.route.rule_set??[]).map(x=>x.tag));
  const dnsModels=new Map();
  const text=(x,max=1024)=>typeof x==="string"&&x.trim()&&x.length<=max&&!/[\x00-\x1f\x7f]/.test(x);
  const seconds=(x,fallback)=>{
    const n=x??fallback;if(!Number.isInteger(n)||n<1||n>86400)fail("CS2_RESOURCE_DURATION");return n+"s";
  };
  for(const model of servers){
    const tag="cs2-dns-"+model.id;
    if(dnsTags.has(tag))fail("CS2_DNS_TAG_COLLISION");
    dnsTags.add(tag);dnsModels.set(tag,model);
  }
  const dnsRef=tag=>{if(!dnsTags.has(tag))fail("CS2_DNS_REFERENCE_MISSING");return tag;};
  for(const [tag,model] of dnsModels){
    const type=model.type;
    const item={type,tag};
    if(type==="group"){
      if(!["stable","fastest","parallel"].includes(model.mode)||!Array.isArray(model.members)||!model.members.length||model.members.length>32||new Set(model.members).size!==model.members.length)fail("CS2_DNS_GROUP");
      item.servers=model.members.map(dnsRef);item.mode=model.mode;item.error_ttl=seconds(model.errorTTLSeconds,120);
      if(model.mode==="fastest")item.win_ttl=seconds(model.winTTLSeconds,300);
    }else if(type==="local"){
      // OS resolver, no invented dialer options.
    }else if(type==="fakeip"){
      if(!text(model.inet4Range,128)&&!text(model.inet6Range,128))fail("CS2_FAKEIP_RANGE");
      if(text(model.inet4Range,128))item.inet4_range=model.inet4Range;
      if(text(model.inet6Range,128))item.inet6_range=model.inet6Range;
    }else if(["udp","tcp","tls","https","quic","h3"].includes(type)){
      if(!text(model.server,253)||/[\/\s@]/.test(model.server))fail("CS2_DNS_SERVER");
      item.server=model.server;
      if(model.port!==undefined&&model.port!==null){
        if(!Number.isInteger(model.port)||model.port<1||model.port>65535)fail("CS2_DNS_PORT");
        item.server_port=model.port;
      }
      if(["tls","https","quic","h3"].includes(type)){
        item.tls={enabled:true};
        if(model.serverName){if(!text(model.serverName,253))fail("CS2_DNS_SERVER_NAME");item.tls.server_name=model.serverName;}
      }
      if(["https","h3"].includes(type)){
        const path=model.path||"/dns-query";if(!text(path,1024)||!path.startsWith("/"))fail("CS2_DNS_PATH");item.path=path;
      }
      if(model.detour&&model.detour!=="direct")item.detour=model.detour;
      if(model.resolver)item.domain_resolver={server:dnsRef(model.resolver)};
      if(!/^(?:\d{1,3}\.){3}\d{1,3}$/.test(model.server)&&!model.server.includes(":")&&!item.domain_resolver)fail("CS2_DNS_BOOTSTRAP_REQUIRED");
    }else fail("CS2_DNS_TYPE");
    out.dns.servers.push(item);
  }
  for(const model of sets){
    const tag="cs2-rules-"+model.id;
    if(setTags.has(tag))fail("CS2_RULE_SET_COLLISION");
    if(!["source","binary"].includes(model.format)||!text(model.url,4096)||!/^https:\/\/[^/\s@?#]+(?:[/?#][^\s]*)?$/.test(model.url))fail("CS2_RULE_SET_URL");
    const client=model.httpClient||"rules-direct";
    const httpClients=new Set((out.http_clients??[]).map(x=>x.tag));
    // Legacy generated configs may expose http_clients through a global
    // default. Only the built-in client or an existing explicit tag is legal.
    if(client!=="rules-direct"&&!httpClients.has(client))fail("CS2_RULE_SET_HTTP_CLIENT");
    out.route.rule_set.push({type:"remote",tag,format:model.format,url:model.url,update_interval:seconds(model.updateSeconds,86400),http_client:client});
    setTags.add(tag);
  }
  const schemeMap=new Map();
  for(const scheme of schemes){
    if(!Array.isArray(scheme.servers)||scheme.servers.length<1||scheme.servers.length>3||new Set(scheme.servers).size!==scheme.servers.length)fail("CS2_DNS_SCHEME");
    schemeMap.set(scheme.id,scheme.servers.map(dnsRef));
  }
  return {profile:out,schemes:schemeMap};
}

function validateResourceDependencies(profile, resources) {
  if(!resources)return;
  const fail=code=>{throw new Error(code);};
  const out=new Map([...(profile.outbounds??[]),...(profile.endpoints??[])].map(x=>[x.tag,x]));
  const dns=new Map((profile.dns.servers??[]).map(x=>[x.tag,x]));
  const graph=new Map();
  for(const [tag,node] of out)graph.set("out:"+tag,[...(node.outbounds??[]).map(x=>"out:"+x),...(node.detour?["out:"+node.detour]:[]),...(node.domain_resolver?.server?["dns:"+node.domain_resolver.server]:[])]);
  for(const [tag,node] of dns)graph.set("dns:"+tag,[...(node.servers??[]).map(x=>"dns:"+x),...(node.detour?["out:"+node.detour]:[]),...(node.domain_resolver?.server?["dns:"+node.domain_resolver.server]:[])]);
  const visited=new Set(),active=new Set();
  function walk(key){
    if(active.has(key))fail("CS2_DEPENDENCY_CYCLE");
    if(visited.has(key))return;
    if(!graph.has(key))fail("CS2_DEPENDENCY_MISSING");
    active.add(key);for(const ref of graph.get(key))walk(ref);active.delete(key);visited.add(key);
  }
  for(const item of resources.dnsServers??[])walk("dns:cs2-dns-"+item.id);
  if(resources.defaultRoute){
    if(!out.has(resources.defaultRoute))fail("CS2_DEFAULT_ROUTE_MISSING");
    profile.route.final=resources.defaultRoute;
  }
}

function resolveServiceDnsSchemes(services, schemes) {
  if(!Array.isArray(services))throw new Error("POLICY_SERVICES_INVALID");
  return services.map(item=>{
    if(!item?.dnsSchemeId)return item;
    if(item.enabled===false)return item;
    const servers=schemes.get(item.dnsSchemeId);
    if(!servers)throw new Error("CS2_DNS_SCHEME_MISSING");
    return {...item,dnsServers:servers};
  });
}

// B109: actual effective document edits, applied after the legacy template
// compiler, before validation/serialization/passports. Preserve every unknown
// field. Identical base without edits retains the old exact output.
function applyEffectiveGraphEdits(profile, edits) {
  if (edits == null || Array.isArray(edits) && edits.length === 0) return profile;
  const fail=()=>{throw new Error('CS2_EFFECTIVE_GRAPH_CONFLICT');};
  if(!Array.isArray(edits)||edits.length>2048)fail();
  const forbidden=new Set(['__proto__','constructor','prototype']);
  const obj=v=>v!==null&&typeof v==='object'&&!Array.isArray(v);
  const own=(v,k)=>Object.prototype.hasOwnProperty.call(v,k);
  const equal=(a,b)=>{
    if(a===b)return true;
    if(Array.isArray(a)&&Array.isArray(b))return a.length===b.length&&a.every((v,i)=>equal(v,b[i]));
    if(obj(a)&&obj(b)){const keys=Object.keys(a);return keys.length===Object.keys(b).length&&keys.every(k=>own(b,k)&&equal(a[k],b[k]));}
    return false;
  };
  const decode=v=>v==null?undefined:typeof v==='string'?JSON.parse(v):fail();
  const strings=v=>Array.isArray(v)&&v.every(s=>typeof s==='string')&&new Set(v).size===v.length;
  const tagged=v=>Array.isArray(v)&&v.every(x=>obj(x)&&typeof x.tag==='string'&&x.tag.length>0)&&new Set(v.map(x=>x.tag)).size===v.length;
  const kind=v=>typeof v.type==='string'?v.type:'';
  const root=JSON.parse(JSON.stringify(profile)),seen=new Set();
  function replace(current,e,depth){
    if(depth===e.path.length){
      const expected=decode(e.expected),desired=decode(e.value);
      if(equal(current,desired))return current;
      if(equal(current,expected))return desired;
      if(['outbounds','servers'].includes(e.path.at(-1)?.key)&&e.path.some(p=>p.tag!=null)&&strings(expected)&&strings(desired)&&strings(current)){
        const removed=new Set(expected.filter(v=>!desired.includes(v))),added=desired.filter(v=>!expected.includes(v));
        if(equal(desired,[...expected.filter(v=>!removed.has(v)),...added])){
          const retained=current.filter(v=>!removed.has(v));return [...retained,...added.filter(v=>!retained.includes(v))];
        }
      }
      fail();
    }
    const p=e.path[depth];
    if(!obj(p))fail();
    if(typeof p.key==='string'&&p.tag==null&&p.kind==null&&!forbidden.has(p.key)&&obj(current)){
      const next=replace(own(current,p.key)?current[p.key]:undefined,e,depth+1);
      if(next===undefined)delete current[p.key];else current[p.key]=next;
      return current;
    }
    if(typeof p.tag==='string'&&typeof p.kind==='string'&&p.key==null&&tagged(current)){
      const i=current.findIndex(x=>x.tag===p.tag);
      if(i>=0){
        if(kind(current[i])!==p.kind)fail();
        const next=replace(current[i],e,depth+1);
        if(next===undefined)current.splice(i,1);else{if(!obj(next)||next.tag!==p.tag)fail();current[i]=next;}
      }else{
        if(depth+1!==e.path.length)fail();
        const next=replace(undefined,e,depth+1);
        if(next!==undefined){if(!obj(next)||next.tag!==p.tag||kind(next)!==p.kind)fail();current.push(next);}
      }
      return current;
    }
    fail();
  }
  for(const e of edits){
    if(!obj(e)||!Array.isArray(e.path)||e.path.length===0||e.path.length>32)fail();
    const id=JSON.stringify(e.path.map(p=>[p?.key??null,p?.tag??null,p?.kind??null]));
    if(seen.has(id))fail();seen.add(id);
    replace(root,e,0);
  }
  return root;
}

globalThis.__localYcGenerator=function(payload){
 try {
  const input=JSON.parse(payload), env=input.env||{}, query=input.query||{};
  const parsed=optionsFor(query);
  if(parsed.status!==200)return JSON.stringify({ok:false,error:parsed.value.error});
  const effectiveOptions=resolvePresetOptions(parsed.value,input.policy?.presetSelections);
  const studio=csPrepare(input.raw,env,effectiveOptions,input.policy||{},input.captureDocuments===true);
  let nodes=studio.legacy;
  if(input.mode!=='preview'&&input.mode!=='inspect'&&!nodes.some(n=>n.server!=='0.0.0.0'))return JSON.stringify({ok:false,error:'SUBSCRIPTION_NO_USABLE_NODES'});
  if(input.mode==='preview')return JSON.stringify({ok:true,catalog:studio.rows,profiles:studio.profiles,sourceNodeCount:studio.rows.length,privateDocuments:studio.privateDocuments});
  // Build once, then derive inclusion and effective passports from that exact graph.
  // A policy-only preview never reaches this block.
  try{
    let profile=buildProfile(input.raw,env,{...effectiveOptions,studio});
    const resources=input.policy?.resources;
    let schemeMap=new Map();
    if(resources){
      const compiled=compileResources(profile,resources);
      profile=compiled.profile;schemeMap=compiled.schemes;
    }
    if(input.policy?.topology){
      profile=compileTopology(profile,input.policy.topology,{rows:studio.rows,occurrenceByTag:Object.fromEntries(studio.outboundIDs),identityRefs:input.policy.identityRefs??{}});
    }
    validateResourceDependencies(profile,resources);
    if(resources?.defaultDnsSchemeId){
      const servers=schemeMap.get(resources.defaultDnsSchemeId);
      if(!servers)throw new Error("CS2_DNS_SCHEME_MISSING");
      const index=profile.dns.rules.findIndex(rule=>rule.tag==="dns-eval-default-proxy");
      if(index<0)throw new Error("CS2_DEFAULT_DNS_ANCHOR_MISSING");
      profile.dns.rules.splice(index,profile.dns.rules.length-index,...(servers.length===1?[{action:"route",server:servers[0]}]:buildDnsCascade({},"cs2-default",servers,DNS_TIMEOUT)));
      profile.dns.final=servers[0];
    }
    const cs2Services=input.policy?.services===undefined?undefined:resolveServiceDnsSchemes(input.policy.services,schemeMap);
    if(input.policy?.addressGroups||cs2Services!==undefined&&(!Array.isArray(cs2Services)||cs2Services.length)){
      const routeAnchor=profile.route.rules.findIndex(item=>Array.isArray(item.rule_set)&&item.rule_set.includes(SRS.proxy[0].tag));
      const dnsAnchor=profile.dns.rules.findIndex(item=>item.tag==='dns-eval-proxy-srs');
      profile=compileServicePolicies(profile,cs2Services??[],{route:routeAnchor,dns:dnsAnchor},input.policy?.addressGroups);
    }
    const baselineJSON=input.policy?.graphEdits?.length ? JSON.stringify(profile,null,2)+'\n' : undefined;
    profile=applyEffectiveGraphEdits(profile,input.policy?.graphEdits);
    const byID=new Map();
    for(const node of profile.outbounds){
      const id=studio.outboundIDs.get(node.tag);
      if(id){if(!byID.has(id))byID.set(id,[]);byID.get(id).push(csRedact(node));}
    }
    const byTag=new Map(profile.outbounds.map(n=>[n.tag,n]));
    const memberships=new Map();
    for(const [pool,tag] of [['base','Авто · Базовая'],['white','Авто · Белые'],['russia',RUSSIA_CHAIN.transportAutoTag],['gemini','Gemini • Авто'],['claude','Claude • Авто']]){
      const seen=new Set(), walk=t=>{
        if(seen.has(t))return;seen.add(t);
        const item=byTag.get(t);if(!item)return;
        if(Array.isArray(item.outbounds)){item.outbounds.forEach(walk);return;}
        const id=studio.outboundIDs.get(t);
        if(id){if(!memberships.has(id))memberships.set(id,[]);memberships.get(id).push(pool);}
      };
      walk(tag);
    }
    for(const row of studio.rows){row.effectiveJSON=JSON.stringify(byID.get(row.id)||[],null,2);row.included=byID.has(row.id);row.generatorPools=memberships.get(row.id)||[];}
    return JSON.stringify({ok:true,json:JSON.stringify(profile,null,2)+'\n',baselineJSON,catalog:studio.rows,profiles:studio.profiles,nodeCount:profile.outbounds.filter(x=>x.type==='vless'&&!x.detour).length,sourceNodeCount:nodes.length,generationError:null});
  }catch(e){
    if(input.mode!=='inspect')throw e;
    const generationError=/^[A-Z0-9_]{1,100}$/.test(String(e?.message||''))?e.message:'GENERATION_FAILED';
    return JSON.stringify({ok:true,catalog:studio.rows,profiles:studio.profiles,sourceNodeCount:studio.rows.length,generationError});
  }
 } catch(error) {
  const code=String(error?.message||'GENERATION_FAILED');
  return JSON.stringify({ok:false,error:/^[A-Z0-9_]{1,100}$/.test(code)?code:'GENERATION_FAILED'});
 }
};
})();

"""###
}
