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

// 六等份：小占 2，中占 3，大占 6。按工具顺序优先填满前面能放下的行。
export function packTools(items: ToolCardItem[], sizes: Record<string, number>, fallback: number,
  width: number): ToolSlot[] {
  const rows: ToolSlot[][] = [];
  const used: number[] = [];
  const slots: ToolSlot[] = [];
  const unit = (width + 8) / 6;
  for (const item of items) {
    const value = sizes[String(item.name)];
    const columns = value === 1 || value === 2 || value === 3 ? value : fallback;
    const span = 6 / columns;
    let row = 0;
    while (row < used.length && used[row] + span > 6) { row++; }
    if (row === used.length) {
      used.push(0);
      rows.push([]);
    }
    const slot: ToolSlot = { item, columns, x: used[row] * unit, y: 0, width: span * unit - 8,
      height: columns === 1 ? 156 : (columns === 2 ? 132 : 112) };
    rows[row].push(slot);
    used[row] += span;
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
