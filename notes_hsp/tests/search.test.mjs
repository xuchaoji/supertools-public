// node --test notes_hsp/tests/search.test.mjs；可选 NOTES_BENCH=1 执行 20 次文件读取基准。
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { stripTypeScriptTypes } from 'node:module';

function compile(file, imports, exports) {
  const source = readFileSync(new URL(`../src/main/ets/${file}.ets`, import.meta.url), 'utf8')
    .replace(/^import .*$/gm, '').replace(/export /g, '');
  return Function(...Object.keys(imports), stripTypeScriptTypes(source) + `\nreturn {${exports}}`)(...Object.values(imports));
}
const { literalPattern, findMatches, markdownOutline } = compile('model/MarkdownOutline', {}, 'literalPattern,findMatches,markdownOutline');
const { SearchService, matchSnippet } = compile('data/SearchService', { literalPattern }, 'SearchService,matchSnippet');
const note = (id, title = '', snippet = '') => ({ id, title, snippet });

function fakeScan() {
  const tasks = [];
  const { SearchService } = compile('data/SearchService', {
    literalPattern, setTimeout(fn, delay) { tasks.push({fn, delay}); return tasks.length; },
    clearTimeout() {} // 仍触发旧定时器，验证序号而非仅验证 clearTimeout。
  }, 'SearchService');
  return { service: new SearchService(), tasks, async run() { while (tasks.length) await tasks.shift().fn(); } };
}

test('字面量、大小写、Unicode 原始下标和空查询', () => {
  const key = '[a-z]+(?=.)$^*|\\{}';
  const text = `İ🍵${key} ${key.toUpperCase()}`;
  assert.deepEqual(findMatches(text, ` ${key} `), [3, 4 + key.length]);
  assert.deepEqual(findMatches('aaa', 'aa'), [0]);
  assert.deepEqual(findMatches('    ', '  '), []);
  assert.deepEqual(findMatches('头\r\n💡\r\n尾', '尾'), [7]);
});

test('代码块和正文尾部命中，标题即时返回，去重且排序与传入一致', async () => {
  const { service, tasks, run } = fakeScan();
  const code = `${'ab'.repeat(260)}\n\x60\x60\x60ts\nconst findMe = a + b;\n\x60\x60\x60`;
  const input = [note('a'), note('b', 'FindMe'), note('a'), note('c', '', 'FindMe'), note('d')];
  const calls = [], reads = [];
  service.search(input, ' findME ', id => {
    reads.push(id);
    return { a: code, b: '', c: 'find**Me', d: '长'.repeat(2048) + 'FINDME' }[id];
  }, (hits, done, failed) => calls.push({ hits, done, failed }));
  assert.equal(tasks[0].delay, 250);
  assert.equal(reads.length, 0);
  assert.deepEqual(calls[0].hits.map(h => h.id), ['b', 'c']);
  await run();
  const last = calls.at(-1);
  assert.deepEqual(reads, ['a', 'b', 'c', 'd']);
  assert.equal(last.done, true);
  assert.equal(last.failed, 0);
  assert.deepEqual(last.hits.map(h => [h.id, h.offset, h.titleMatch]), [['a', code.indexOf('findMe'), false], ['b', -1, true], ['d', 2048, false]]);
  assert.match(last.hits[0].snippet, /const findMe = a \+ b;/);
  assert.equal(input[0].snippet, '');
  assert.equal(calls[0].hits[0].offset, -1);
});

test('片段压缩换行，边界避开代理对，保留命中', () => {
  const text = `xx💡${'a'.repeat(35)}KEY\r\n${'b'.repeat(53)}🍵xx`;
  const snippet = matchSnippet(text, text.indexOf('KEY'), 3);
  assert.equal(snippet, `…💡${'a'.repeat(35)}KEY ${'b'.repeat(53)}🍵…`);
});

test('旧序号在防抖及分批中途失效，清空查询立即返回全部且不读正文', async () => {
  const { service, tasks, run } = fakeScan();
  const notes = Array.from({ length: 90 }, (_, i) => note(String(i)));
  let reads = 0;
  const results = [];
  function start(key) {
    return service.search(notes, key, () => { reads++; return key; }, (hits, done) => results.push([key, hits.length, done]));
  }
  const first = start('old');
  assert.ok(start('new') > first);
  tasks.shift().fn();
  assert.equal(reads, 0);
  tasks.shift().fn();
  assert.ok(reads > 0 && reads <= 6);
  const before = reads;
  start('');
  await run();
  assert.equal(reads, before);
  assert.deepEqual(results.at(-1), ['', 90, true]);
  assert.equal(results.filter(r => r[2]).length, 1);
});

test('取消、回调内发起新查询、单篇异常及不存在的正文', async () => {
  const { service, tasks, run } = fakeScan();
  const notes = [note('1'), note('2'), note('3')];
  service.search(notes, 'a', assert.fail, () => service.cancel());
  assert.equal(tasks.length, 0);
  let result;
  service.search(notes, 'first', () => {
    service.search(notes, 'second', id => {
      if (id === '1') throw new Error('read failed');
      return id === '2' ? null : 'SECOND';
    }, (hits, done, failed) => { if (done) result = [hits.map(h => h.id), failed]; });
    return 'first';
  }, (_hits, done) => assert.equal(done, false));
  await run();
  assert.deepEqual(result, [['3'], 2]);
});

test('大纲识别 ATX、Setext、重复标题，保留 CRLF 和 emoji 原文位置', () => {
  const text = ' # 🍵 A ###\r\nB\r\n===\r\nB\r\n---\r\n###### C#\r\n#bad\r\n####### bad\r\n    # code';
  const headings = markdownOutline(text);
  assert.deepEqual(headings.map(h => [h.title, h.level, h.line]), [['🍵 A', 1, 1], ['B', 1, 2], ['B', 2, 4], ['C#', 6, 6]]);
  for (const h of headings) assert.equal(text.slice(0, h.offset).split('\n').length, h.line);
});

test('大纲跳过长围栏、混合围栏和未闭合代码，正文检索仍可命中', () => {
  const text = ['````js', '```', '# false', '~~~', '````', '## yes', '~~~txt', '```', '## false', '~~~', '### yes', '```', '# false'].join('\n');
  assert.deepEqual(markdownOutline(text).map(h => h.line), [6, 11]);
  assert.equal(findMatches(text, 'false').length, 3);
});

test('1000 篇 × 2048 字节：按顺序扫描并找到全部代码命中', async t => {
  const bench = process.env.NOTES_BENCH === '1';
  const notes = Array.from({ length: 1000 }, (_, i) => note(String(i), i === 0 ? 'target' : '标题'));
  const docs = notes.map((_, i) => 'a'.repeat(2034) + (i % 10 === 0 ? '```\ntarget\n```' : '```\nabsent\n```'));
  assert.ok(docs.every(text => Buffer.byteLength(text) === 2048));
  let dir;
  if (bench) {
    mkdirSync('.tmp', {recursive: true});
    dir = mkdtempSync('.tmp/notes-search-');
    t.after(() => rmSync(dir, {recursive: true, force: true}));
    docs.forEach((text, i) => writeFileSync(join(dir, `${i}.md`), text));
  }
  const service = new SearchService();
  const timings = [[], [], []];
  for (let k = 0; k < (bench ? 20 : 1); k++) {
    const start = performance.now();
    let firstBody = false;
    const result = await new Promise(resolve => service.search(notes, 'target', id => dir ? readFile(join(dir, `${id}.md`), 'utf8') : Promise.resolve(docs[+id]), (hits, done, failed) => {
      const ms = performance.now() - start;
      if (!firstBody && hits[0]?.offset >= 0) { firstBody = true; timings[1].push(ms); }
      if (done) { timings[2].push(ms); resolve({hits,failed}); }
      else if (timings[0].length === k) timings[0].push(ms);
    }));
    assert.equal(result.failed, 0);
    assert.equal(result.hits.length, 100);
    assert.equal(result.hits.at(-1).id, '990');
  }
  const p95 = timings.map(values => values.sort((a,b) => a-b)[Math.ceil(values.length * .95)-1].toFixed(2));
  t.diagnostic(`${bench ? 'disk x20' : 'memory x1'} meta / first body / complete (incl. debounce) ms: ${p95.join(' / ')}`);
});
