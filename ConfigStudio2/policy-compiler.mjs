// Shared pure CS2 policy overlay; independent of Apple/Windows/cloud I/O.
// A caller must supply stable persisted base rule IDs and validate the result with the actual core.
export function buildDnsCascade(scope, id, servers, timeout = "3s") {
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

export function compilePolicyRules(input) {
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

export function resolveAddressGroups(groups) {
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

export function compileServicePolicies(profile, services, anchors, addressGroups) {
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

export function compilePresetRules(profile,preset,anchors) {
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

export function resolvePresetOptions(options,selections) {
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
