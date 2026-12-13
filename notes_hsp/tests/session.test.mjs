import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

// 在 Node 24 上执行实际模型和导出代码，替换 ArkUI 装饰器和系统文件选择器。
function load(path, args, names) {
  const source = readFileSync(new URL('../src/main/ets/' + path + '.ets', import.meta.url), 'utf8')
    .replace(/^import .*$/gm, '').replace(/@ObservedV2|@Trace |export /g, '');
  return Function(...Object.keys(args), stripTypeScriptTypes(source) + `\nreturn {${names}}`)(...Object.values(args));
}
const { Note, deriveTitle } = load('model/Note', {}, 'Note,deriveTitle');
let tasks = [];
const { EditorSession } = load('model/EditorSession', {
  Note, setTimeout(fn) { tasks.push(fn); return tasks.length; }, clearTimeout() {}
}, 'EditorSession');

test('只读、空白草稿、还原原文均不提交', () => {
  const note = Object.assign(new Note(), { id: 'a', title: '自动', autoTitle: true, content: '# 自动', updatedAt: 5 });
  const s = new EditorSession(note, false);
  assert.equal(s.title, '');
  const fail = () => assert.fail('unexpected write');
  assert.equal(s.flush(fail), true);
  s.change('', '改过', fail);
  s.change('', note.content, fail);
  assert.equal(s.flush(fail), true);
  assert.equal(s.savedAt, 5);
  const draft = new EditorSession(new Note(), true);
  draft.change(' ', '\n', fail);
  assert.equal(draft.flush(fail), true);
  tasks.splice(0).forEach(run => run());
});

test('写入失败保留原文，重试可成功，旧回调不再提交', () => {
  const s = new EditorSession(Object.assign(new Note(), {id: 'a'}), true);
  s.change('标题', '旧内容', assert.fail);
  s.change('标题', '新内容', assert.fail);
  assert.equal(s.flush(() => { throw Error('full'); }), false);
  assert.ok(s.failed && s.dirty && s.isNew);
  assert.equal(s.flush(n => {
    assert.equal(n.content, '新内容');
    assert.equal(n.id, 'a');
    return Object.assign(n, {updatedAt: 9});
  }), true);
  assert.ok(!s.failed && !s.dirty && !s.isNew);
  assert.equal(s.savedAt, 9);
  tasks.splice(0).forEach(run => run());
});

test('连续输入只触发末次保存，删除后旧任务不复活', () => {
  const s = new EditorSession(new Note(), true);
  let hits = 0;
  s.change('', '一', assert.fail);
  s.change('', '二', () => hits++);
  tasks.splice(0).forEach(run => run());
  assert.equal(hits, 1);
  s.change('', '三', assert.fail);
  s.cancel();
  tasks.splice(0).forEach(run => run());
});

test('导出原文：取消、文件名、UTF-8 短写续传与异常关闭', async () => {
  let paths = [], closed = 0, out = [], fail = false;
  const fs = { OpenMode: {}, open: () => ({fd: 4}), close: () => closed++, write(fd, bytes) {
    if (fail) return 0;
    const chunk = new Uint8Array(bytes).slice(0, 3);
    out.push(...chunk); return chunk.length;
  }};
  const picker = { DocumentSaveOptions: class {}, DocumentViewPicker: class { save() { return paths; } } };
  const util = { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } } };
  const { exportName, exportMarkdown } = load('data/NoteExport', { fs, picker, util, deriveTitle }, 'exportName,exportMarkdown');
  assert.equal(exportName('a/b.md', ''), 'a_b.md');
  assert.equal(exportName('', '# 记事'), '记事.md');
  assert.equal(await exportMarkdown({}, '', ''), false);
  assert.equal(closed, 0);
  paths = ['file'];
  const text = '# 记事🍵\r\n**原文**\n';
  assert.equal(await exportMarkdown({}, '例', text), true);
  assert.equal(Buffer.from(out).toString(), text);
  fail = true;
  await assert.rejects(exportMarkdown({}, '', text));
  assert.equal(closed, 2);
});
