// Node 24: exercise the actual ArkTS state machine, not the network or user credentials.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
const source = readFileSync(new URL('../main/src/main/ets/ssh/SshSession.ets', import.meta.url),'utf8')
  .replace(/^import .*;$/gm,'').replace(/@ObservedV2|@Trace /g,'').replace('export class','class');
const events = [], calls = [];
const ssh = { start(){}, close(){}, poll:()=>events.shift() || '', auth:id=>calls.push(id) };
const Session = Function('ssh', stripTypeScriptTypes(source) + '\nreturn SshSession;')(ssh);
const db = new Map();
const pins = { getSync:(key,fallback)=>db.get(key) ?? fallback, putSync:(k,v)=>db.set(k,v), flush:async()=>{} };
const target = {host:'test.invalid',port:22,user:'demo',label:'test',password:'test-only',key:''};
const send = (s,type,data='')=>{events.push(JSON.stringify({type,data}));s.read();};
const create = (key)=>{
  const s = new Session(target,pins);
  assert.equal(s.target.password,'');
  send(s,'fingerprint','SHA256:'+key.repeat(43));
  return s;
};
const a = create('A');
assert.equal(a.state,'verify'); assert.equal(calls.length,0);
await a.trust(); assert.deepEqual(calls,[a.id]);
send(a,'ready');send(a,'data','YQ==');assert.equal(a.output,'0:YQ==');
const b = create('A');assert.equal(b.state,'auth');
const c = create('B');assert.equal(c.state,'verify');assert.equal(calls.length,2);
c.close(); await c.trust();assert.equal(calls.length,2);
const d = create('C'); const e = create('D');await d.trust();await e.trust();
assert.equal(e.state,'closed');assert.deepEqual(calls,[a.id,b.id,d.id]);
a.close();assert.equal(a.output,'');
console.log('SSH session checks passed');
