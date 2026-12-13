/** 按块分页，只在空行或标题前断开，避免截断代码块、表格或代理对。超大单块降级为原文。 */
export class PreviewPage {
  start: number;
  end: number;
  plain: boolean;

  constructor(start: number, end: number, limit: number) {
    this.start = start;
    this.end = end;
    this.plain = end - start > limit;
  }
}

export function previewPages(text: string, limit: number = 16000): PreviewPage[] {
  if (text.length <= limit) {
    return [new PreviewPage(0, text.length, limit)];
  }
  const result: PreviewPage[] = [];
  let start = 0;
  let offset = 0;
  let fence = '';
  let lastBreak = 0;
  while (offset < text.length) {
    const newline = text.indexOf('\n', offset);
    const end = newline < 0 ? text.length : newline + 1;
    const line = text.substring(offset, end).trimEnd();
    if (!fence && /^ {0,3}#{1,6}\s/.test(line)) {
      lastBreak = offset;
    }
    if (end - start > limit && lastBreak > start) {
      result.push(new PreviewPage(start, lastBreak, limit));
      start = lastBreak;
    }
    const marker = /^ {0,3}(`{3,}|~{3,})/.exec(line);
    if (fence) {
      if (marker && marker[1].startsWith(fence) && line.trim() === marker[1]) {
        fence = '';
        lastBreak = end;
      } else if (fence === '$$' && line.trim() === '$$') {
        fence = '';
        lastBreak = end;
      }
    } else if (marker) {
      fence = marker[1];
    } else if (line.trim() === '$$') {
      fence = '$$';
    } else if (!line) {
      lastBreak = end;
    }
    offset = end;
  }
  if (offset > start) {
    result.push(new PreviewPage(start, offset, limit));
  }
  return result;
}
