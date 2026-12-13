/**
 * notes_hsp 对外 API。
 *
 * 宿主（HAP）只依赖这里和 NotesFeature 组件；仓库实现、文件格式、
 * Markdown 渲染库都封装在 HSP 内部，后续替换渲染器不影响宿主。
 */

import { common } from '@kit.AbilityKit';
import { NotesRepository } from '../data/NotesRepository';
import { Note, NoteMeta } from '../model/Note';

export class NotesSdk {
  public static readonly VERSION: string = '1.0.0';

  /** 幂等初始化；重复调用直接返回。 */
  public static init(context: common.UIAbilityContext): void {
    NotesRepository.getInstance().init(context);
  }

  public static isReady(): boolean {
    return NotesRepository.getInstance().isReady();
  }

  /** 先置顶后按 updated / created / title 分组排序，标签与置顶筛选取交集。 */
  public static list(sort: string = 'updated', tag: string = '', pinnedOnly: boolean = false): NoteMeta[] {
    return NotesRepository.getInstance().list(sort, tag, pinnedOnly);
  }

  public static listTags(): string[] {
    return NotesRepository.getInstance().listTags();
  }

  public static setTags(id: string, tags: string[]): NoteMeta {
    return NotesRepository.getInstance().setTags(id, tags);
  }

  public static setPinned(id: string, pinned: boolean): NoteMeta {
    return NotesRepository.getInstance().setPinned(id, pinned);
  }

  public static listTrash(): NoteMeta[] {
    return NotesRepository.getInstance().listTrash();
  }

  public static readForSearch(id: string): Promise<string | null> {
    return NotesRepository.getInstance().readForSearch(id);
  }

  public static loadTrash(id: string): Note | null {
    return NotesRepository.getInstance().loadTrash(id);
  }

  public static trash(id: string): NoteMeta {
    return NotesRepository.getInstance().trash(id);
  }

  public static restore(id: string): NoteMeta {
    return NotesRepository.getInstance().restore(id);
  }

  public static purge(id: string): void {
    NotesRepository.getInstance().purge(id);
  }

  public static insertBatch(notes: Note[]): void {
    NotesRepository.getInstance().insertBatch(notes);
  }

  public static createDraft(): Note {
    return NotesRepository.getInstance().createDraft();
  }

  public static load(id: string): Note | null {
    return NotesRepository.getInstance().load(id);
  }

  public static save(note: Note): Note {
    return NotesRepository.getInstance().save(note);
  }

  public static delete(id: string): void {
    NotesRepository.getInstance().delete(id);
  }

  public static version(): string {
    return NotesSdk.VERSION;
  }
}
