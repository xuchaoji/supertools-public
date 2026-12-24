import { GlassCard } from '../components/GlassCard';
import { HMRouter, HMRouterMgr } from '@hadss/hmrouter';
import { fileIo as fs } from '@kit.CoreFileKit';
import { SettingsPage } from '../components/SettingsLink';
import { SafeArea } from '../utils/SafeArea';
import { WebPrefs, WebHit, getHistory, getWebPrefs, saveWebPrefs } from '../widget/WebMonitor';

interface WebEditParams {
  id: string;
  size: number;
}

interface DirectoryEntry {
  path: string;
  folder: boolean;
}

function validRelativePath(path: string): boolean {
  return path.length > 0 && path.length <= 1024 && !/[\\\x00-\x1f\x7f]/.test(path) &&
    path.split('/').every((part: string) => part !== '' && part !== '.' && part !== '..');
}

@HMRouter({ pageUrl: 'WebEditPage' })
@Component
export struct WebEditPage {
  private cardId: string = '';
  private cardSize: number = 4;
  private active: boolean = false;
  @State safeBottom: string = '0px';
  @State pinned: boolean = false;
  @State filter: boolean = true;
  @State limit: number = 1;
  @State selected: string[] = [];
  @State manual: string = '';
  @State recent: string[] = [];
  @State folder: string = '';
  @State entries: DirectoryEntry[] = [];
  @State saving: boolean = false;
  @StorageProp('WebHistoryVersion') @Watch('refreshRecent') version: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.safeBottom = SafeArea.bottom();
    const params = HMRouterMgr.getCurrentParam() as WebEditParams;
    if (!params || !/^\d{1,20}$/.test(params.id) || (params.size !== 4 && params.size !== 8)) return;
    this.cardId = params.id;
    this.cardSize = params.size;
    const prefs = getWebPrefs(this.cardId, this.cardSize);
    this.pinned = prefs.pinned;
    this.filter = prefs.filter;
    this.limit = this.cardSize === 4 ? 1 : Math.min(3, Math.max(1, prefs.limit));
    this.selected = prefs.paths.slice(0, this.limit);
    this.refreshRecent();
    this.openFolder('');
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private refreshRecent(): void {
    const paths: string[] = [];
    getHistory().forEach((hit: WebHit) => {
      if (paths.length < 12 && !paths.includes(hit.path)) paths.push(hit.path);
    });
    this.recent = paths;
  }

  // 每次只读当前目录的前 60 项，不递归，不跟随符号链接。
  private openFolder(folder: string): void {
    if (folder && !validRelativePath(folder)) return;
    const context = this.getUIContext().getHostContext();
    if (!context) return;
    const root = context.filesDir + '/wwwroot/';
    const result: DirectoryEntry[] = [];
    try {
      const names = fs.listFileSync(root + folder, { listNum: 60, recursion: false });
      for (const name of names.slice(0, 60)) {
        const path = folder ? `${folder}/${name}` : name;
        if (name.includes('/') || !validRelativePath(path)) continue;
        try {
          const stat = fs.lstatSync(root + path);
          if (stat.isDirectory() || stat.isFile()) result.push({ path: path, folder: stat.isDirectory() });
        } catch (_) {
          // 目录可能正在被其他操作修改。
        }
      }
    } catch (_) {
      if (folder) {
        this.toast('无法读取目录，请返回上一级重试');
        return;
      }
    }
    this.folder = folder;
    this.entries = result;
  }

  private toast(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private addPath(path: string): void {
    if (!validRelativePath(path)) {
      this.toast('请输入相对文件路径，例如 docs/config.json');
    } else if (this.selected.includes(path)) {
      this.toast('这个文件已添加');
    } else if (this.selected.length >= this.limit) {
      this.toast('显示位置已满，请先移除已选文件');
    } else {
      this.selected = this.selected.concat([path]);
      this.manual = '';
      this.toast('已添加到监控列表');
    }
  }

  private async save(): Promise<void> {
    if (this.saving || !this.cardId) return;
    if (this.pinned && !this.selected.length) {
      this.toast('请先选择一个要监控的文件');
      return;
    }
    const prefs: WebPrefs = {
      pinned: this.pinned, filter: this.filter, limit: this.limit, paths: this.selected.slice()
    };
    this.saving = true;
    try {
      await saveWebPrefs(this.cardId, this.cardSize, prefs);
    } catch (_) {
      if (this.active) {
        this.saving = false;
        this.toast('未能更新卡片，请重试');
      }
      return;
    }
    if (this.active) {
      this.toast('卡片已保存');
      HMRouterMgr.pop();
    }
  }

  @Builder
  modeButton(title: string, pin: boolean) {
    Button(title).layoutWeight(1).height(40).fontSize(15)
      .fontColor(this.pinned === pin ? Color.White : $r('sys.color.font_primary'))
      .backgroundColor(this.pinned === pin ? $r('sys.color.comp_background_emphasize') : $r('sys.color.background_primary'))
      .onClick(() => { this.pinned = pin; })
  }

  @Builder
  fileRow(path: string, folder: boolean, remove: boolean) {
    GlassCard() {
      Row({ space: 8 }) {
        Text(path).layoutWeight(1).fontSize(14).fontColor($r('sys.color.font_primary')).wordBreak(WordBreak.BREAK_ALL)
        Text(folder ? '打开 ›' : (remove ? '移除' : (this.selected.includes(path) ? '已选' : '添加')))
          .fontSize(14).fontColor($r('app.color.reading_accent'))
      }.padding(14).width('100%').borderRadius(14)
      .accessibilityGroup(true).onClick(() => {
        if (folder) {
          this.openFolder(path);
        } else if (remove) {
          this.selected = this.selected.filter((item: string) => item !== path);
        } else {
          this.addPath(path);
        }
      })
    }
  }

  @Builder
  files() {
    Text(`已选文件 ${this.selected.length}/${this.limit}`).fontWeight(FontWeight.Bold).fontSize(16)
    ForEach(this.selected, (path: string) => {
      this.fileRow(path, false, true)
    }, (path: string) => path)
    Row({ space: 8 }) {
      TextInput({ text: this.manual, placeholder: '相对路径，如 docs/config.json' })
        .fontColor($r('sys.color.font_primary')).placeholderColor($r('app.color.reading_secondary'))
        .backgroundColor($r('app.color.reading_input'))
        .layoutWeight(1).maxLength(1024).fontSize(14).onChange((value: string) => { this.manual = value; })
      Button('添加').fontSize(14).onClick(() => { this.addPath(this.manual.trim().replace(/^\/+/, '')); })
    }.width('100%')
    if (this.recent.length > 0) {
      Text('从最近访问选择').fontWeight(FontWeight.Bold).fontSize(16).margin({ top: 8 })
      ForEach(this.recent, (path: string) => {
        this.fileRow(path, false, false)
      }, (path: string) => path)
    }
    Row({ space: 8 }) {
      Text(`服务目录 /${this.folder}`).fontWeight(FontWeight.Bold).fontSize(16).layoutWeight(1)
      if (this.folder) {
        Button('上一级').fontSize(14).onClick(() => {
          this.openFolder(this.folder.substring(0, this.folder.lastIndexOf('/')));
        })
      }
    }.width('100%').margin({ top: 8 })
    Text(this.entries.length ? '每层最多列出 60 项，未列出的文件可手动添加。' : '暂无可选文件，可手动添加路径。')
      .fontSize(13).fontColor($r('app.color.reading_secondary'))
    ForEach(this.entries, (entry: DirectoryEntry) => {
      this.fileRow(entry.path, entry.folder, false)
    }, (entry: DirectoryEntry) => entry.path)
  }

  build() {
    SettingsPage({ title: 'Web 服务卡片', bottom: this.safeBottom }) {
      if (this.cardId) {
        Scroll() {
          Column({ space: 10 }) {
            GlassCard() {
              Row({ space: 8 }) {
                this.modeButton('最近访问', false)
                this.modeButton('指定文件', true)
              }.width('100%')
            }
            Text(this.pinned ? '按添加顺序显示指定文件。同名文件按相对路径区分。' : '按最近成功传输时间排序，同一文件只显示一次。')
              .fontSize(14).fontColor($r('app.color.reading_secondary'))
            if (this.cardSize === 8) {
              Row({ space: 8 }) {
                Text('显示条数').layoutWeight(1).fontSize(16)
                ForEach([1, 2, 3], (n: number) => {
                  Button(String(n)).height(36).width(44).fontSize(15)
                    .fontColor(this.limit === n ? Color.White : $r('sys.color.font_primary'))
                    .backgroundColor(this.limit === n ? $r('sys.color.comp_background_emphasize') : $r('sys.color.background_primary'))
                    .onClick(() => {
                      if (this.pinned && this.selected.length > n) {
                        this.toast('请先移除多余的文件');
                        return;
                      }
                      this.limit = n;
                      this.selected = this.selected.slice(0, n);
                    })
                }, (n: number) => String(n))
              }.width('100%').margin({ top: 6 })
            }
            if (this.pinned) {
              this.files()
            } else {
              GlassCard() {
                Row({ space: 12 }) {
                  Column({ space: 6 }) {
                    Text('忽略常见网页资源').fontSize(16)
                    Text('过滤下载的样式、脚本、字体及站点图标等，不影响上传和访问历史。')
                      .fontSize(13).fontColor($r('app.color.reading_secondary'))
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  Toggle({ type: ToggleType.Switch, isOn: this.filter }).onChange((on: boolean) => { this.filter = on; })
                }.padding(14).width('100%').borderRadius(16)
              }
            }
          }.width('92%').constraintSize({ maxWidth: 600 }).alignItems(HorizontalAlign.Start)

          .padding(16).enabled(!this.saving)
        }.layoutWeight(1).width('100%').align(Alignment.Top)
        Button(this.saving ? '保存中…' : '保存').height(48).width('90%').constraintSize({ maxWidth: 560 })
          .margin({ top: 8, bottom: 12 }).enabled(!this.saving).onClick(() => { this.save(); })
      } else {
        Text('未找到卡片，请从桌面卡片重新进入。').margin({ top: 48 })
      }
    }
  }
}
