import { NoteMeta } from '../model/Note';
import { literalPattern } from '../model/MarkdownOutline';

export class SearchHit {
  note: NoteMeta;
  id: string;
  snippet: string;
  offset: number;
  titleMatch: boolean;

  constructor(note: NoteMeta, snippet: string, offset: number, titleMatch: boolean) {
    this.note = note;
    this.id = note.id;
    this.snippet = snippet;
    this.offset = offset;
    this.titleMatch = titleMatch;
  }
}

/** 上下文保留代码符号。命中位置仍指向原文，不是压缩空白后的片段。 */
export function matchSnippet(text: string, offset: number, length: number): string {
  let start = Math.max(0, offset - 36);
  let end = Math.min(text.length, offset + length + 56);
  if (start > 0 && /[\uDC00-\uDFFF]/.test(text.charAt(start))) {
    start--;
  }
  if (end < text.length && /[\uD800-\uDBFF]/.test(text.charAt(end - 1))) {
    end++;
  }
  return (start > 0 ? '…' : '') + text.slice(start, end).replace(/\s+/g, ' ').trim() +
    (end < text.length ? '…' : '');
}

type Reader = (id: string) => Promise<string | null>;
type Publisher = (hits: SearchHit[], done: boolean, failed: number) => void;

/** 每个列表实例持有一个服务。调用方传入当前筛选、排序后的活动笔记。 */
export class SearchService {
  private serial: number = 0;
  private timer: number = -1;

  cancel(): void {
    this.serial++;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  /** 元数据同步返回，停输 250ms 后最多并行读取 6 篇原文，最终保持来稿排序。 */
  search(notes: NoteMeta[], query: string, read: Reader, publish: Publisher): number {
    this.cancel();
    const current = this.serial;
    const key = query.trim();
    const pattern = literalPattern(key);
    const items: NoteMeta[] = [];
    const ids = new Set<string>();
    const matches = new Map<string, SearchHit>();
    for (const note of notes) {
      if (ids.has(note.id)) {
        continue;
      }
      ids.add(note.id);
      items.push(note);
      const titleMatch = key.length > 0 && note.title.search(pattern) >= 0;
      if (!key || titleMatch || note.snippet.search(pattern) >= 0) {
        matches.set(note.id, new SearchHit(note, note.snippet, -1, titleMatch));
      }
    }
    let failed = 0;
    const emit = (done: boolean): void => {
      if (current !== this.serial) {
        return;
      }
      const hits: SearchHit[] = [];
      for (const item of items) {
        const hit = matches.get(item.id);
        if (hit) {
          hits.push(hit);
        }
      }
      publish(hits, done, failed);
    };
    const complete = !key || items.length === 0;
    emit(complete);
    if (complete || current !== this.serial) {
      return current;
    }
    let index = 0;
    let lastEmit = 0;
    // 每个 worker 只持有一篇正文；新查询使已发出的读请求失效，不再调度后续文件。
    const worker = async (): Promise<void> => {
      while (current === this.serial && index < items.length) {
        const note = items[index++];
        const existing = matches.get(note.id);
        let text: string | null = null;
        try {
          text = await read(note.id);
        } catch (e) {
          // 保留元数据命中，单篇错误不影响后续文件。
        }
        if (current !== this.serial) {
          return;
        }
        if (text === null) {
          failed++;
        } else {
          const offset = text.search(pattern);
          if (offset >= 0) {
            matches.set(note.id, new SearchHit(note, matchSnippet(text, offset, key.length), offset,
              existing?.titleMatch ?? false));
          } else if (!existing?.titleMatch) {
            matches.delete(note.id);
          }
        }
        if (Date.now() - lastEmit >= 100) {
          lastEmit = Date.now();
          emit(false);
        }
      }
    };
    this.timer = setTimeout(async () => {
      if (current !== this.serial) {
        return;
      }
      this.timer = -1;
      const jobs: Promise<void>[] = [];
      for (let n = 0; n < Math.min(6, items.length); n++) {
        jobs.push(worker());
      }
      await Promise.all(jobs);
      emit(true);
    }, 250);
    return current;
  }
}
