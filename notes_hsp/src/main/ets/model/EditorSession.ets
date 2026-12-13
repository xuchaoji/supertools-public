import { Note } from './Note';

/** 每次进入编辑页创建独立会话。仓库同步写入，定时任务只提交本会话的当前版本。 */
@ObservedV2
export class EditorSession {
  @Trace title: string = '';
  @Trace content: string = '';
  @Trace savedAt: number = 0;
  @Trace failed: boolean = false;
  @Trace dirty: boolean = false;
  @Trace isNew: boolean = true;
  readonly id: string;
  private readonly createdAt: number;
  private savedTitle: string;
  private savedContent: string;
  private revision: number = 0;
  private timer: number = -1;

  constructor(note: Note, isNew: boolean) {
    this.id = note.id;
    this.createdAt = note.createdAt;
    this.isNew = isNew;
    this.title = note.autoTitle ? '' : note.title;
    this.content = note.content;
    this.savedTitle = this.title;
    this.savedContent = this.content;
    this.savedAt = isNew ? 0 : note.updatedAt;
  }

  cancel(): void {
    this.revision++;
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  change(title: string, content: string, save: () => void): void {
    this.cancel();
    this.title = title;
    this.content = content;
    this.dirty = (title !== this.savedTitle || content !== this.savedContent) &&
      !(this.isNew && !title.trim() && !content.trim());
    if (!this.dirty) {
      this.failed = false;
      return;
    }
    const version = this.revision;
    this.timer = setTimeout(() => {
      if (version === this.revision) {
        this.timer = -1;
        save();
      }
    }, 1200);
  }

  flush(write: (note: Note) => Note): boolean {
    this.cancel();
    if (!this.dirty) {
      return true;
    }
    const snapshot = new Note();
    snapshot.id = this.id;
    snapshot.createdAt = this.createdAt;
    snapshot.title = this.title;
    snapshot.content = this.content;
    try {
      const saved = write(snapshot);
      this.savedTitle = this.title;
      this.savedContent = this.content;
      this.savedAt = saved.updatedAt;
      this.failed = false;
      this.isNew = false;
      this.dirty = false;
      return true;
    } catch (e) {
      this.failed = true;
      console.error('EditorSession: write failed');
      return false;
    }
  }
}
