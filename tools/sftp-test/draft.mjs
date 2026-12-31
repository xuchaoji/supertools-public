import { stripTypeScriptTypes } from 'node:module';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { createHash, randomUUID } from 'node:crypto';
const src=readFileSync(new URL('../../main/src/main/ets/ssh/RemoteDraft.ets',import.meta.url),'utf8');
const files=new Map();
const adapters={
 util:{generateRandomUUID:()=>randomUUID(),TextEncoder:class{encodeInto(t){return new TextEncoder().encode(t)}},TextDecoder:{create:()=>({decodeWithStream:b=>new TextDecoder().decode(b)})}},
 fs:{OpenMode:{},open:async path=>({fd:path}),close:async()=>{},unlink:async path=>files.delete(path),rename:async (src,dst)=>{files.set(dst,files.get(src));files.delete(src)}},
 editDigest:async b=>createHash('sha256').update(b).digest('hex'),
 readEditBytes:async key=>files.get(key),writeEditBytes:async (key,b)=>files.set(key,b)
};
globalThis.draftMocks=adapters;
async function load(id){const code='const {util,fs,editDigest,readEditBytes,writeEditBytes}=globalThis.draftMocks;\n'+stripTypeScriptTypes(src.replace(/^import .*$/gm,''))+'\n//# sourceURL=Draft'+id+'.js';return import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'))}
const first=await load(1),next=await load(2);
const args=['/cache','key:user:host:fingerprint','/test.txt'];const digest='f'.repeat(64);
for(const text of ['中文\n草稿🐈','', 'a\n'.repeat(100000)]){
 await first.writeDraft(...args,digest,text);assert.equal(files.size,1);
 const restored=await next.readDraft(...args);assert.equal(restored.digest,digest);assert.equal(restored.text,text);
}
assert.equal(await next.readDraft('/cache','other','/test.txt'),null);
assert.equal(await next.readDraft('/cache',args[1],'/another'),null);
assert.equal(files.size,1);
await assert.rejects(first.writeDraft(...args,digest,'x'.repeat(40000)));
const record=await next.readDraft(...args);record.at=1;
assert.equal(first.checkDraft(JSON.stringify(record),args[1],args[2],Date.now()),null);
await first.forgetDraft(...args);assert.equal(files.size,0);
console.log('Draft: simulated restart, account/path isolation, empty text, expiry, size guard and removal passed');
