// Portable CS2 resolver, DNS scheme and remote rule-set compiler.
export function compileResources(profile, resources) {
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

export function validateResourceDependencies(profile, resources) {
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

export function resolveServiceDnsSchemes(services, schemes) {
  if(!Array.isArray(services))throw new Error("POLICY_SERVICES_INVALID");
  return services.map(item=>{
    if(!item?.dnsSchemeId)return item;
    if(item.enabled===false)return item;
    const servers=schemes.get(item.dnsSchemeId);
    if(!servers)throw new Error("CS2_DNS_SCHEME_MISSING");
    return {...item,dnsServers:servers};
  });
}
