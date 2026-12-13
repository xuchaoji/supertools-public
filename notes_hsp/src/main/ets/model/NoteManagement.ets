import { NoteMeta } from './Note';

/** 旧库无管理字段。标签按文本去重，保留首个大小写和用户输入顺序。 */
export function normalizeTags(tags: string[]): string[] {
  const result: string[] = [];
  const seen = new Set<string>();
  if (Array.isArray(tags)) {
    for (const value of tags) {
      if (typeof value !== 'string') {
        continue;
      }
      const label = value.trim();
      const key = label.toLowerCase();
      if (key && !seen.has(key)) {
        seen.add(key);
        result.push(label);
      }
    }
  }
  return result;
}

export function managementTime(value: number): number {
  return Number.isFinite(value) && value > 0 ? value : 0;
}

function compareId(a: NoteMeta, b: NoteMeta): number {
  return a.id < b.id ? -1 : (a.id > b.id ? 1 : 0);
}

/** 置顶仅分组，不重写正文时间；回收站独立按移入时间排序。 */
export function compareNotes(a: NoteMeta, b: NoteMeta, sort: string): number {
  if (a.deletedAt > 0 || b.deletedAt > 0) {
    return (b.deletedAt - a.deletedAt) || compareId(a, b);
  }
  if ((a.pinnedAt > 0) !== (b.pinnedAt > 0)) {
    return a.pinnedAt > 0 ? -1 : 1;
  }
  if (sort === 'title') {
    return a.title.localeCompare(b.title) || compareId(a, b);
  }
  return (sort === 'created' ? b.createdAt - a.createdAt : b.updatedAt - a.updatedAt) || compareId(a, b);
}
