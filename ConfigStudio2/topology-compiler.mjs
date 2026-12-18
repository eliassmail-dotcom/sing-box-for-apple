// Portable Config Studio topology compiler. No I/O and no credential logging.
export function compileTopology(profile, topology, context={}) {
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
