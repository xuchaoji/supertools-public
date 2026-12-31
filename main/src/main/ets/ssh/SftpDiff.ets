export interface DiffLine {
  sign: string;
  line: number;
  text: string;
}

// Bounded line alignment. Never allocate an unbounded quadratic table on a phone.
export function compareText(before: string, after: string): DiffLine[] {
  if (before === after) return [];
  if (before.length + after.length > 1048576) throw new Error('对比文本合计超过 1 Mi 字符');
  const a = before.split('\n');
  const b = after.split('\n');
  if (a.length + b.length > 60000) throw new Error('对比行数超过 60000');
  let first = 0;
  let endA = a.length;
  let endB = b.length;
  while (first < endA && first < endB && a[first] === b[first]) first++;
  while (endA > first && endB > first && a[endA - 1] === b[endB - 1]) { endA--; endB--; }
  const width = endB - first + 1;
  const cells = width * (endA - first + 1);
  if (cells > 500000) throw new Error('差异跨度过大，请分段对比');
  const lcs = new Uint32Array(cells);
  for (let i = endA - 1; i >= first; i--) {
    for (let j = endB - 1; j >= first; j--) {
      const at = (i - first) * width + j - first;
      lcs[at] = a[i] === b[j] ? lcs[at + width + 1] + 1 : Math.max(lcs[at + width], lcs[at + 1]);
    }
  }
  const out: DiffLine[] = [];
  let i = first;
  let j = first;
  while (i < endA || j < endB) {
    if (i < endA && j < endB && a[i] === b[j]) { i++; j++; continue; }
    const at = (i - first) * width + j - first;
    if (out.length === 500) throw new Error('超过 500 行变化，请导出后对比');
    if (j === endB || (i < endA && lcs[at + width] >= lcs[at + 1])) {
      out.push({ sign: '-', line: i + 1, text: a[i] });
      i++;
    } else {
      out.push({ sign: '+', line: j + 1, text: b[j] });
      j++;
    }
  }
  return out;
}
