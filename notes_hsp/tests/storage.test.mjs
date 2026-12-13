// Node 24: node --test notes_hsp/tests/storage.test.mjs
// Run the actual ArkTS logic with a deterministic sandbox, including process-stop snapshots.
import test from 'node:test';
import assert from 'node:assert/strict';
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';

const source = ['model/Note', 'model/NoteManagement', 'data/NotesTransaction', 'data/NotesRepository', 'api/NotesSdk'].map(name =>
  readFileSync(new URL(`../src/main/ets/${name}.ets`, import.meta.url), 'utf8')
    .replace(/^import .*;$/gm, '').replace(/^export /gm, '')).join('\n');
const load = new Function('fs', 'buffer', stripTypeScriptTypes(source) + '\nreturn { NotesRepository, NotesSdk };');
const root = '/sandbox/markdown_notes/';
function boot(snapshot = new Map()) {
  const files = new Map(snapshot);
  const history = [];
  const change = (path, data) => {
    if (data === null) files.delete(path);
    else files.set(path, data);
    history.push(new Map(files));
  };
  const fs = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync: path => files.has(path) || path + '/' === root,
    listFileSync: () => [...files.keys()].map(path => path.slice(root.length)),
    statSync: () => ({ mtime: 100 }),
    openSync(path) { change(path, ''); return { fd: path }; },
    writeSync(path, value) { change(path, value); return Buffer.byteLength(value); },
    closeSync() {}, fsyncSync() {},
    readTextSync(path) { assert(files.has(path), `missing: ${path}`); return files.get(path); },
    unlinkSync(path) { assert(files.has(path)); change(path, null); },
    renameSync(path, dest) {
      const text = this.readTextSync(path);
      files.delete(path);
      change(dest, text);
    }
  };
  const { NotesRepository, NotesSdk } = load(fs, Buffer);
  const repo = NotesRepository.getInstance();
  repo.init({ filesDir: '/sandbox' });
  history.length = 0;
  return { repo, sdk: NotesSdk, files, fs, history };
}

test('automatic titles track content, manual mode survives rebuild, no-op does not write', () => {
  const { repo, files, history } = boot();
  const note = repo.createDraft();
  note.content = '# 示例🌙';
  const saved = repo.save(note);
  assert.equal(saved.title, '示例🌙');
  assert.equal(note.title, '');
  assert.equal(repo.load(note.id).autoTitle, true);
  history.length = 0;
  assert.equal(repo.save(note).updatedAt, saved.updatedAt);
  assert.equal(history.length, 0);
  note.content = '# 新标题';
  assert.equal(repo.save(note).title, '新标题');
  note.title = '手写';
  note.content = '';
  repo.save(note);
  files.set(root + 'index.json', '{');
  const loaded = boot(files).repo.load(note.id);
  assert.equal(loaded.title, '手写');
  assert.equal(loaded.autoTitle, false);
  assert.equal(loaded.content, '');
  assert.throws(() => repo.save({ ...note, id: '../escape' }));
});

test('legacy seed keywords do not overwrite edits; repair orphans and stale entries', () => {
  const entry = { id: 'a', title: '欢迎使用 Markdown 笔记', createdAt: 1, updatedAt: 2, chars: 3, snippet: 'abc' };
  const text = 'lv-markdown-in\n请保留我的修改';
  const { repo, files } = boot(new Map([
    [root + 'index.json', JSON.stringify([entry, { ...entry, id: 'missing' }])],
    [root + 'a.md', text], [root + 'b.md', '# 孤立正文']
  ]));
  assert.equal(repo.load('a').content, text);
  assert.equal(repo.load('a').autoTitle, false);
  assert.equal(repo.load('b').title, '孤立正文');
  assert.equal(repo.list().length, 2);
  files.delete(root + 'index.json');
  assert.equal(boot(files).repo.load('a').title, entry.title);
  repo.delete('a'); repo.delete('b');
  assert.equal(boot(files).repo.list().length, 0);
});

for (const operation of ['new', 'update', 'delete']) {
  test(`restart after each filesystem mutation: ${operation}`, () => {
    const { repo, history } = boot();
    const note = repo.createDraft();
    note.content = '旧正文'; note.title = '手动';
    if (operation !== 'new') repo.save(note);
    history.length = 0;
    note.content = '# 新正文'; note.title = '';
    if (operation === 'delete') repo.delete(note.id);
    else repo.save(note);
    assert(history.length > 10);
    let committed = false;
    for (const snapshot of history) {
      if (snapshot.has(root + '.notes-done')) committed = true;
      const restarted = boot(snapshot);
      const result = restarted.repo.load(note.id);
      if ((committed && operation === 'delete') || (!committed && operation === 'new')) {
        assert.equal(result, null);
      } else {
        assert.equal(result.content, committed ? '# 新正文' : '旧正文');
        assert.equal(result.title, committed ? '新正文' : '手动');
        assert.equal(result.autoTitle, committed);
      }
      const ids = JSON.parse(restarted.files.get(root + 'index.json')).map(x => x.id);
      assert.equal(ids.includes(note.id), result !== null);
      assert.equal([...restarted.files.keys()].some(x => x.startsWith(root + '.notes-')), false);
    }
    assert(committed);
  });
}

test('short write and failed delete throw, rollback memory and disk, allow retry', () => {
  const { repo, files, fs } = boot();
  const [first] = repo.list();
  const note = repo.load(first.id);
  const before = new Map(files);
  const write = fs.writeSync;
  fs.writeSync = () => 1;
  assert.throws(() => repo.save({ ...note, content: '新内容' }), /Short write/);
  fs.writeSync = write;
  assert.deepEqual(files, before);
  const rename = fs.renameSync;
  fs.renameSync = function(path, dest) {
    if (path.endsWith('.tmp') && dest.endsWith('index.json')) throw Error('disk full');
    rename.call(this, path, dest);
  };
  assert.throws(() => repo.delete(first.id), /disk full/);
  assert.deepEqual(repo.load(first.id), note);
  assert.deepEqual(files, before);
  fs.renameSync = rename;
  repo.delete(first.id);
  assert.throws(() => repo.delete(first.id));
  assert.equal(boot(files).repo.list().length, 0);
});

function legacy() {
  const items = [
    {id: 'b', title: 'Alpha', updatedAt: 40, createdAt: 10},
    {id: 'a', title: 'Zeta', updatedAt: 40, createdAt: 20},
    {id: 'c', title: 'Beta', updatedAt: 30, createdAt: 30}
  ].map(item => ({...item, chars: 3, snippet: 'xyz'}));
  return boot(new Map([[root + 'index.json', JSON.stringify(items)],
    ...items.map(item => [root + item.id + '.md', 'xyz'])]));
}

test('M2: legacy defaults, pinned groups, stable ordering, tag intersection and copy isolation', () => {
  const {sdk, files, history} = legacy();
  const ids = (...args) => sdk.list(...args).map(x => x.id).join('');
  assert.equal(ids(), 'abc');
  assert.equal(ids('created'), 'cab');
  assert.equal(ids('title'), 'bca');
  assert.equal(sdk.load('a').pinnedAt, 0);
  assert.deepEqual(sdk.load('a').tags, []);
  assert.equal(sdk.load('a').deletedAt, 0);
  const pin = sdk.setPinned('c', true);
  assert.ok(pin.pinnedAt > 0);
  assert.equal(ids(), 'cab');
  sdk.setPinned('b', true);
  assert.equal(ids('title'), 'bca');
  assert.equal(ids('created'), 'cba');
  assert.equal(ids(), 'bca');
  sdk.setTags('a', ['Dev']);
  const tagged = sdk.setTags('c', [' 工作 ', 'Dev', ' dev', ' ', '工作']);
  assert.deepEqual(tagged.tags, ['工作', 'Dev']);
  assert.equal(ids('updated', 'DEV', true), 'c');
  assert.equal(ids('updated', 'dev'), 'ca');
  assert.equal(ids('updated', 'ev'), '');
  assert.equal(sdk.listTags().length, 2);
  tagged.tags.push('external');
  sdk.list()[1].tags.splice(0);
  sdk.load('c').tags.push('external');
  assert.deepEqual(sdk.load('c').tags, ['工作', 'Dev']);
  assert.equal(sdk.load('c').updatedAt, 30);
  history.length = 0;
  sdk.setPinned('c', true);
  sdk.setTags('c', ['工作','Dev']);
  assert.equal(history.length, 0);
  const draft = sdk.createDraft();
  Object.assign(draft, { id:'c', title:'标题', content:'正文' });
  sdk.save(draft);
  files.delete(root + 'index.json');
  const rebooted = boot(files).sdk;
  assert.deepEqual(rebooted.load('c').tags, ['工作', 'Dev']);
  assert.equal(rebooted.load('c').pinnedAt, pin.pinnedAt);
  assert.equal(rebooted.setPinned('c',false).pinnedAt, 0);
});

test('M2: trash, index loss, restore and permanent deletion remain disjoint', () => {
  const { sdk, files } = legacy();
  const stale = sdk.load('a');
  sdk.setPinned('a', true);
  sdk.setTags('a', ['私有']);
  assert.throws(() => sdk.purge('a'));
  assert.throws(() => sdk.restore('a'));
  const item = sdk.trash('a');
  assert.ok(item.deletedAt > 0);
  assert.equal(sdk.load('a'), null);
  assert.deepEqual(sdk.listTags(), []);
  assert.throws(() => sdk.save(stale));
  assert.throws(() => sdk.setPinned('a', false));
  assert.equal(files.has(root + 'a.md'), false);
  files.delete(root + 'index.json');
  const re = boot(files);
  assert.deepEqual(re.sdk.listTrash().map(x => ({...x})), [{...item}]);
  assert.equal(re.sdk.loadTrash('a').content, 'xyz');
  assert.equal(re.sdk.restore('a').deletedAt, 0);
  assert.equal(re.sdk.loadTrash('a'), null);
  assert.equal(re.sdk.load('a').updatedAt, 40);
  assert.equal(re.sdk.load('a').pinnedAt, item.pinnedAt);
  assert.deepEqual(re.sdk.load('a').tags, ['私有']);
  re.sdk.trash('a');
  re.files.delete(root + 'a.trash.json');
  const last = boot(re.files);
  assert.equal(last.sdk.load('a'), null);
  assert.equal(last.sdk.loadTrash('a').content, 'xyz');
  last.sdk.purge('a');
  assert.equal(last.files.has(root + 'a.trash'),false);
  assert.deepEqual(boot(last.files).sdk.listTrash(), []);
  assert.throws(() => last.sdk.purge('a'));
});

for (const method of ['setTags', 'trash', 'restore', 'purge']) {
  test(`M2: interrupted ${method} commits retain either complete old or complete new version`, () => {
    const {sdk, history} = legacy();
    if (method === 'restore' || method === 'purge') sdk.trash('a');
    const getState = api => [api.load('a'), api.loadTrash('a')].map(x => x ? {...x} : null);
    const before = getState(sdk);
    history.length = 0;
    sdk[method]('a', ['标签']);
    const after = getState(sdk);
    let committed = false;
    for (const state of history) {
      if (state.has(root + '.notes-done')) committed = true;
      const restarted = boot(state);
      assert.deepEqual(getState(restarted.sdk), committed ? after : before);
    }
    assert.ok(committed);
  });
}

test('M2: compatibility with M1 interrupted three-target journal', () => {
  const { files } = legacy();
  files.set(root + '.notes-pending', JSON.stringify({id:'a',existed:[true,true,true]}));
  files.set(root + '.notes-0.bak', files.get(root + 'a.md'));
  files.set(root + 'a.md', 'replacement');
  const {sdk} = boot(files);
  assert.equal(sdk.load('a').content, 'xyz');
});

test('batch import: reject duplicates and preserve active and trashed content atomically', () => {
  const { sdk, history } = legacy();
  const one = Object.assign(sdk.createDraft(), {id:'z', title:'Z', autoTitle:false, tags:['tag'], pinnedAt:100, content:'🌙'});
  const two = Object.assign(sdk.createDraft(), {id:'y', title:'Y', autoTitle:true, content:'# Y', deletedAt:99});
  assert.throws(() => sdk.insertBatch([one, one]));
  assert.throws(() => sdk.insertBatch([one, sdk.load('b')]));
  assert.equal(history.length, 0);
  sdk.insertBatch([one,two]);
  let committed = false;
  for (const state of history) {
    if (state.has(root + '.notes-done')) committed = true;
    const {sdk: re} = boot(state);
    assert.equal(re.list().length, committed ? 4 : 3);
    assert.equal(re.listTrash().length, committed ? 1 : 0);
    if (committed) {
      assert.deepEqual({...re.load('z')}, {...one});
      assert.deepEqual({...re.loadTrash('y')}, {...two});
    }
  }
  assert.ok(committed);
});
