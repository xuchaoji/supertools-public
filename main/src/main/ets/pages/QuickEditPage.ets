import { common } from '@kit.AbilityKit';
import { HMRouter, HMRouterMgr } from '@hadss/hmrouter';
import { settingsHeader } from '../components/SettingsLink';
import { SafeArea } from '../utils/SafeArea';
import { QuickItem, QUICK_ITEMS, getKeys, defaultKeys, saveCard } from '../widget/QuickData';

interface QuickEditParams {
  id: string;
  size: number;
}

@HMRouter({ pageUrl: 'QuickEditPage' })
@ComponentV2
export struct QuickEditPage {
  private cardId: string = '';
  private cardSize: number = 0;
  @Local keys: string[] = [];
  @Local selected: number = 0;
  @Local saving: boolean = false;
  @Local safeBottom: string = '0px';

  private active: boolean = false;

  aboutToDisappear(): void {
    this.active = false;
  }

  aboutToAppear(): void {
    this.active = true;
    this.safeBottom = SafeArea.bottom();
    const params = HMRouterMgr.getCurrentParam() as QuickEditParams;
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (!params || !params.id || !params.size || !context) {
      return;
    }
    this.cardId = params.id;
    this.cardSize = params.size;
    this.keys = getKeys(context, this.cardId, this.cardSize);
  }

  private itemFor(key: string): QuickItem {
    return QUICK_ITEMS.find((item: QuickItem) => item.key === key) ?? QUICK_ITEMS[0];
  }

  private choose(key: string): void {
    const other = this.keys.indexOf(key);
    if (other === this.selected || this.saving) {
      return;
    }
    const next = this.keys.slice();
    if (other >= 0) {
      next[other] = next[this.selected];
    }
    next[this.selected] = key;
    this.keys = next;
  }

  private async save(): Promise<void> {
    const context: common.Context | undefined = this.getUIContext().getHostContext();
    if (this.saving || !context || !this.keys.length) {
      return;
    }
    this.saving = true;
    try {
      await saveCard(context, this.cardId, this.keys.slice());
    } catch (e) {
      if (!this.active) {
        return;
      }
      this.saving = false;
      this.getUIContext().getPromptAction().showToast({ message: '保存失败，请重试' });
      return;
    }
    if (!this.active) {
      return;
    }
    this.getUIContext().getPromptAction().showToast({ message: '卡片已保存' });
    HMRouterMgr.pop();
  }

  @Builder
  slot(item: QuickItem, index: number) {
    Column({ space: 5 }) {
      Text(item.icon)
        .fontSize(21)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .width(38).height(38).borderRadius(13)
        .backgroundColor($r('sys.color.comp_background_emphasize'))
      Text(item.label)
        .fontSize(13).minFontSize(10).maxFontSize(13).maxLines(1)
        .fontColor(this.selected === index ? $r('sys.color.font_emphasize') : $r('sys.color.font_primary'))
    }
    .width('100%').padding(8).borderRadius(16)
    .backgroundColor(this.selected === index ? '#140A59F7' : Color.Transparent)
    .border({ width: 1.5, color: this.selected === index ? $r('sys.color.comp_background_emphasize') : Color.Transparent })
    .accessibilityGroup(true)
    .accessibilityText(`位置 ${index + 1}，${item.label}${this.selected === index ? '，已选中' : ''}`)
    .onClick(() => { this.selected = index; })
  }

  @Builder
  choice(item: QuickItem) {
    Row({ space: 8 }) {
      Text(item.icon)
        .fontSize(17).fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.font_emphasize'))
        .width(32).height(32).textAlign(TextAlign.Center)
        .backgroundColor('#140A59F7').borderRadius(10)
      Column({ space: 2 }) {
        Text(item.label)
          .fontSize(15).fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
        if (this.keys[this.selected] === item.key) {
          Text('当前工具').fontSize(12).fontColor($r('sys.color.font_emphasize'))
        } else if (this.keys.includes(item.key)) {
          Text(`与位置 ${this.keys.indexOf(item.key) + 1} 交换`)
            .fontSize(12).fontColor($r('sys.color.font_secondary'))
        }
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
    }
    .padding(10).width('100%').constraintSize({ minHeight: 64 })
    .backgroundColor($r('sys.color.background_primary')).borderRadius(16)
    .border({ width: 1.5, color: this.keys[this.selected] === item.key ? $r('sys.color.comp_background_emphasize') : Color.Transparent })
    .accessibilityGroup(true)
    .onClick(() => { this.choose(item.key); })
  }

  build() {
    Column() {
      settingsHeader('自定义快捷卡片')
      if (this.keys.length > 0) {
        Scroll() {
          Column({ space: 12 }) {
            Text('点击卡片上的位置，再从下方选择工具。')
              .fontSize(14).fontColor($r('sys.color.font_secondary'))
            GridRow({ columns: this.keys.length <= 4 ? 2 : 4, gutter: 4 }) {
              ForEach(this.keys, (key: string, index: number) => {
                GridCol() {
                  this.slot(this.itemFor(key), index)
                }
              }, (key: string, index: number) => `${index}:${key}`)
            }
            .padding(10).borderRadius(24).backgroundColor($r('sys.color.background_primary'))
            Text(`位置 ${this.selected + 1} · 选择工具`)
              .fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
              .margin({ top: 10 })
            GridRow({ columns: 2, gutter: 10 }) {
              ForEach(QUICK_ITEMS, (item: QuickItem) => {
                GridCol() {
                  this.choice(item)
                }
              }, (item: QuickItem) => item.key)
            }
          }
          .alignItems(HorizontalAlign.Start).width('100%').constraintSize({ maxWidth: 600 })
          .padding({ left: 16, right: 16, top: 8, bottom: 20 })
          .enabled(!this.saving)
        }
        .align(Alignment.Top).width('100%').layoutWeight(1).scrollBar(BarState.Off)
        Row({ space: 12 }) {
          Button('恢复默认')
            .fontColor($r('sys.color.font_emphasize')).backgroundColor($r('sys.color.background_primary'))
            .height(48).layoutWeight(1)
            .onClick(() => {
              this.keys = defaultKeys(this.cardSize);
              this.selected = 0;
            })
          Button(this.saving ? '保存中…' : '保存')
            .backgroundColor($r('sys.color.comp_background_emphasize'))
            .height(48).layoutWeight(1)
            .onClick(() => { this.save(); })
        }
        .enabled(!this.saving).width('100%').constraintSize({ maxWidth: 600 })
        .padding({ left: 16, right: 16, top: 10, bottom: 12 })
      } else {
        Text('未找到卡片，请从桌面卡片重新进入。')
          .fontColor($r('sys.color.font_secondary')).margin({ top: 48 })
      }
    }
    .width('100%').height('100%').padding({ bottom: this.safeBottom })
    .backgroundColor($r('sys.color.background_secondary'))
  }
}
