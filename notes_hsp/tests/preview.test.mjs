import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { stripTypeScriptTypes } from 'node:module';
const file = new URL('../src/main/ets/model/PreviewPages.ets', import.meta.url);
const { previewPages } = await import('data:text/javascript,' + encodeURIComponent(stripTypeScriptTypes(readFileSync(file,'utf8'))));

test('长文按段切分，原文与换行逐字还原', () => {
  for (const text of ['', '🍵', '# 标题\r\n\r\n正文🍵\r\n\r\n'.repeat(5000)]) {
    const pages = previewPages(text);
    assert.equal(pages.map(p => text.slice(p.start, p.end)).join(''), text);
    assert.ok(pages.every(p => !p.plain));
    if (text.length > 16000) assert.ok(pages.length > 1);
  }
});

test('超大围栏、公式和单段显示完整原文，后续段仍可渲染', () => {
  for (const mark of ['```', '~~~', '$$']) {
    const block = mark + '\n# 不切分\n\n' + 'a'.repeat(1000) + '\n' + mark + '\n';
    const text = '开头\n\n' + block + '# 尾部\n';
    const pages = previewPages(text, 100);
    assert.equal(pages.length, 3);
    assert.equal(text.slice(pages[1].start, pages[1].end), block);
    assert.deepEqual(pages.map(p => p.plain), [false,true,false]);
  }
  assert.equal(previewPages('a'.repeat(100000))[0].plain, true);
});
