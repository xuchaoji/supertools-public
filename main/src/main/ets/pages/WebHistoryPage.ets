import { GlassCard } from '../components/GlassCard';
import { HMRouter, HMRouterMgr } from '@hadss/hmrouter';
import { SettingsPage } from '../components/SettingsLink';
import { SafeArea } from '../utils/SafeArea';
import { WebHit, getHistory, clearHistory } from '../widget/WebMonitor';

function transferTime(at: number): string {
  const date = new Date(at);
  const pad = (n: number): string => n.toString().padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ` +
    `${pad(date.getHours())}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`;
}

function transferSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1048576) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / 1048576).toFixed(2)} MB`;
}

@HMRouter({ pageUrl: 'WebHistoryPage' })
@Component
export struct WebHistoryPage {
  onExit?: () => void;
  @StorageProp('WebHistoryVersion') @Watch('reload') version: number = 0;
  @State hits: WebHit[] = [];
  @State safeBottom: string = '0px';

  aboutToAppear(): void {
    this.safeBottom = SafeArea.bottom();
    this.reload();
  }

  private reload(): void {
    this.hits = getHistory().slice();
  }

  private confirmClear(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '清空访问记录？',
      message: '将清空访问历史和卡片上的访问统计，不会删除服务目录中的文件。',
      buttons: [{ text: '取消', color: '#777777' }, { text: '清空', color: '#D94848' }]
    }).then(result => {
      if (result.index === 1) {
        clearHistory();
        this.reload();
      }
    }).catch(() => {});
  }

  @Builder
  record(hit: WebHit) {
    GlassCard() {
      Column({ space: 8 }) {
        Text(hit.path).fontSize(16).fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary')).wordBreak(WordBreak.BREAK_ALL)
        Row({ space: 8 }) {
          Text(hit.direction === 'up' ? '↑ 上传' : '↓ 下载').fontSize(13)
            .fontColor($r('app.color.reading_accent'))
          Text(transferSize(hit.bytes)).fontSize(12).fontColor($r('app.color.reading_secondary'))
          Blank()
          Text(transferTime(hit.at)).fontSize(12).fontColor($r('app.color.reading_secondary'))
        }.width('100%')
      }.width('100%').alignItems(HorizontalAlign.Start).padding(14).borderRadius(16)
      .accessibilityGroup(true)
    }
  }

  build() {
    SettingsPage({ title: '访问记录', bottom: this.safeBottom, onBack: () => {
      if (this.onExit) this.onExit();
      else HMRouterMgr.pop();
    } }) {
      Column() {
        GlassCard({ cardWidth: '92%' }) {
          Row({ space: 8 }) {
            Text('仅保留最近 200 次成功的文件传输').fontSize(13)
              .fontColor($r('app.color.reading_secondary')).layoutWeight(1)
            Button('清空').height(36).fontSize(14).fontColor($r('app.color.reading_accent'))
              .backgroundColor($r('sys.color.background_primary')).enabled(this.hits.length > 0)
              .onClick(() => { this.confirmClear(); })
          }.padding(12).width('100%')
        }
      }.margin({ bottom: 12 })
      if (this.hits.length === 0) {
        Column() {
          GlassCard({ cardWidth: 'auto' }) {
            Text('暂无访问记录').fontSize(16).fontColor($r('sys.color.font_primary'))
              .padding(16)
          }
        }.margin({ top: 64 })
      } else {
        List({ space: 8 }) {
          ForEach(this.hits, (hit: WebHit, index: number) => {
            ListItem() { this.record(hit) }
          }, (hit: WebHit, index: number) => `${hit.at}:${hit.direction}:${hit.path}:${hit.bytes}:${index}`)
        }.layoutWeight(1).width('100%').padding({ left: 16, right: 16, bottom: 12 })
      }
    }
  }
}
