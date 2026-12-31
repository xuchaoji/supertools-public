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
const {TransferItem,SftpQueue} = await import('data:text/javascript;base64,'+Buffer.from('const {fs,ssh,util,BrowserChannel}=globalThis.queueMocks;'+code).toString('base64'));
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
