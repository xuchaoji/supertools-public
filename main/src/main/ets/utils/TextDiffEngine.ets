export class DiffLine {
  oldNo: number;
  newNo: number;
  text: string;

  // 行号从 1 开始，0 表示该侧没有这一行。
  constructor(oldNo: number, newNo: number, text: string) {
    this.oldNo = oldNo;
    this.newNo = newNo;
    this.text = text;
  }

  prefix(): string {
    return this.oldNo === 0 ? '+' : (this.newNo === 0 ? '-' : ' ');
  }
}

export class DiffResult {
  lines: DiffLine[] = [];
  added: number = 0;
  removed: number = 0;
  unchanged: number = 0;
  error: string = '';

  append(oldNo: number, newNo: number, text: string): void {
    this.lines.push(new DiffLine(oldNo, newNo, text));
    if (oldNo === 0) {
      this.added++;
    } else if (newNo === 0) {
      this.removed++;
    } else {
      this.unchanged++;
    }
  }

  asText(): string {
    return this.lines.map((line: DiffLine) => line.prefix() + ' ' + line.text).join('\n');
  }
}

function splitLines(text: string): string[] {
  // 统一换行符，保留空白及末尾空行。空输入用于对比整段新增或删除。
  return text.length === 0 ? [] : text.split(/\r\n|\r|\n/);
}

export function compareText(before: string, after: string): DiffResult {
  const result = new DiffResult();
  if (before.length > 100000 || after.length > 100000) {
    result.error = '每侧最多对比 10 万个字符，请分段输入';
    return result;
  }
  const a = splitLines(before);
  const b = splitLines(after);
  if (a.length > 3000 || b.length > 3000) {
    result.error = '每侧最多对比 3000 行，请分段输入';
    return result;
  }

  // 先跳过共同首尾，仅为中间段计算最长公共子序列。
  let start = 0;
  while (start < a.length && start < b.length && a[start] === b[start]) {
    start++;
  }
  let endA = a.length;
  let endB = b.length;
  while (endA > start && endB > start && a[endA - 1] === b[endB - 1]) {
    endA--;
    endB--;
  }
  const stride = endB - start + 1;
  const cells = (endA - start + 1) * stride;
  // 限制主线程工作量和矩阵内存（最多 2 MiB），不以近似结果误报增删。
  if (cells > 1024 * 1024) {
    result.error = '差异范围过大，请将两份文本分段对比';
    return result;
  }
  const lengths = new Uint16Array(cells);
  for (let i = endA - 1; i >= start; i--) {
    const row = (i - start) * stride;
    for (let j = endB - 1; j >= start; j--) {
      const k = row + j - start;
      lengths[k] = a[i] === b[j] ? lengths[k + stride + 1] + 1 : Math.max(lengths[k + stride], lengths[k + 1]);
    }
  }

  for (let n = 0; n < start; n++) {
    result.append(n + 1, n + 1, a[n]);
  }
  let left = start;
  let right = start;
  while (left < endA || right < endB) {
    const k = (left - start) * stride + right - start;
    if (left < endA && right < endB && a[left] === b[right]) {
      result.append(left + 1, right + 1, a[left]);
      left++;
      right++;
    } else if (right === endB || (left < endA && lengths[k + stride] >= lengths[k + 1])) {
      result.append(left + 1, 0, a[left]);
      left++;
    } else {
      result.append(0, right + 1, b[right]);
      right++;
    }
  }
  while (left < a.length) {
    result.append(left + 1, right + 1, a[left]);
    left++;
    right++;
  }
  return result;
}
