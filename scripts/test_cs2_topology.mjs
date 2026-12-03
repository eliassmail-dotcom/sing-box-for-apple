import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import {compileTopology} from "../ConfigStudio2/topology-compiler.mjs";
const fixture=()=>({outbounds:[{type:"direct",tag:"direct"},{type:"vless",tag:"A",server:"a.test",tls:{enabled:true,reality:{enabled:true}},domain_resolver:{server:"boot"},tcp_concurrent:true},{type:"vless",tag:"B",server:"b.test",tls:{enabled:true,reality:{enabled:true}}},{type:"selector",tag:"Стратегия",outbounds:["A","B"],interrupt_exist_connections:true}],dns:{servers:[{tag:"boot"},{tag:"via",detour:"A"}]},route:{rules:[]}});
const context={occurrenceByTag:{A:"a",B:"b"},rows:[{id:"a",fingerprint:"fa",name:"Alpha",country:"NL",labels:["work"],userAllowed:true},{id:"b",fingerprint:"fb",name:"Beta",country:"DE",labels:[],userAllowed:true}],identityRefs:{"connection:one":["a"],"logical:both":["a","b"]}};
const group=(id,members=[],filters=[])=>({id,title:id,members,filters});
const ref=(kind,id)=>({kind,id});
const topology=(groups=[],strategies=[],chains=[])=>({version:1,groups,strategies,chains});
const strategy=(id,groupId,mode)=>({id,title:id,groupId,mode});
test("empty topology unchanged",()=>{const p=fixture();assert.equal(compileTopology(p,topology(),context),p)});
test("group membership and strategy independent, stable tags",()=>{
 const p=fixture(),g=group("g",[ref("connection","one"),ref("logical","both")]);
 const o=compileTopology(p,topology([g],[strategy("s","g","hold"),strategy("t","g","roundRobin")]),context);
 const [hold,rr]=o.outbounds.slice(-2);assert.deepEqual(hold.outbounds,["A","B"]);assert.equal(hold.tolerance,false);assert.equal(hold.interrupt_exist_connections,true);assert.equal(rr.mode,"balancer");assert.deepEqual(rr.balancer.sticky_hash,["none"]);assert.equal(p.outbounds.length,4);
});
test("dynamic filters and nested group preserve order",()=>{
 const g=group("g",[],[{field:"labels",match:"exact",action:"include",value:"work"}]);
 const h=group("h",[ref("group","g"),ref("builtin","B")]);
 const o=compileTopology(fixture(),topology([g,h],[strategy("s","h","manual")]),context);
 assert.deepEqual(o.outbounds.at(-1).outbounds,["A","B"]);
});
test("empty groups cannot be used by strategy",()=>assert.throws(()=>compileTopology(fixture(),topology([group("g")],[strategy("s","g","manual")]),context),/CS2_EMPTY_GROUP/));
test("missing identity fails closed",()=>assert.throws(()=>compileTopology(fixture(),topology([group("g",[ref("connection","missing")])]),context),/CS2_IDENTITY_MISSING/));
test("group cycles and cross-kind cycles rejected",()=>{
 assert.throws(()=>compileTopology(fixture(),topology([group("g",[ref("group","g")])]),context),/CS2_DEPENDENCY_CYCLE/);
 assert.throws(()=>compileTopology(fixture(),topology([group("g",[ref("strategy","s")])],[strategy("s","g","manual")]),context),/CS2_DEPENDENCY_CYCLE/);
});
test("two-hop copies with per-hop overrides, no mutation of original nodes",()=>{
 const p=fixture(),g=group("g",[ref("builtin","A")]),h=group("h",[ref("builtin","B")]);
 const c={id:"c",title:"chain",hops:[{groupId:"g",mode:"manual"},{groupId:"h",mode:"hold",overrides:{recordFragment:false,keyShare:"classical",dnsResolver:"via"}}]};
 const o=compileTopology(p,topology([g,h],[],[c]),context),copy=o.outbounds.find(x=>x.tag==="cs2-hop-c-1-0");
 assert.equal(copy.detour,"cs2-chain-c-hop-0");assert.equal(copy.tls.record_fragment,false);assert.equal(copy.tls.reality.key_share,"classical");assert.deepEqual(copy.domain_resolver,{server:"via"});assert.equal(o.outbounds.at(-1).tag,"cs2-chain-c");assert.equal(p.outbounds[2].detour,undefined);
});
test("hop cannot reuse a detoured leaf or turn on chained IP race",()=>{
 const g=group("g",[ref("builtin","A")]);
 const c={id:"c",title:"c",hops:[{groupId:"g"},{groupId:"g",overrides:{tcpConcurrent:true}}]};
 assert.throws(()=>compileTopology(fixture(),topology([g],[],[c]),context),/CS2_HOP_RACE/);
});
test("LX strategy mode uses verified core names",()=>{
 const g=group("g",[ref("builtin","A")]);const o=compileTopology(fixture(),topology([g],[strategy("s","g","failover"),strategy("t","g","fastest")]),context);
 assert.equal(o.outbounds.at(-2).mode,"failover");assert.equal(o.outbounds.at(-2).tolerance,undefined);assert.equal(o.outbounds.at(-1).tolerance,50);
});
test("shared topology compiler embedded exactly",()=>{
 const swift=fs.readFileSync(new URL("../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift",import.meta.url),"utf8");
 const source=fs.readFileSync(new URL("../ConfigStudio2/topology-compiler.mjs",import.meta.url),"utf8").replace(/^export /gm,"");
 assert.ok(swift.includes(source));
});
