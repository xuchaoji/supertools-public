import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {strict as assert} from 'node:assert';
const src = name => readFileSync(new URL('../../main/src/main/ets/ssh/'+name+'.ets',import.meta.url),'utf8').replace(/^import .*$/gm,'');
class TransferItem {constructor(remote,uri,download){Object.assign(this,{remote,uri,download})}}
const local = {'/src':['空目录','.env','a'],'/src/空目录':[]};
const fs = {listFile:async path=>local[path],lstat:async path=>({isDirectory:()=>!!local[path],isFile:()=>!local[path],size:6})};
globalThis.treeMocks={TransferItem,fs};
const js=stripTypeScriptTypes(src('SftpBrowser')+'\n'+src('SftpTree')+'\n'+src('SftpScan'));
const {SftpTree,SftpScan}=await import('data:text/javascript;base64,'+Buffer.from('const {TransferItem,fs}=globalThis.treeMocks;'+js).toString('base64'));
const entries=[{name:'empty',dir:true,mode:0o40755},{name:'foo',mode:0o100644,size:15}];
const channel={request:async(op,path)=>op==='stat'?{meta:{mode:0o40755}}:{path,entries:path==='/a'?entries:[]}};
const upload=new SftpTree(channel);await upload.upload('/src','/up');
assert.equal(upload.folders,2);assert.equal(upload.bytes,12);
assert.deepEqual(upload.tasks.map(t=>t.remote),['/up','/up/空目录','/up/.env','/up/a']);
const download=new SftpTree(channel);await download.download('/a','/local');
assert.deepEqual(download.tasks.map(t=>t.uri),['/local','/local/empty','/local/foo']);
for(const bad of [{name:'../file'}, {name:'link',mode:0o120777,link:'/outside'}, {name:'FOO',size:12,mode:0o100644}]){
 entries.push(bad);await assert.rejects(new SftpTree(channel).download('/a','/local'));entries.pop();
}
local['/src']=Array(2050).fill('file');await assert.rejects(new SftpTree(channel).upload('/src','/dest'));
const stopped=new SftpTree(channel);stopped.stopped=true;await assert.rejects(stopped.download('/a','/dest'));
console.log('Tree plans: hidden items, empty folders, links, conflicts, bounds and cancel passed');
const fake={request:async(op,path)=>{
 assert.equal(op,'list');
 if(path==='/a')return {path,entries:[...entries,{name:'link',mode:0o120777,link:'/root'},{name:'../outside'}]};
 assert.equal(path,'/a/empty');
 return {path,entries:[{name:'nested.LOG',size:123,mode:0o100644}]};
}};
const scan=new SftpScan(fake,()=>{});assert.equal(await scan.walk('/a'),138);
assert.equal(scan.bytes,138);assert.equal(scan.dirs,2);assert.equal(scan.skipped,2);
assert.equal(scan.search('log',true,false)[0].path,'/a/empty/nested.LOG');
assert.equal(scan.search('',true,false)[0].size,123);
assert.equal(scan.search('empty',false,false)[0].size,123);
const partial=new SftpScan(fake,()=>{partial.stopped=true});await partial.walk('/a');assert.equal(partial.files,0);
console.log('Scan: bounded read-only traversal, aggregate bytes, search and stop passed');
