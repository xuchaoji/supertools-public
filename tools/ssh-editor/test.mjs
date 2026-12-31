import { readFile } from 'node:fs/promises';
// Run in-process, without a second Node test runner in constrained environments.
async function check(name, body) {
  let cleanup;
  try {
    await body({after: callback => { cleanup = callback; }});
    console.log('PASS:', name);
  } finally { cleanup?.(); }
}
import assert from 'node:assert/strict';
import { JSDOM, VirtualConsole } from 'jsdom';
import { Script } from 'node:vm';

const asset = name => readFile(new URL('../../main/src/main/resources/rawfile/ssh/editor/'+name,import.meta.url),'utf8');
const html = await asset('index.html'), js = await asset('editor.js');
await check('offline content security', () => {
  assert.match(html,/default-src 'none'/);
  assert.doesNotMatch(html,/unsafe-eval|https?:|unsafe-inline.*script-src/);
  assert.doesNotMatch(js,/\beval\(|\bnew Function\(|\bfetch\(|XMLHttpRequest|\bimport\(|FileReader|\.innerHTML\s*=/);
});
await check('editor bridge, text fidelity and tools', async t => {
  const errors = [], flags = [];
  let saves = 0;
  const console = new VirtualConsole().on('jsdomError',e=>errors.push(e)).on('error',e=>errors.push(e));
  const dom = new JSDOM(html,{runScripts:'outside-only', pretendToBeVisual:true, virtualConsole:console});
  const w = dom.window, d = w.document, byId = id => d.getElementById(id);
  t.after(() => w.close());
  w.Range.prototype.getClientRects = () => [];
  w.Range.prototype.getBoundingClientRect = () => new w.DOMRect();
  w.editBridge = {dirty:v=>flags.push(v), save:()=>saves++};
  new Script(js,{filename:'editor.js'}).runInContext(dom.getInternalVMContext());
  for (const text of ['', '\n', '甲😀', '中文\r\n\r\n', '<img src=x onerror=alert(1)>\n', ('x'.repeat(99)+'\n').repeat(5300)]) {
    w.loadDoc('/test.html',text);
    assert.equal(w.getDoc(),text.replaceAll('\r\n','\n'));
    assert.equal(d.querySelector('img'),null);
    assert.equal(flags.at(-1),false);
  }
  for (const ext of ['sh','ts','tsx','js','json','css','html','xml','md','sql','php','yaml','toml','env','py','go','lua','rs','c','cpp','java','conf']) {
    w.loadDoc('/etc/nginx/a.'+ext,'a\nb\n');
    assert.notEqual(byId('syntax').textContent,'纯文本');
  }
  byId('jump').click(); byId('line').value='2'; byId('go').click();
  assert.match(byId('position').textContent,/行 2/);
  const slash = [...byId('keys').children].find(el=>el.textContent==='/');
  slash.click();
  assert.equal(w.getDoc(),'a\n/b\n'); assert.equal(flags.at(-1),true);
  byId('undo').click(); assert.equal(flags.at(-1),false);
  byId('redo').click(); byId('save').click(); assert.equal(saves,1);
  const saved = w.getDoc(); slash.click(); w.markClean(saved); assert.equal(flags.at(-1),true);
  w.markClean(); assert.equal(flags.at(-1),false);
  const held = w.getDoc();
  byId('lock').click(); slash.click(); assert.equal(w.getDoc(),held);
  byId('lock').click(); w.setEditing(false); slash.click(); assert.equal(w.getDoc(),held);
  w.setEditing(true); byId('wrap').click(); byId('grow').click();
  assert.equal(byId('wrap').getAttribute('aria-pressed'),'false');
  assert.equal(d.documentElement.style.getPropertyValue('--size'),'16px');
  w.loadDoc('file.txt','ab ab\n'); byId('find').click();
  const panel = d.querySelector('.cm-search'); assert.match(panel.textContent,/全部替换/);
  for (const [name,val] of [['search','ab'],['replace','cd']]) {
    const field = panel.querySelector(`input[name=${name}]`);
    field.value=val; field.dispatchEvent(new w.Event('change',{bubbles:true}));
  }
  panel.querySelector('[name=replaceAll]').click();
  assert.equal(w.getDoc(),'cd cd\n');
  await new Promise(r=>setTimeout(r,40));
  assert.deepEqual(errors,[]);
});
