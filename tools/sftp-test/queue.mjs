import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
import { strict as assert } from 'node:assert';
const src = readFileSync(new URL('../../main/src/main/ets/ssh/SftpQueue.ets',import.meta.url),'utf8');
const code = stripTypeScriptTypes(src.replace(/^import .*$/gm,'').replace(/@ObservedV2|@Trace /g,''));
const opened=[], closed=[], controls=[], events=[], renamed=[];
let complete, mtime=1;
function approve(item){item.overwrite=true;item.expectedLocal={size:1,mtime:1,path:item.uri};item.expectedRemote={size:1,mtime:1,path:item.remote};}
globalThis.queueMocks = {
  util:{generateRandomUUID:()=> 'a'.repeat(32)},
  fs:{OpenMode:{WRITE_ONLY:1,READ_ONLY:0,READ_WRITE:2,CREATE:16,NOFOLLOW:32},access:async()=>false,unlink:async()=>{},rename:async(a,b)=>{renamed.push([a,b])},lstat:async()=>({size:1,mtime:1,isFile:()=>true}),stat:async()=>({size:0}),open:async uri=>{opened.push(uri);return {fd:opened.length}},closeSync:f=>closed.push(f.fd)},
  ssh:{transferStatus:()=>JSON.stringify({done:100,total:1000,control:0}),transferControl:(id,cmd)=>{controls.push(cmd);return true}},
  BrowserChannel:class {
    request(op,path,arg,fd){events.push([op,path,arg,fd]);if(op==='stat')return Promise.resolve({meta:{mode:0o100600,size:1,mtime}});if(op==='rename'||op==='replace') return Promise.resolve({});return new Promise((resolve,reject)=>{complete=ok=>ok?resolve({}):reject(Error('模拟失败'))})}
    close(){}
  }
};
const store=new Map();globalThis.queueMocks.PreferencesUtil={putSync:(k,v)=>store.set(k,v),getStringSync:k=>store.get(k)||''};
const paths=readFileSync(new URL('../../main/src/main/ets/ssh/SftpBrowser.ets',import.meta.url),'utf8');
const helpers=stripTypeScriptTypes(paths.slice(paths.indexOf('export function validName'),paths.indexOf('export function joinPath')));
const {TransferItem,SftpQueue} = await import('data:text/javascript;base64,'+Buffer.from('const {fs,ssh,util,BrowserChannel,PreferencesUtil}=globalThis.queueMocks;'+helpers+code+'\n//# sourceURL=SftpQueue.js').toString('base64'));
const tick=()=>new Promise(resolve=>setImmediate(resolve));
const items=()=>['a','b','c'].map((n,i)=>new TransferItem('/'+n,n,i===1));
const q=new SftpQueue(1);
const a=items(); const p=q.run(a);await tick();assert(q.running);assert.deepEqual(closed,[1]);
await q.run(items()); assert.equal(opened.length,1);
q.control(1);assert.equal(a[0].state,'已暂停');q.control(0);complete(true);await tick();
assert.equal(q.current,1);complete(false);await tick();assert.equal(q.current,2);complete(true);await p;
assert.equal(a[1].state,'失败');assert.equal(q.summary,'已完成 2 / 3');assert.deepEqual(closed,[1,2,3]);
const b=items();const next=q.run(b);await tick();q.control(2); complete(false);await next;
assert.deepEqual(controls,[1,0,2]);assert.equal(opened.length,4);assert.equal(b[2].state,'已取消');
q.retry();await tick();assert.equal(events.at(-1)[2],'resume');complete(true);await tick();
assert.equal(events.at(-2)[0],'rename');assert.equal(events.at(-1)[2],'');q.control(2);complete(false);await tick();
const snapshot=q.snapshot();
const c=[new TransferItem('/existing','c',false)];approve(c[0]);const cp=q.run(c);await tick();complete(true);await tick();await cp;
assert.equal(events.at(-1)[0],'replace');
const dl=[new TransferItem('/remote.bin','/local/target.bin',true)];approve(dl[0]);dl[0].tree=true;const dp=q.run(dl);await tick();complete(true);await tick();await dp;
assert.equal(renamed.at(-1)[1],'/local/target.bin');assert(renamed.at(-1)[0].endsWith('.part'));
const stale=new TransferItem('/existing','c',false);approve(stale);
const attempted=q.run([stale]);await tick();mtime=2;complete(true);await attempted;
assert.equal(stale.state,'失败');assert.equal(events.at(-1)[0],'stat');
q.close();assert.equal(q.items.length,0);
const fresh=new SftpQueue(2);fresh.restore(snapshot);assert.equal(fresh.running,false);
assert.equal(fresh.items.length,2);assert.equal(fresh.items[1].staging,b[2].staging);
assert.equal(fresh.items[0].state,'连接中断');fresh.close();
console.log('Queue serialization, pause, cancel, resume, staging, reconnect and descriptor release passed');
const q1=new SftpQueue(100);
assert(!q1.restorePersisted('host1:trusted'));
const transfer=q1.run([new TransferItem('/a.txt','file://docs/local/a.txt',false)]);await tick();
assert(store.size===1);const [key]=store.keys();const raw=store.get(key);
assert.equal(JSON.parse(raw).items[0].resumable,true);
complete(false);await transfer;q1.close();
assert(!new SftpQueue(100).restorePersisted('host1:otherfingerprint'));
const restored=new SftpQueue(999);assert(restored.restorePersisted('host1:trusted'));
assert.equal(restored.items[0].remote,'/a.txt');assert.equal(restored.running,false);
restored.forget();assert(!store.get(key));
for(const modify of [obj=>obj.at=1,obj=>obj.items[0].staging='/different/path',obj=>obj.items[0].uri='/private/path',obj=>obj.items[0].remote='/a/../b']){
 const obj=JSON.parse(raw);modify(obj);store.set(key,JSON.stringify(obj));assert(!new SftpQueue(5).restorePersisted('host1:trusted'));
}
console.log('Persisted recovery: restart, host isolation, expiry, path validation and forget passed');
const independent=new SftpQueue(11);let attempts=0,released=0;
independent.allowIndependent(async()=>({id:200+attempts++,state:'ready',message:'SSH 连接中断',read(){if(attempts===1)this.state='closed'},close(){released++}}));
independent.dedicated=true;
const isolatedJob=independent.run(items().slice(0,1));await tick();assert(independent.isolated);
complete(false);await tick();assert.equal(attempts,2);assert.equal(events.at(-1)[2],'resume');complete(true);await isolatedJob;
assert.equal(released,2);assert.equal(independent.items[0].state,'已完成');assert(!independent.isolated);
independent.allowIndependent(async()=>({id:301,state:'verify',message:'',read(){},close(){released++}}));
const before=events.length;await independent.run(items().slice(0,1));assert.equal(events.length,before);assert.equal(independent.items[0].state,'失败');
independent.close();console.log('Independent queue: transient disconnect, one resume, no silent auth fallback and cleanup passed');
