import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { joinPath, validName } from './SftpBrowser';
import { TransferItem } from './SftpQueue';
import { SftpInbox } from './SftpInbox';

export interface PickedDocument {
  name: string;
  uri: string;
}

export function documents(uris: string[]): PickedDocument[] {
  if (uris.length > 50) throw new Error('一次最多选择 50 个文件');
  const seen = new Set<string>();
  const result: PickedDocument[] = [];
  for (const uri of uris) {
    if (!uri.startsWith('file://') || uri.length > 8192 || /[?#\x00-\x1f]/.test(uri)) throw new Error('本地文件地址无效');
    const name = decodeURIComponent(uri.substring(uri.lastIndexOf('/') + 1));
    if (!validName(name) || seen.has(name)) throw new Error('文件名无效或重名，请分批选择');
    seen.add(name);
    result.push({ name: name, uri: uri });
  }
  return result;
}

@ComponentV2
export struct SftpLocal {
  @Param folder: string = '';
  @Param server: string = '';
  @Param files: PickedDocument[] = [];
  @Param disabled: boolean = false;
  @Event change: (list: PickedDocument[]) => void = () => {};
  @Event submit: (batch: TransferItem[]) => void = () => {};
  @Event close: () => void = () => {};
  @Local private selecting: boolean = false;
  @Local private error: string = '';
  private mounted: boolean = false;

  aboutToAppear(): void { this.mounted = true; }
  aboutToDisappear(): void { this.mounted = false; }

  private async pick(): Promise<void> {
    if (this.selecting || this.disabled) return;
    this.selecting = true;
    this.error = '';
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 50;
      const selected = await new picker.DocumentViewPicker(ctx).select(options);
      if (this.mounted && selected && selected.length) this.change(documents(selected));
    } catch (_) {
      if (this.mounted) this.error = '选择未完成，请检查文件名、授权及同名冲突';
    } finally { if (this.mounted) this.selecting = false; }
  }

  private upload(list: PickedDocument[]): void {
    if (this.disabled || !this.folder || !list.length) return;
    const folder = this.folder;
    const batch = list.map((doc: PickedDocument) => new TransferItem(joinPath(folder, doc.name), doc.uri, false));
    this.getUIContext().showAlertDialog({ title: `上传 ${batch.length} 个文件？`,
      message: `目标：${this.server}\n目录：${folder}\n${list.slice(0, 4).map((doc: PickedDocument) => doc.name).join('\n')}${list.length > 4 ? '\n…' : ''}\n不覆盖同名文件。`,
      primaryButton: { value: '取消', action: () => {} }, secondaryButton: { value: '上传', action: () => {
        if (this.mounted && !this.disabled && this.folder === folder) this.submit(batch);
      } }
    });
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text('本机 · 已授权文件').layoutWeight(1).fontSize(15).fontColor('#DFEEFE').fontWeight(FontWeight.Bold)
        Button('收起').height(32).fontSize(13).backgroundColor('#25364B').onClick(() => this.close())
      }.width('100%')
      Button('接收分享').fontSize(13).height(32).backgroundColor('#234461').enabled(!this.selecting && !this.disabled)
        .onClick(() => {
          try {
            const uris = SftpInbox.take();
            if (!uris.length) { this.error = '暂无分享或授权已过期，请从其他应用重新分享'; return; }
            this.change(documents(uris));
            this.error = '';
          } catch (_) { this.error = '文件地址无效，请使用系统选择器'; }
        })
      Text(`目标 ${this.server} · ${this.folder}`).width('100%').fontSize(12).fontColor('#79D5FF').maxLines(3)
      if (this.error) { Text(this.error).fontColor('#FFA3AC').fontSize(12) }
      if (this.files.length) {
        List() {
          ForEach(this.files, (doc: PickedDocument) => {
            ListItem() {
              Row({ space: 8 }) {
                Text(doc.name).layoutWeight(1).fontSize(14).fontColor('#DFEEFE').maxLines(3)
                Button('上传 →').height(32).fontSize(12).backgroundColor('#21405D').onClick(() => this.upload([doc]))
              }.width('100%').padding({ top: 8, bottom: 8 })
            }
          }, (doc: PickedDocument) => doc.uri)
        }.width('100%').layoutWeight(1).divider({ strokeWidth: 1, color: '#25364B' })
      } else {
        Blank()
        Text('通过系统选择器授权文件。收起面板后可切换远端目录，再回来上传。').fontColor('#9EB3CA').fontSize(14)
        Blank()
      }
      Row({ space: 6 }) {
        Button('选择文件').fontSize(13).height(36).backgroundColor('#234461').layoutWeight(1).onClick(() => this.pick())
        if (this.files.length) {
          Button('清空').height(36).fontSize(12).backgroundColor('#25364B').onClick(() => this.change([]))
          Button(`上传 ${this.files.length} 项`).fontSize(13).height(36).layoutWeight(1).onClick(() => this.upload(this.files))
        }
      }.width('100%').enabled(!this.selecting && !this.disabled)
    }.height('100%').padding(12).backgroundColor('#101C2B')
  }
}
