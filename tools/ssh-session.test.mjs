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
send(a,'truncated');assert.equal(a.output,'');assert.equal(a.state,'ready');
send(a,'data','Yg==');assert.equal(a.output,'2:Yg==');
const b = create('A');assert.equal(b.state,'auth');
const c = create('B');assert.equal(c.state,'verify');assert.equal(calls.length,2);
c.close(); await c.trust();assert.equal(calls.length,2);
const d = create('C'); const e = create('D');await d.trust();await e.trust();
assert.equal(e.state,'closed');assert.deepEqual(calls,[a.id,b.id,d.id]);
a.close();assert.equal(a.output,'');
const answers=[];
ssh.answer=(...args)=>answers.push(args);
const challenge=(id)=>{
  events.push(JSON.stringify({type:'challenge',challengeId:id,echo:false,data:'OTP\u202e?'}));
  d.read();
};
challenge(1);
assert.equal(d.state,'challenge');assert.equal(d.prompt,'OTP ?');
d.answer(0,'stale');d.answer(1,'demo');d.answer(1,'duplicate');
assert.equal(d.state,'auth');assert.equal(d.prompt,'');
challenge(2);db.clear();d.answer(2,'discard');
assert.equal(d.state,'closed');assert.equal(d.prompt,'');
assert.deepEqual(answers,[[d.id,1,'demo']]);
console.log('SSH session checks passed');

// The terminal bridge must never persist arbitrary web content or commands.
const settingsSource = readFileSync(new URL('../main/src/main/ets/ssh/SshTerminal.ets', import.meta.url),'utf8')
  .split('class TerminalBridge')[0].replace(/^import .*;$/gm,'');
const [check,keys] = Function(stripTypeScriptTypes(settingsSource)+'\nreturn [checkedSettings,KEYS];')();
const layout = {fontSize:12,collapsed:true,order:keys.slice().reverse()};
assert.deepEqual(JSON.parse(check(JSON.stringify({...layout,secret:'discard'}))),layout);
for(const bad of [{fontSize:30},{fontSize:9.2},{collapsed:'false'},{order:keys.slice(2)},{order:keys.map(()=>keys[0])}]) {
  assert.equal(check(JSON.stringify({...layout,...bad})), '');
}
console.log('SSH layout checks passed');

const managerSource = readFileSync(new URL('../main/src/main/ets/utils/BackgroundServiceManager.ets', import.meta.url),'utf8')
  .replace(/^import .*;$/gm,'').replace('export class','class');
const actions=[];
const task={BackgroundMode:{DATA_TRANSFER:1,AUDIO_RECORDING:2},
  startBackgroundRunning:async(ctx,m)=>actions.push(`start:${ctx.name}:${m}`),
  stopBackgroundRunning:async(ctx)=>actions.push(`stop:${ctx.name}`)};
const manager=Function('backgroundTaskManager','notificationManager',stripTypeScriptTypes(managerSource)+
  '\nreturn BackgroundServiceManager;')(task,{isNotificationEnabled:async()=>false,requestEnableNotification:async()=>{},cancel:async()=>{}});
manager.createWantAgent=async()=>({});
const main={name:'main'},independent={name:'ssh'};
manager.init(main);
assert.equal(await manager.setSshActive(1,independent),true);
await manager.setSshActive(2,main);
await manager.setSshActive(1,null);
await manager.startWebServer('web');
await manager.setSshActive(2,null);
assert.deepEqual(actions,['start:ssh:1','stop:ssh','start:main:1']);
await manager.startRecordingTask();await manager.stopRecordingTask();await manager.stopWebServer();
assert.deepEqual(actions.slice(3),['stop:main','start:main:2','stop:main','start:main:1','stop:main']);
console.log('SSH background ownership checks passed');
