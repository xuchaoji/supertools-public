@ObservedV2
export class ToolCardItem {
  @Trace name: string | Resource = '';
  @Trace desc: string | Resource = '';
  @Trace icon: string | Resource = '';
  onClick: ToolClickAction = (event: ClickEvent) => {};
}

export type ToolClickAction = (event: ClickEvent) => void;

@ObservedV2
export class ToolCardModel {

}
export interface ToolSlot {
  item: ToolCardItem;
  columns: number;
  x: number;
  y: number;
  width: number;
  height: number;
}

// 六等份：小占 2，中占 3，大占 6。只尝试当前行，避免后续小卡回填旧行打乱插入顺序。
export function packTools(items: ToolCardItem[], sizes: Record<string, number>, fallback: number,
  width: number): ToolSlot[] {
  const rows: ToolSlot[][] = [];
  let used = 0;
  const slots: ToolSlot[] = [];
  const unit = (width + 8) / 6;
  for (const item of items) {
    const value = sizes[String(item.name)];
    const columns = value === 1 || value === 2 || value === 3 ? value : fallback;
    const span = 6 / columns;
    if (rows.length === 0 || used + span > 6) {
      used = 0;
      rows.push([]);
    }
    const slot: ToolSlot = { item, columns, x: used * unit, y: 0, width: span * unit - 8,
      height: columns === 1 ? 156 : (columns === 2 ? 132 : 112) };
    rows[rows.length - 1].push(slot);
    used += span;
  }
  let y = 0;
  for (const row of rows) {
    let height = 0;
    for (const s of row) { height = Math.max(height, s.height); }
    for (const s of row) {
      s.y = y;
      s.height = height;
      slots.push(s);
    }
    y += height + 8;
  }
  return slots;
}

// 命中使用稳定的原始行；间隙和边缘死区保留上一次预览，只有进入源卡核心才撤销。
export function dragTarget(slots: ToolSlot[], source: number, previous: string,
  width: number, x: number, y: number): string {
  if (source < 0 || source >= slots.length || x < 0 || x >= width || y < 0) return previous;
  let last = -1;
  for (let i = 0; i < slots.length; i++) {
    const s = slots[i];
    if (s.y > y) break;
    if (y < s.y + 10 || y >= s.y + s.height - 10) continue;
    last = i;
    const inset = Math.min(10, s.width * 0.12);
    if (x >= s.x + inset && x < s.x + s.width - inset) {
      return i === source ? '' : String(s.item.name);
    }
  }
  if (last < 0) return previous;
  const free = slots[last].x + slots[last].width + 8;
  if (x < free + 8 || free + slots[source].width > width + 0.01) return previous;
  const index = source <= last ? last : last + 1;
  return index === source ? '' : String(slots[index].item.name);
}

export function edgeStep(y: number, bottom: number): number {
  const band = Math.min(56, bottom / 4);
  if (band <= 0) return 0;
  if (y < band) return -Math.min(8, Math.ceil(8 * (band - y) / band));
  if (y > bottom - band) return Math.min(8, Math.ceil(8 * (y - bottom + band) / band));
  return 0;
}
