/** 原文 UTF-16 下标，直接传给 TextAreaController，不对 CRLF 做归一化。 */
export class OutlineItem {
  title: string;
  level: number;
  offset: number;
  line: number;

  constructor(title: string, level: number, offset: number, line: number) {
    this.title = title;
    this.level = level;
    this.offset = offset;
    this.line = line;
  }
}

/** 按字面量查找，忽略大小写。使用原串匹配，避免先转小写造成 Unicode 下标偏移。 */
export function literalPattern(query: string): RegExp {
  return new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'ig');
}

export function findMatches(content: string, query: string): number[] {
  const key = query.trim();
  const offsets: number[] = [];
  if (!key) {
    return offsets;
  }
  const pattern = literalPattern(key);
  let match = pattern.exec(content);
  while (match !== null) {
    offsets.push(match.index);
    match = pattern.exec(content);
  }
  return offsets;
}

/** 提取顶层 ATX / Setext 标题；跳过缩进代码和围栏，保留同名标题各自的位置。 */
export function markdownOutline(content: string): OutlineItem[] {
  const items: OutlineItem[] = [];
  let fence = '';
  let previous = '';
  let previousOffset = 0;
  let offset = 0;
  let line = 0;
  while (offset < content.length) {
    line++;
    const start = offset;
    const newline = content.indexOf('\n', start);
    offset = newline < 0 ? content.length : newline + 1;
    const raw = content.slice(start, newline < 0 ? content.length : newline).replace(/\r$/, '');
    const marker = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(raw);
    if (fence.length > 0) {
      if (marker && marker[1][0] === fence[0] && marker[1].length >= fence.length && !marker[2].trim()) {
        fence = '';
      }
      continue;
    }
    if (marker && (marker[1][0] !== '`' || !marker[2].includes('`'))) {
      fence = marker[1];
      previous = '';
      continue;
    }
    const heading = /^ {0,3}(#{1,6})(?:[ \t]+(.*)|$)/.exec(raw);
    if (heading) {
      const title = (heading[2] || '').replace(/(?:^|[ \t]+)#+[ \t]*$/, '').trim();
      if (title) {
        items.push(new OutlineItem(title, heading[1].length, start, line));
      }
      previous = '';
      continue;
    }
    const underline = /^ {0,3}(=+|-+)[ \t]*$/.exec(raw);
    if (underline && previous) {
      items.push(new OutlineItem(previous, underline[1][0] === '=' ? 1 : 2, previousOffset, line - 1));
    }
    previous = underline || /^(?: {4}| {0,3}(?:\t|>|(?:[-*+]|\d+[.)])[ \t]))/.test(raw) ? '' : raw.trim();
    previousOffset = start;
  }
  return items;
}
