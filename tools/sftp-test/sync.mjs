import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {strict as assert} from 'node:assert';
const src=name=>readFileSync(new URL(`../../main/src/main/ets/ssh/${name}.ets`,import.meta.url),'utf8').replace(/^import .*$/gm,'');
const code=stripTypeScriptTypes(src('SftpBrowser')+'\n'+src('SftpSync'));
const mod=await import('data:text/javascript;base64,'+Buffer.from(code).toString('base64'));
const {tree,difference,equalTree,additions}=mod;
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
assert.deepEqual(difference(treeA,right).map(x=>({kind:x.kind,path:x.path})),[
  {kind:'rightMissing',path:'/srv/a/c'},{kind:'download',path:'/srv/b.sh'}]);
assert.deepEqual(additions(treeA,right,difference(treeA,right)).map(x=>x.path),['/srv/a/c']);
// Deletions are visible, never auto-applied.
const second=[{path:'/srv/a',dir:false,size:5,mtime:2,link:false}];
await assert.rejects(tree({root:async()=>root,list:async p=>p==='/srv'?[children['/srv'][0]]:[root]},'/srv'),/不安全/);
await assert.rejects(tree(source,'/'));
await assert.rejects(tree(source,'/srv/../etc'));
await assert.rejects(tree({root:async()=>({...root,link:true}),list:async()=>[]},'/srv'));
await assert.rejects(tree({root:async()=>root,list:async()=>[{...second[0],path:'/srv/../escape'}]},'/srv'),/不安全/);
console.log('Sync tree: recursion, stable preview, conflicts, links and unsafe paths passed');
