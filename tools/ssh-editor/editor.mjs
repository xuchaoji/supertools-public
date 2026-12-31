import { Compartment, EditorState, Text } from '@codemirror/state';
import { EditorView, lineNumbers, highlightActiveLine, highlightActiveLineGutter, keymap } from '@codemirror/view';
import { history, historyKeymap, defaultKeymap, indentLess, indentMore, indentWithTab, undo, redo } from '@codemirror/commands';
import { closeBrackets, closeBracketsKeymap } from '@codemirror/autocomplete';
import { indentUnit, indentOnInput, bracketMatching, StreamLanguage } from '@codemirror/language';
import { search, searchKeymap, openSearchPanel, closeSearchPanel } from '@codemirror/search';
import { oneDark } from '@codemirror/theme-one-dark';
import { javascript } from '@codemirror/lang-javascript';
import { html } from '@codemirror/lang-html';
import { css } from '@codemirror/lang-css';
import { json } from '@codemirror/lang-json';
import { python } from '@codemirror/lang-python';
import { xml } from '@codemirror/lang-xml';
import { sql } from '@codemirror/lang-sql';
import { php } from '@codemirror/lang-php';
import { markdown } from '@codemirror/lang-markdown';
import { yaml } from '@codemirror/lang-yaml';
import { nginx } from '@codemirror/legacy-modes/mode/nginx';
import { shell } from '@codemirror/legacy-modes/mode/shell';
import { dockerFile } from '@codemirror/legacy-modes/mode/dockerfile';
import { toml } from '@codemirror/legacy-modes/mode/toml';
import { properties } from '@codemirror/legacy-modes/mode/properties';
import { c, cpp, java } from '@codemirror/legacy-modes/mode/clike';
import { rust } from '@codemirror/legacy-modes/mode/rust';
import { go } from '@codemirror/legacy-modes/mode/go';
import { lua } from '@codemirror/legacy-modes/mode/lua';

const simple = mode => () => StreamLanguage.define(mode);
const languages = [
  [/\.jsx?$/,'JavaScript', () => javascript({jsx:true})],
  [/\.[mc]js$/,'JavaScript', javascript],
  [/\.(?:[mc]?ts|tsx)$/,'TypeScript', path => javascript({typescript:true, jsx:path.endsWith('.tsx')})],
  [/\.html?$/,'HTML', html], [/\.css$/,'CSS', css], [/\.jsonl?$/,'JSON', json],
  [/\.pyw?$/,'Python', python], [/\.(xml|svg)$/,'XML', xml], [/\.sql$/,'SQL', sql],
  [/\.php$/,'PHP', php], [/\.(md|markdown)$/,'Markdown', markdown], [/\.ya?ml$/,'YAML', yaml],
  [/(^|\/)dockerfile(\.|$)/,'Dockerfile',simple(dockerFile)],
  [/(^|\/)nginx\.conf$|\/nginx\/.*(\.conf$|sites-(available|enabled)\/[^/]+$)/,'Nginx',simple(nginx)],
  [/\.(sh|bash|zsh|bashrc|zshrc|profile|bash_profile)$/,'Shell',simple(shell)],
  [/\.toml$/,'TOML',simple(toml)], [/\.(ini|conf|properties|service|timer|socket|cfg|env(\..*)?)$/,'配置',simple(properties)],
  [/\.c$/,'C',simple(c)], [/\.(h|cpp|cc|hpp)$/,'C++',simple(cpp)], [/\.java$/,'Java',simple(java)],
  [/\.rs$/,'Rust',simple(rust)], [/\.go$/,'Go',simple(go)], [/\.lua$/,'Lua',simple(lua)]
];
const phrases = {Find:'查找',Replace:'替换为',next:'下一个',previous:'上一个',all:'全选',close:'关闭',
  'match case':'区分大小写', regexp:'正则', 'by word':'全词', replace:'替换', 'replace all':'全部替换',
  'Go to line':'跳转到行号', go:'前往', 'current match':'当前匹配', 'on line':'行号'};
const $ = id => document.getElementById(id);
const access = new Compartment(), wrap = new Compartment();
let view, baseline, dirty = false, writable = false, locked = false, wrapping = true, font = 15;
const canEdit = () => writable && !locked;
const accessRules = () => [EditorState.readOnly.of(!canEdit()), EditorView.editable.of(canEdit()),
  EditorState.changeFilter.of(() => canEdit())];
function save() {
  if (canEdit() && dirty) window.editBridge?.save();
  return true;
}
function showChange(force = false) {
  const changed = !view.state.doc.eq(baseline);
  if (force || dirty !== changed) {
    dirty = changed;
    $('save').disabled = !dirty || !canEdit();
    window.editBridge?.dirty(dirty);
  }
}
function position() {
  const state = view.state, cursor = state.selection.main.head, line = state.doc.lineAt(cursor);
  $('position').textContent = `行 ${line.number} / ${state.doc.lines} · 列 ${cursor - line.from + 1}`;
}
function showAccess() {
  $('lock').disabled = !writable;
  $('lock').setAttribute('aria-pressed', String(!canEdit()));
  $('keys').hidden = !canEdit();
  for (const button of document.querySelectorAll('[data-write]')) button.disabled = !canEdit();
  $('save').disabled = !dirty || !canEdit();
  $('mode').textContent = canEdit() ? '' : '只读';
}
function refreshAccess() {
  closeSearchPanel(view);
  view.dispatch({effects:access.reconfigure(accessRules())});
  showAccess();
}
function loadDoc(path, text) {
  if (typeof text !== 'string' || typeof path !== 'string') throw new TypeError('需要文件路径与文本');
  path = path.toLowerCase();
  // Skip parsing large documents, but keep the full text and the virtualized viewport.
  const syntax = text.length <= 524288 && languages.find(([pattern]) => pattern.test(path));
  $('syntax').textContent = syntax ? syntax[1] : '纯文本';
  $('goto').hidden = true;
  locked = false;
  writable = true;
  const state = EditorState.create({doc:text, extensions:[
    oneDark, syntax ? (syntax[1] === 'TypeScript' ? syntax[2](path) : syntax[2]()) : [],
    lineNumbers(), highlightActiveLineGutter(), highlightActiveLine(), history(),
    indentOnInput(), indentUnit.of(syntax?.[1] === 'Python' ? '    ' : '  '), bracketMatching(), closeBrackets(),
    access.of(accessRules()), wrap.of(wrapping ? EditorView.lineWrapping : []),
    EditorState.phrases.of(phrases), search({top:true}),
    EditorView.contentAttributes.of({spellcheck:'false', autocapitalize:'off', autocorrect:'off', 'aria-label':'远程文件内容'}),
    keymap.of([{key:'Mod-s', run:save, preventDefault:true}, indentWithTab,
      ...closeBracketsKeymap, ...searchKeymap, ...historyKeymap, ...defaultKeymap]),
    EditorView.updateListener.of(update => {
      if (update.docChanged) showChange();
      if (update.selectionSet || update.docChanged) position();
    })
  ]});
  baseline = state.doc;
  if (view) view.setState(state);
  else view = new EditorView({state, parent:$('editor')});
  view.scrollDOM.scrollTop = view.scrollDOM.scrollLeft = 0;
  showAccess(); position(); showChange(true);
  return true;
}
window.loadDoc = loadDoc;
window.getDoc = () => view.state.doc.toString();
window.markClean = saved => {
  baseline = typeof saved === 'string' ? Text.of(saved.split('\n')) : view.state.doc;
  showChange(true);
};
window.setEditing = enabled => {
  writable = enabled === true;
  refreshAccess();
};
const click = (id, fn) => $(id).addEventListener('click',fn);
click('find', () => { $('goto').hidden = true; openSearchPanel(view); });
click('save',save);
click('lock', () => { locked = !locked; refreshAccess(); });
click('wrap', () => {
  wrapping = !wrapping;
  $('wrap').setAttribute('aria-pressed', String(wrapping));
  view.dispatch({effects:wrap.reconfigure(wrapping ? EditorView.lineWrapping : [])});
});
for (const [id,d] of [['shrink',-1],['grow',1]]) click(id, () => {
  font = Math.max(10, Math.min(28, font+d));
  document.documentElement.style.setProperty('--size', `${font}px`);
  view.requestMeasure();
});
click('jump', () => {
  closeSearchPanel(view);
  $('goto').hidden = false;
  $('line').value = '';
  $('line').placeholder = `行号 1 – ${view.state.doc.lines}`;
  $('line').focus();
});
const cancel = () => { $('goto').hidden = true; view.focus(); };
click('cancel', cancel);
function jump() {
  const n = Number($('line').value);
  if (!Number.isSafeInteger(n) || n < 1 || n > view.state.doc.lines) return $('line').select();
  cancel();
  view.dispatch({selection:{anchor:view.state.doc.line(n).from},scrollIntoView:true});
}
click('go',jump);
$('line').onkeydown = e => { if (e.key === 'Enter') jump(); else if (e.key === 'Escape') cancel(); };
for (const [id,command] of [['undo',undo],['redo',redo],['indent',indentMore],['outdent',indentLess],['tab',indentWithTab.run]]) {
  click(id, () => { if (canEdit()) { command(view); view.focus(); } });
}
for (const value of ['/', '-', '_', ':', ';', '"', "'", '=', '$', '#', '|', '\\', '`', '{}', '[]', '()', '<>', '@', '&', '*', '+']) {
  const button = document.createElement('button');
  button.textContent = value;
  button.onclick = () => {
    if (!canEdit()) return;
    const {from,to} = view.state.selection.main;
    const insert = value.length === 2 ? value[0] + view.state.sliceDoc(from,to) + value[1] : value;
    view.dispatch({changes:{from,to,insert},selection:{anchor:from+insert.length-(value.length===2 ? 1 : 0)},
      userEvent:'input.type',scrollIntoView:true});
    view.focus();
  };
  $('keys').append(button);
}
for (const nav of document.querySelectorAll('nav')) nav.onmousedown = event => event.preventDefault();
// Never import dropped files, navigate to URLs or interpret a document as markup.
for (const event of ['dragover','drop']) document.addEventListener(event, e => {
  e.preventDefault(); e.stopPropagation();
}, true);
loadDoc('', '');
window.setEditing(false);
