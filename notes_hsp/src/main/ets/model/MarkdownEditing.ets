// TextArea 与 JS 字符串都使用 UTF-16 偏移，命令不按可见字符数推算选区。
export class EditState {
  text: string;
  start: number;
  end: number;

  constructor(text: string, start: number, end: number) {
    this.text = text;
    this.start = Math.max(0, Math.min(text.length, Math.min(start, end)));
    this.end = Math.max(0, Math.min(text.length, Math.max(start, end)));
  }
}

// IME 组词期间，预编辑串属于输入法；不把拼音写入草稿，也不改变控制器选区。
export function hasComposition(candidate?: string): boolean {
  return candidate !== undefined && candidate.length > 0;
}

export enum FormatAction {
  Bold, Italic, Code, Link, Block, Table, Heading, Bullet, Numbered, Task, Quote
}

function wrap(s: EditState, left: string, right: string): EditState {
  const before = s.text.slice(0, s.start);
  const after = s.text.slice(s.end);
  const selected = s.text.slice(s.start, s.end);
  if (s.start !== s.end && before.endsWith(left) && after.startsWith(right)) {
    return new EditState(before.slice(0, -left.length) + selected + after.slice(right.length),
      s.start - left.length, s.end - left.length);
  }
  return new EditState(before + left + selected + right + after, s.start + left.length, s.end + left.length);
}

function block(s: EditState, table: boolean): EditState {
  const before = s.text.slice(0, s.start);
  const after = s.text.slice(s.end);
  const nl = s.text.includes('\r\n') ? '\r\n' : '\n';
  const head = before.length > 0 && !before.endsWith('\n') ? nl : '';
  const tail = after.length > 0 && !after.startsWith('\n') && !after.startsWith('\r\n') ? nl : '';
  const left = head + (table ? '| ' : '```' + nl);
  const right = (table ? ' | 列二 |' + nl + '| --- | --- |' + nl + '|  |  |' : nl + '```') + tail;
  const body = s.text.slice(s.start, s.end) || (table ? '列一' : '');
  const start = before.length + left.length;
  return new EditState(before + left + body + right + after, start, start + body.length);
}

function prefixFor(action: FormatAction, row: number): string {
  switch (action) {
    case FormatAction.Heading: return '## ';
    case FormatAction.Bullet: return '- ';
    case FormatAction.Numbered: return `${row + 1}. `;
    case FormatAction.Task: return '- [ ] ';
    default: return '> ';
  }
}

function changeLines(s: EditState, action: FormatAction): EditState {
  const first = s.text.slice(0, s.start).lastIndexOf('\n') + 1;
  // 光标前已有内容时另起一行，不把已有标题、列表或勾选状态转换成新的标记。
  if (s.start === s.end) {
    const newline = s.text.includes('\r\n') ? '\r\n' : '\n';
    const insert = (s.text.slice(first, s.start).trim() ? newline : '') + prefixFor(action, 0);
    const caret = s.start + insert.length;
    return new EditState(s.text.slice(0, s.start) + insert + s.text.slice(s.start), caret, caret);
  }
  // 选区以换行结束时，不要格式化下一行。
  const until = s.end > s.start && s.text[s.end - 1] === '\n' ? s.end - 1 : s.end;
  const next = s.text.indexOf('\n', until);
  const last = next < 0 ? s.text.length : next;
  const rows = s.text.slice(first, last).split('\n');
  const indent: string[] = [];
  const marks: string[] = [];
  let remove = true;
  for (let i = 0; i < rows.length; i++) {
    const space = /^[ \t]*/.exec(rows[i]);
    const padding = space ? space[0] : '';
    indent.push(padding);
    const body = rows[i].slice(padding.length);
    let mark = '';
    if (action === FormatAction.Heading) {
      const heading = /^#{1,6} /.exec(body);
      mark = heading ? heading[0] : '';
    } else if (action === FormatAction.Quote) {
      mark = body.startsWith('> ') ? '> ' : '';
    } else {
      const list = /^(?:[-+*] (?:\[[ xX]\] )?|\d+\. )/.exec(body);
      mark = list ? list[0] : '';
    }
    marks.push(mark);
    if (mark !== prefixFor(action, i)) {
      remove = false;
    }
  }
  let offset = first;
  let start = s.start;
  let end = s.end;
  for (let i = 0; i < rows.length; i++) {
    const old = rows[i];
    const at = offset + indent[i].length;
    const marker = marks[i];
    let replacement = remove ? '' : prefixFor(action, i);
    // 批量转为任务时保留已经完成的任务。
    if (action === FormatAction.Task && /\[[xX]\]/.test(marker)) {
      replacement = marker;
    }
    rows[i] = indent[i] + replacement + old.slice(indent[i].length + marker.length);
    if (s.start >= at) {
      start += replacement.length - Math.min(marker.length, s.start - at);
    }
    if (s.end >= at) {
      end += replacement.length - Math.min(marker.length, s.end - at);
    }
    offset += old.length + 1;
  }
  return new EditState(s.text.slice(0, first) + rows.join('\n') + s.text.slice(last), start, end);
}

export function formatMarkdown(s: EditState, action: FormatAction): EditState {
  switch (action) {
    case FormatAction.Bold: return wrap(s, '**', '**');
    case FormatAction.Italic: return wrap(s, '_', '_');
    case FormatAction.Code: return wrap(s, '`', '`');
    case FormatAction.Link: return wrap(s, '[', '](https://)');
    case FormatAction.Block: return block(s, false);
    case FormatAction.Table: return block(s, true);
    default: return changeLines(s, action);
  }
}

// 只处理已提交的单个换行。粘贴多行、替换选区、代码围栏内和行中输入交给原生组件。
export function continueList(s: EditState, value: string): EditState | null {
  if (s.start !== s.end || value.length !== s.text.length + 1 || value[s.start] !== '\n' ||
    (s.end < s.text.length && s.text[s.end] !== '\n') ||
    s.text.slice(0, s.start) + '\n' + s.text.slice(s.end) !== value) {
    return null;
  }
  const before = s.text.slice(0, s.start);
  const first = before.lastIndexOf('\n') + 1;
  const match = /^([ \t]*)([-*+] |\d+\. )(\[[ xX]\] )?(.*)$/.exec(before.slice(first));
  if (!match) {
    return null;
  }
  const fences = before.match(/^[ \t]*(?:```|~~~)/gm);
  if (fences !== null && fences.length % 2 !== 0) {
    return null;
  }
  if (match[4].trim().length === 0) {
    return new EditState(before.slice(0, first) + s.text.slice(s.end), first, first);
  }
  const marker = /^\d/.test(match[2]) ? `${parseInt(match[2], 10) + 1}. ` : match[2];
  const prefix = match[1] + marker + (match[3] ? '[ ] ' : '');
  const caret = s.start + 1 + prefix.length;
  return new EditState(before + '\n' + prefix + s.text.slice(s.end), caret, caret);
}

// 连续短输入合并，格式命令独占一条历史；长文同时限制快照数量和总字符数。
export class EditHistory {
  private past: EditState[] = [];
  private future: EditState[] = [];
  private lastTyping: number = -1;
  private expectedCaret: number = -1;

  canUndo(): boolean { return this.past.length > 0; }
  canRedo(): boolean { return this.future.length > 0; }

  record(before: EditState, after: EditState, typingAt: number = -1): void {
    if (before.text === after.text) {
      return;
    }
    const consecutive = typingAt >= 0 && this.lastTyping >= 0 && typingAt >= this.lastTyping &&
      typingAt - this.lastTyping < 650 && before.start === before.end && before.start === this.expectedCaret;
    if (!consecutive) {
      this.past.push(before);
      let total = 0;
      for (let i = this.past.length - 1; i >= 0; i--) {
        total += this.past[i].text.length;
        if (this.past.length - i > 60 || (total > 2000000 && i < this.past.length - 1)) {
          this.past.splice(0, i + 1);
          break;
        }
      }
    }
    this.lastTyping = typingAt;
    this.expectedCaret = after.end;
    this.future = [];
  }

  move(current: EditState, redo: boolean): EditState | null {
    const source = redo ? this.future : this.past;
    const target = redo ? this.past : this.future;
    const result = source.pop();
    if (!result) {
      return null;
    }
    target.push(current);
    this.lastTyping = -1;
    return result;
  }
}
