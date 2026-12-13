// node --test notes_hsp/tests/markdown-editing.test.mjs (Node 22.13+)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';

const source = readFileSync(new URL('../src/main/ets/model/MarkdownEditing.ets', import.meta.url), 'utf8');
const js = stripTypeScriptTypes(source, { mode: 'transform' });
const { EditState, EditHistory, FormatAction: A, formatMarkdown: format, continueList, hasComposition } =
  await import(`data:text/javascript;base64,${Buffer.from(js).toString('base64')}`);
const state = (text, start = text.length, end = start) => new EditState(text, start, end);

test('IME 有候选串时阻止格式操作，提交或无预编辑串时恢复', () => {
  assert.equal(hasComposition('zhong'), true);
  assert.equal(hasComposition('中'), true);
  assert.equal(hasComposition(''), false);
  assert.equal(hasComposition(), false);
});

test('选区含中文、emoji、反向选择，行内格式可重复切换', () => {
  const original = state('我😀重点。', 5, 1);
  assert.deepEqual(format(original, A.Bold), state('我**😀重点**。', 3, 7));
  for (const action of [A.Bold, A.Italic, A.Code, A.Link]) {
    assert.deepEqual(format(format(original, action), action), original);
  }
});

test('空选区光标在标记内部，越界偏移被截断', () => {
  assert.deepEqual(format(state('abc', 99), A.Bold), state('abc****', 5));
  assert.deepEqual(format(state('abc', -4), A.Link), state('[](https://)abc', 1));
  assert.deepEqual(format(state(''), A.Block), state('```\n\n```', 4));
  assert.deepEqual(format(state(''), A.Table), state('| 列一 | 列二 |\n| --- | --- |\n|  |  |', 2, 4));
});

test('多行选区不波及下一行，保留缩进和换行符', () => {
  const s = state('  一\r\n二\r\n三', 2, 8);
  const tasks = format(s, A.Task);
  assert.deepEqual(tasks, state('  - [ ] 一\r\n- [ ] 二\r\n三', 8, 20));
  assert.deepEqual(format(tasks, A.Task), s);
  assert.equal(format(state('一\n二', 0, 3), A.Numbered).text, '1. 一\n2. 二');
  assert.equal(format(state('- [x] a\nb', 0, 9), A.Task).text, '- [x] a\n- [ ] b');
});

test('未选中时按光标追加，不改写已有标题、待办或列表', () => {
  for (const [action, mark] of [[A.Quote, '> '], [A.Heading, '## '], [A.Task, '- [ ] '], [A.Bullet, '- '], [A.Numbered, '1. ']]) {
    const text = '## 前言\r\n- [x] 已完成🍵';
    assert.deepEqual(format(state(text), action), state(text + '\r\n' + mark));
    assert.deepEqual(format(state(text + '\r\n'), action), state(text + '\r\n' + mark));
    assert.deepEqual(format(state('前\n标题', 3), action), state('前\n标\n' + mark + '题', 4 + mark.length));
    assert.deepEqual(format(state('已有内容', 0), action), state(mark + '已有内容', mark.length));
  }
});

test('连续点标题、粗体、待办、列表再撤销，原文逐步保留', () => {
  let s = state('第一行\n第二行');
  const h = new EditHistory();
  for (const action of [A.Heading, A.Bold, A.Task, A.Bullet]) {
    const next = format(s, action);
    assert.ok(next.text.startsWith(s.text.slice(0, s.start)));
    assert.ok(next.text.endsWith(s.text.slice(s.end)));
    h.record(s, next);
    s = next;
  }
  for (let i = 0; i < 4; i++) s = h.move(s, false);
  assert.deepEqual(s, state('第一行\n第二行'));
  assert.deepEqual(format(state('前后', 1), A.Bold), state('前****后', 3));
});

test('回车续行、空项退出，忽略围栏、粘贴、行中回车', () => {
  assert.deepEqual(continueList(state('  - [x] 一'), '  - [x] 一\n'), state('  - [x] 一\n  - [ ] '));
  assert.deepEqual(continueList(state('9. 😀'), '9. 😀\n'), state('9. 😀\n10. '));
  assert.deepEqual(continueList(state('- a\n- '), '- a\n- \n'), state('- a\n'));
  assert.equal(continueList(state('```\n- a'), '```\n- a\n'), null);
  assert.equal(continueList(state('- a'), '- a\nfoo'), null);
  assert.equal(continueList(state('- ab', 3), '- a\nb'), null);
});

test('连续输入合并，命令单独撤销，分支输入清空重做栈', () => {
  const h = new EditHistory();
  const first = state('');
  const text = state('ab');
  const bold = format(text, A.Bold);
  h.record(first, state('a'), 1);
  h.record(state('a'), text, 200);
  h.record(text, bold);
  assert.deepEqual(h.move(bold, false), text);
  assert.deepEqual(h.move(text, false), first);
  assert.equal(h.canUndo(), false);
  assert.deepEqual(h.move(first, true), text);
  assert.equal(h.canRedo(), true);
  h.record(text, state('abc'), 230);
  assert.equal(h.canRedo(), false);
});

test('历史限制，空栈操作无副作用', () => {
  const h = new EditHistory();
  for (let n = 0; n < 90; n++) h.record(state(String(n)), state(String(n + 1)));
  let count = 0;
  let s = state('90');
  while (h.canUndo()) { s = h.move(s, false); count++; }
  assert.equal(count, 60);
  assert.equal(h.move(s, false), null);
});
