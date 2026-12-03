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
    for(const rcode of ["NOERROR","NXDOMAIN"])result.push({...scope,match_response:tag,response_rcode:rcode,action:"respond"});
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
