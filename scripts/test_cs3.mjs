import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import {emptyDocument,importGraph,compileDocument,prepareCandidate} from '../ConfigStudio3/compiler.mjs';
const direct={type:'direct',tag:'direct'};
const slot=(id,emit)=>({$cs3Binding:id,emit});
const row=(id,name,server)=>({id,name,protocol:'vless',node:{type:'vless',tag:name,server,server_port:443,uuid:'11111111-1111-4111-8111-111111111111'}});
const snapshots={provider:[row('a','Base','a.example.net'),row('b','White','b.example.net')]};
function manual(){
 const d=emptyDocument();d.sources=[{id:'provider'}];
 d.bindings=[{id:'base',sourceId:'provider',tagPrefix:'node-',where:[{field:'name',op:'notContains',value:'White'}],required:true}];
 d.graph.outbounds=[direct,{type:'selector',tag:'choice',outbounds:[slot('base','tags')]},slot('base','nodes')];
 d.graph.route.final='choice';return d;
}
test('empty configuration is genuinely empty; no hidden rules, defaults or services',()=>{
 assert.deepEqual(compileDocument(emptyDocument()),emptyDocument().graph);
});
test('template and manually created document have identical semantics',()=>{
 const template=JSON.parse(fs.readFileSync(new URL('../ConfigStudio3/templates/example.json',import.meta.url)));
 assert.deepEqual(compileDocument(template,snapshots),compileDocument(manual(),snapshots));
});
test('refresh materializes new stable members without rewriting user configuration',()=>{
 const d=manual(),before=JSON.stringify(d);
 const graph=compileDocument(d,{provider:[...snapshots.provider,row('c','Base 2','c.example.net')]});
 assert.deepEqual(graph.outbounds[1].outbounds,['node-a','node-c']);
 assert.equal(JSON.stringify(d),before);
});
test('deleting a component does not reintroduce it',()=>{
 const d=manual();d.graph.route.rules.push({domain:['example.net'],action:'route',outbound:'direct'});
 assert.equal(compileDocument(d,snapshots).route.rules.length,1);
 d.graph.route.rules=[];assert.deepEqual(compileDocument(d,snapshots).route.rules,[]);
});
test('missing source, missing reference, duplicates and cycle reject',()=>{
 assert.throws(()=>compileDocument(manual(),{}),/CS3_SNAPSHOT/);
 const d=manual();d.graph.route.final='unknown';assert.throws(()=>compileDocument(d,snapshots),/CS3_REFERENCE/);
 d.graph.route.final='choice';d.graph.outbounds.push(direct);assert.throws(()=>compileDocument(d,snapshots),/CS3_TAG/);
 d.graph.outbounds.pop();d.graph.outbounds[1].outbounds=['choice'];assert.throws(()=>compileDocument(d,snapshots),/CS3_CYCLE/);
});
test('invalid predicate and prototype keys reject before processing',()=>{
 const d=manual();d.bindings[0].where=[{field:'unknown',op:'equals',value:'a'}];
 assert.throws(()=>compileDocument(d,{provider:[]}),/CS3_CONDITION/);
 assert.throws(()=>importGraph(JSON.parse('{"__proto__":{"bad":true}}')),/CS3_KEY/);
});
test('unknown fields and ordering, zero false null survive import',()=>{
 const graph={outbounds:[direct],route:{final:'direct',rules:[]},future:{order:[2,1],zero:0,flag:false,unset:null}};
 assert.equal(JSON.stringify(compileDocument(importGraph(graph))),JSON.stringify(graph));
});
test('candidate requires actual core callback; a failed refresh has no side effects',async()=>{
 const d=manual(),old=JSON.stringify(d);
 await assert.rejects(prepareCandidate(d,snapshots),/CS3_CORE_VALIDATOR/);
 await assert.rejects(prepareCandidate(d,snapshots,async()=>false),/CS3_CORE_REJECTED/);
 assert.equal(JSON.stringify(d),old);
 const result=await prepareCandidate(d,snapshots,async j=>JSON.parse(j).route.final==='choice');
 assert.equal(JSON.parse(result.json).route.final,'choice');
});
test('real legacy B111 graph can migrate as explicit editable configuration without a second generator pass',()=>{
 const swift=fs.readFileSync(new URL('../ApplicationLibrary/LocalGenerator/LocalGeneratorBundle.swift',import.meta.url),'utf8');
 const script=swift.split('###"""')[1].split('"""###')[0];
 const ctx=vm.createContext({URL,URLSearchParams,TextEncoder,TextDecoder,structuredClone,atob,console:{warn(){},info(){},error(){}}});
 vm.runInContext(script,ctx);
 const node=(tag,server)=>({...row('a',tag,server).node,tag,tls:{enabled:true,server_name:server}});
 const raw=JSON.stringify([node('Gemini Base','a.example.net'),node('Gemini Other','b.example.net'),node('Белый список','w.example.net'),node('Россия transport','r.example.net')]);
 const query={white:'true',ruchain:'true',gmode:'true',gemini_dns:'true',corp:'true',corp_demo:'true',tail:'true',localdev:'true',sniff_guard:'true',direct_frag:'true'};
 const env={GEMINI_NODES:'Gemini',CORP_DNS_DYNAMIC:'true'};
 const result=JSON.parse(ctx.__localYcGenerator(JSON.stringify({raw,env,query,mode:'generate',policy:{}})));
 assert.equal(result.ok,true,result.error);
 const graph=JSON.parse(result.json),doc=importGraph(graph);
 assert.deepEqual(compileDocument(doc),graph);
 // Remove an actual optional rule set and its references explicitly; no regeneration.
 const tag='apple-domains';
 doc.graph.route.rule_set=doc.graph.route.rule_set.filter(r=>r.tag!==tag);
 for(const layer of [doc.graph.route,doc.graph.dns])layer.rules=layer.rules.filter(r=>!r.rule_set?.includes(tag));
 assert.ok(!compileDocument(doc).route.rule_set.some(r=>r.tag===tag));
});

test('async core validation cannot race caller edits into accepted document',async()=>{
 const doc=manual();let release;const gate=new Promise(r=>{release=r});
 const pending=prepareCandidate(doc,snapshots,async()=>{await gate;return true;});
 doc.graph.route.final='direct';release();const accepted=await pending;
 assert.equal(accepted.document.graph.route.final,'choice');
 assert.equal(JSON.parse(accepted.json).route.final,'choice');
});
