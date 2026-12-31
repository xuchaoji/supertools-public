import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {strict as assert} from 'node:assert';
const src=name=>readFileSync(new URL(`../../main/src/main/ets/ssh/${name}.ets`,import.meta.url),'utf8').replace(/^import .*$/gm,'');
const code=stripTypeScriptTypes(src('SftpBrowser')+'\n'+src('SftpSync'));
const mod=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'));
const {tree,difference,equalTree,additions,downloads,updates,pullUpdates}=mod;
const root={path:'/srv',dir:true,size:0,mtime:0,link:false};
const children={'/srv':[
  {path:'/srv/a',dir:true,size:0,mtime:1,link:false},
  {path:'/srv/b.sh',dir:false,size:3,mtime:1,link:false},
],'/srv/a':[{path:'/srv/a/c',dir:false,size:5,mtime:2,link:false}]};
const source={root:async p=>root,list:async p=>children[p]||[]};
const treeA=await tree(source,'/srv');
assert.deepEqual(treeA.map(x=>x.path),['/srv/a','/srv/b.sh','/srv/a/c']);
assert(equalTree(treeA,await tree(source,'/srv')));
const right=[{path:'/srv/a',dir:true,size:0,mtime:1,link:false},
  {path:'/srv/b.sh',dir:false,size:3,mtime:4,link:false}];
assert.deepEqual(difference(treeA,'/srv',right,'/srv').map(x=>({kind:x.kind,path:x.key})),[
  {kind:'rightMissing',path:'a/c'},{kind:'download',path:'b.sh'}]);
assert.deepEqual(additions(treeA,right,difference(treeA,'/srv',right,'/srv')).map(x=>x.key),['a/c']);
assert.deepEqual(downloads(treeA,right,difference(treeA,'/srv',right,'/srv')).map(x=>x.key),[]);
assert.deepEqual(downloads(treeA,right,difference(right,'/srv',treeA,'/srv')).map(x=>x.key).filter(x=>x==='a/c'),['a/c']);
// Deletions are visible, never auto-applied.
const second=[{path:'/srv/a',dir:false,size:5,mtime:2,link:false}];
await assert.rejects(tree({root:async()=>root,list:async p=>p==='/srv'?[children['/srv'][0]]:[root]},'/srv'),/不安全/);
await assert.rejects(tree(source,'/'));
await assert.rejects(tree(source,'/srv/../etc'));
await assert.rejects(tree({root:async()=>({...root,link:true}),list:async()=>[]},'/srv'));
await assert.rejects(tree({root:async()=>root,list:async()=>[{...second[0],path:'/srv/../escape'}]},'/srv'),/不安全/);
console.log('Sync tree: recursion, stable preview, conflicts, links and unsafe paths passed');
const other=[{path:'/local/x',dir:false,size:2,mtime:2,link:false}];
const remote=[];
const diff=difference(other,'/local',remote,'/remote');
assert.equal(diff[0].key,'x');assert.equal(diff[0].left,'/local/x');assert.equal(diff[0].right,'');
assert.deepEqual(additions(other,remote,diff).map(x=>x.key),['x']);
assert.throws(()=>difference(other,'/wrong',remote,'/remote'));
const left=[{path:'/local/a',dir:false,size:3,mtime:9,link:false}];
const rr=[{path:'/r/a',dir:false,size:3,mtime:1,link:false}];
const u=updates(left,rr,difference(left,'/local',rr,'/r'));
assert.equal(u.length,1);assert.equal(u[0].kind,'upload');
assert.equal(updates(left,rr,difference(rr,'/r',left,'/local')).length,0);
assert.equal(pullUpdates([{...rr[0],mtime:9}],[{...left[0],mtime:1}],difference([{...left[0],mtime:1}],'/local',[{...rr[0],mtime:9}],'/r')).length,1);
assert.equal(pullUpdates(rr,left,difference(rr,'/r',left,'/local')).length,0);
console.log('Sync roots: different absolute roots map to the same relative namespace');
const base={left,right:rr};
const plan=(a,b)=>difference(a,'/local',b,'/r',base);
assert.deepEqual(plan(left,rr),[]);
assert.equal(plan([],rr)[0].kind,'deleted');
assert.equal(plan([{...left[0],size:1}],[{...rr[0],size:8}])[0].kind,'conflict');
assert.equal(plan([{...left[0],size:1}],rr)[0].size,1);
assert.equal(difference(left,'/local',[{...rr[0],mtime:9,size:6}],'/r')[0].kind,'conflict');
