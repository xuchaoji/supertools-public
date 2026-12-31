// Run on Node 24. Exercise the actual ArkTS helpers without a device.
import { strict as assert } from 'node:assert';
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
const store = new Map();
async function load(name) {
  const source = readFileSync(new URL(`../../main/src/main/ets/ssh/${name}.ets`, import.meta.url), 'utf8');
  const code = stripTypeScriptTypes(source.split('@ComponentV2')[0].replace(/^import .*$/gm, ''));
  const mocks = `const PreferencesUtil = globalThis.sftpPrefs;
  const util = {TextDecoder:{create:(name,options)=>({decodeWithStream:b=>new TextDecoder(name,options).decode(b)})},
    TextEncoder:class {encodeInto(text){return new TextEncoder().encode(text)}}};`;
  return import('data:text/javascript;base64,'+Buffer.from(mocks+code).toString('base64'));
}
globalThis.sftpPrefs = { putSync:(key,value)=>store.set(key,value), getStringSync:key=>store.get(key) };
const browser = await load('SftpBrowser');
const {sharedFiles,SftpInbox} = await load('SftpInbox');
const shared=['file://docs/dir/a%20b.txt'];
assert.deepEqual(sharedFiles(shared,'self'),shared);
for(const uri of ['file:///etc/passwd','file://self/app.db','https://a/b','file://docs/%2e%2e/b','file://docs/%2fabc','file://docs/a%00b']) {
  assert.deepEqual(sharedFiles([uri],'self'),[]);
}
const stale=SftpInbox.clear();const valid=SftpInbox.clear();
assert(!SftpInbox.put(stale,shared,'self'));assert(SftpInbox.put(valid,shared,'self'));
assert.deepEqual(SftpInbox.take(),shared);assert.deepEqual(SftpInbox.take(),[]);
globalThis.validName = browser.validName;
const local = await load('SftpLocal');
assert.equal(local.documents(['file://docs/a%20%23.txt'])[0].name,'a #.txt');
assert.throws(()=>local.documents(['file://docs/%2e%2e']));
assert.throws(()=>local.documents(['file://docs/dir%2Fbad']));
assert.throws(()=>local.documents(['file://docs/a','file://docs/b/a']));
delete globalThis.validName;
const text = await load('RemoteEditText');
const preview = await load('SftpPreview');
assert.equal(preview.tailRequest(4000,4000,true),'');
assert.equal(preview.tailRequest(4000,4000,false),'tail');
assert.equal(preview.tailRequest(4000,4003,true),'3872');
assert.equal(preview.tailRequest(4000,12,false),'tail');
assert.equal(preview.tailRequest(4000,80000,false),'tail');
const bytes=s=>new TextEncoder().encode(s);
assert.deepEqual(preview.mergeTail(bytes('abc'),3,bytes('bcdef'),1,6),bytes('abcdef'));
assert.equal(preview.mergeTail(bytes('abc'),3,bytes('XYdef'),1,6),null);
assert.equal(preview.mergeTail(bytes('abc'),3,bytes('bcdef'),1,10),null);
assert.equal(preview.mergeTail(new Uint8Array(65536),65536,new Uint8Array(512),65408,65920).length,65536);
const raster = await load('SftpImage');
assert.equal(raster.rasterHeader(Uint8Array.of(137,80,78,71,13,10,26,10,0,0,0,0)),true);
assert.equal(raster.rasterHeader(new TextEncoder().encode('<svg onload="alert(1)">')),false);
assert.equal(raster.rasterScale(3200,2000),0.5);
assert.throws(()=>raster.rasterScale(30000,10));
assert.throws(()=>raster.rasterScale(5000,5000));
const {compareText} = await load('SftpDiff');
assert.deepEqual(compareText('a\nb\nc','a\nB\nc'),[{sign:'-',line:2,text:'b'},{sign:'+',line:2,text:'B'}]);
assert.deepEqual(compareText('a','a\n'),[{sign:'+',line:2,text:''}]);
assert.deepEqual(compareText('a\na','a'),[{sign:'-',line:2,text:'a'}]);
assert.deepEqual(compareText('',''),[]);
assert.throws(()=>compareText('x\n'.repeat(1000),'y\n'.repeat(1000)));
assert.equal(preview.hexDump(new Uint8Array([0,255,16]), 65536).trim(),'00010000  00 ff 10');
assert.deepEqual(preview.previewLines('a\r\nERRor 1\nwarning','error',true),['ERRor 1']);
const many = Array.from({length:900},(_,i)=>String(i)).join('\n');
assert.equal(preview.previewLines(many,'',false).length,900);
assert.equal(preview.previewLines(many,'',true)[0],'500');
const long='a'.repeat(2047)+'🐈'+'b'.repeat(3000);
assert.equal(preview.previewLines(long,'',true).join(''),long);
delete globalThis.sftpPrefs;
for(const input of ['', '\ufeff', '中文\r\n🐈\r\n', 'line\rnext', '\ufeffa\nb\r\nc\r', 'no ending']) {
  const bytes = new TextEncoder().encode(input);
  const parsed = text.parseEdit(bytes);
  assert.deepEqual(text.editBytes(parsed,parsed.text,false),bytes);
}
for (const invalid of [[0],[0xc0,0x80],[0xff],[0xed,0xa0,0x80]]) {
  assert.throws(()=>text.parseEdit(new Uint8Array(invalid)));
}
const mixed = text.parseEdit(new TextEncoder().encode('a\nb\r\n'));
assert.throws(()=>text.editBytes(mixed,'a\nb',false));
assert.throws(()=>text.editBytes(mixed,'\ud800',true));
assert.throws(()=>text.parseEdit(new Uint8Array(2097153)));
assert.throws(()=>text.parseEdit(new TextEncoder().encode('x'.repeat(530000))),/longLine/);
for(const name of ['..','.', 'a/b','file\0.txt','a\u202Eaaa','\\test','\n']) assert.equal(browser.validName(name),false);
assert.equal(browser.absolute('/a/../b'),'');
assert.equal(browser.joinPath('/','中文 #%.conf'),'/中文 #%.conf');
assert.equal(browser.symbolic(0o4755),'rwsr-xr-x');
assert.equal(browser.octal(0o100644),'0644');
assert.equal(browser.editable({name:'link',mode:0o120777,size:11}),false);
assert(browser.persistLocations('server1','/etc',['/tmp']));
assert.equal(browser.locations('server2').last,'');
assert.equal(browser.locations('server1').last,'/etc');
assert.equal(browser.persistLocations('','/etc',[]),false);
console.log('SFTP path, permissions, host isolation and UTF-8 roundtrip passed');
