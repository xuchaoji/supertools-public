import test from 'node:test';
import assert from 'node:assert/strict';
import { stripTypeScriptTypes } from 'node:module';
import { readFileSync } from 'node:fs';
import { createHash } from 'node:crypto';

// 运行实际项目逻辑；只替换文件选择器、文件描述符、系统摘要接口与 SDK 边界。
const src = ['model/Note', 'model/TransferCore', 'api/NoteTransferService'].map(name =>
  readFileSync(new URL(`../src/main/ets/${name}.ets`, import.meta.url), 'utf8')
    .replace(/^import .*;$/gm, '').replace(/^export /gm, '')).join('\n');
const load = Function('buffer', 'util', 'cryptoFramework', 'fs', 'NotesSdk', 'fileUri', 'picker',
  stripTypeScriptTypes(src) + '\nreturn {Note,NoteTransferService,runTransfer,documentNote,packLibrary,unpackLibrary,codec};');
const digest = text => createHash('sha256').update(text).digest('hex');
function fixture() {
  const records = [], files = new Map(), closed = [], reports = [];
  const pickerState = { selected: [], saved: [], answer: 1 };
  let seq = 0;
  const sdk = {
    init() {}, createDraft: () => ({ id: `gen_${++seq}` }),
    list: () => records.filter(x => !x.deletedAt), listTrash: () => records.filter(x => x.deletedAt),
    load: id => records.find(x => !x.deletedAt && x.id === id),
    loadTrash: id => records.find(x => x.deletedAt && x.id === id),
    insertBatch: notes => { records.push(...notes); }
  };
  const fs = {
    OpenMode: { READ_ONLY: 1, WRITE_ONLY: 2, TRUNC: 4 },
    open(name, mode) {
      if (mode === 6) files.set(name, Buffer.alloc(0));
      if (!files.has(name)) throw Error('文件不存在');
      return { fd: { name, pos: 0 } };
    },
    stat: fd => ({ size: files.get(fd.name).length }),
    read(fd, dest) {
      const part = files.get(fd.name).subarray(fd.pos, fd.pos + Math.min(5, dest.byteLength));
      new Uint8Array(dest).set(part); fd.pos += part.length; return part.length;
    },
    write(fd, bytes) {
      const part = Buffer.from(bytes).subarray(0, 17);
      files.set(fd.name, Buffer.concat([files.get(fd.name), part])); return part.length;
    },
    fsync() {}, close(fd) { closed.push(fd.name); }
  };
  const ui = { getHostContext() {}, getPromptAction() { return { showDialog: args => {
    reports.push(args); return {index: pickerState.answer};
  }}; } };
  const code = load(Buffer, { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } } }, {
    createMd(alg) {
      assert.equal(alg, 'SHA256'); const h = createHash('sha256');
      return { updateSync(blob) { h.update(blob.data); }, digestSync: () => ({ data: h.digest() }) };
    }
  }, fs, sdk, { FileUri: class { constructor(uri) { this.name = uri.split('/').at(-1); } } }, {
    DocumentSaveOptions: class {}, DocumentSelectOptions: class {},
    DocumentViewPicker: class { select() { return pickerState.selected; } save() { return pickerState.saved; } }
  });
  return { ...code, records, files, closed, pickerState, reports, ui, sdk, service: code.NoteTransferService };
}

function sample(f) {
  f.records.push(Object.assign(new f.Note(), { id: 'a', title: '日志', autoTitle: true, tags: ['项目', 'Travel'],
    content: '\uFEFF# 日志\r\n🍵\n\n', createdAt: 2, updatedAt: 4, pinnedAt: 5 }),
    Object.assign(new f.Note(), { id: 'b', title: '回收', deletedAt: 8, tags: ['家庭'] }));
}

test('整库备份保留 UTF-8、BOM、空文、时间戳、标签、置顶、标题模式及回收站', () => {
  const f = fixture(); sample(f);
  const raw = f.service.backup(), pkg = JSON.parse(raw);
  assert.equal(pkg.checksum, digest(JSON.stringify(pkg.manifest)));
  assert.equal(pkg.manifest.entries[1].sha256, digest(''));
  assert.equal(pkg.manifest.entries[0].size, Buffer.byteLength(f.records[0].content));
  assert.deepEqual(f.unpackLibrary(raw, f.codec), f.records);
  const old = f.records.splice(0);
  const plan = f.service.previewRestore(raw);
  assert.equal(plan.trashCount, 1); assert.equal(plan.conflicts.length, 0);
  assert.equal(f.records.length, 0);
  f.service.commit(plan);
  assert.deepEqual(f.records.map((n, i) => ({ ...n, id: old[i].id })), old.map(n => ({...n})));
});

test('版本、正文、清单、重复 ID、非法标签、路径、类型和数量损坏全部在提交前拒绝', () => {
  const f = fixture(); sample(f); const raw = f.service.backup();
  const changes = [p => p.bodies.pop(), p => p.bodies[0] += '!', p => p.manifest.format = 'v2',
    p => p.manifest.entries[0].id = '../x', p => p.manifest.entries[0].id = 'b',
    p => p.manifest.entries[0].tags = ['A','a'], p => p.manifest.entries[0].updatedAt = -1,
    p => p.manifest.entries[0].autoTitle = 1, p => p.manifest.entries[0].size = 100,
    p => p.manifest.count = 99, p => p.manifest.entries[0].title = '\ud800'];
  for (const change of changes) {
    const pkg = JSON.parse(raw); change(pkg); pkg.checksum = digest(JSON.stringify(pkg.manifest));
    assert.throws(() => f.service.previewRestore(JSON.stringify(pkg)));
  }
  assert.throws(() => f.service.previewRestore(raw.replace('Travel', 'Other')));
  assert.throws(() => f.service.previewRestore('{')); assert.equal(f.service.backup().includes('Travel'), true);
  assert.equal(f.records.length, 2);
});

test('同名与同 ID 冲突预览不写库，确认后分配新 ID，保留旧笔记', () => {
  const f = fixture(); sample(f); const raw = f.service.backup();
  f.records[0].title = '另一个标题';
  const original = JSON.stringify(f.records);
  const plan = f.service.previewRestore(raw);
  assert.equal(plan.conflicts.length, 2); assert.equal(plan.notes[1].title, '回收（副本）');
  assert.equal(JSON.stringify(f.records), original); f.service.commit(plan);
  assert.equal(new Set(f.records.map(x => x.id)).size, 4);
  assert.equal(JSON.stringify(f.records.slice(0, 2)), original);
});

test('单篇/批量导入支持大小写后缀、同名和空文件；读取短包按原文复原', async () => {
  const f = fixture(), text = '\ufeff# 中文🍵  \r\n\n\n';
  f.files.set('dir/上海.MD', Buffer.from(text)); f.files.set('上海.txt', Buffer.alloc(0));
  const plan = await f.service.previewImport([...f.files.keys()]);
  assert.equal(plan.notes[0].content, text); assert.equal(plan.notes[1].content, '');
  assert.equal(plan.notes[1].title, '上海（副本）');
  assert.equal(f.records.length, 0); f.service.commit(plan);
  const single = await f.service.previewImport(['上海.txt']);
  assert.equal(single.notes[0].title, '上海（副本 2）');
  assert.equal(f.closed.length, 3);
});

test('坏编码、无效扩展名、超限文件整批报错，逐项列出，所有句柄关闭', async () => {
  const f = fixture(); sample(f);
  f.files.set('ok.md', Buffer.from('ok')); f.files.set('bad.txt', Buffer.from([0xc3, 0x28]));
  f.files.set('huge.md', Buffer.alloc(4 * 1024 * 1024 + 1)); f.files.set('x.html', Buffer.alloc(0));
  await assert.rejects(f.service.previewImport([...f.files.keys()]), /3 个文件[\s\S]*bad.txt[\s\S]*huge.md[\s\S]*x.html/);
  assert.equal(f.closed.length, 4); assert.equal(f.records.length, 2);
  await assert.rejects(f.service.previewImport(Array(101).fill('ok.md')));
});

test('选择器取消、冲突取消、备份短写、确认合并、损坏恢复报告', async () => {
  const f = fixture(); sample(f);
  assert.equal(await f.runTransfer(f.ui, 'import'), '');
  f.pickerState.saved = ['lib.json'];
  assert.match(await f.runTransfer(f.ui, 'backup'), /备份 2/);
  f.pickerState.selected = ['lib.json']; f.pickerState.answer = 0;
  assert.equal(await f.runTransfer(f.ui, 'restore'), '');
  assert.match(f.reports.at(-1).message, /冲突 2/); assert.equal(f.records.length, 2);
  f.pickerState.answer = 1; assert.match(await f.runTransfer(f.ui, 'restore'), /恢复 2/);
  f.files.set('lib.json', Buffer.from('bad'));
  assert.equal(await f.runTransfer(f.ui, 'restore'), '');
  assert.match(f.reports.at(-1).title, /未修改/); assert.equal(f.records.length, 4);
});

test('空库恢复时保留原有同名标题和自动标题模式', () => {
  const f = fixture(); sample(f);
  f.records[1].title = f.records[0].title;
  const backup = f.service.backup();
  f.records.length = 0;
  const preview = f.service.previewRestore(backup);
  assert.equal(preview.conflicts.length, 0);
  assert.deepEqual(preview.notes.map(n => n.title), ['日志', '日志']);
  assert.deepEqual(preview.notes.map(n => n.autoTitle), [true, false]);
});
