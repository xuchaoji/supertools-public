import { common } from '@kit.AbilityKit';
import { AppUtil } from '@pura/harmony-utils';
import { SafeArea } from '../utils/SafeArea';
import { CpamcClient, cpamcBase, CredentialRow } from '../utils/CpamcClient';

@Entry
@Component
struct CpamcPage {
  @State private address: string = '';
  @State private secret: string = '';
  @State private online: boolean = false;
  @State private busy: boolean = false;
  @State private warning: string = '';
  @State private rows: CredentialRow[] = [];
  @State private query: string = '';
  @State private filter: number = 0;
  @State private expanded: string = '';
  @State private modelText: string = '';
  @State private limit: number = 30;
  private client?: CpamcClient;

  aboutToDisappear(): void {
    this.disconnect();
  }

  private disconnect(): void {
    const previous = this.client;
    this.client = undefined;
    this.busy = false;
    this.online = false;
    this.secret = '';
    this.warning = '';
    this.rows = [];
    this.filter = 0;
    this.query = '';
    this.expanded = '';
    this.modelText = '';
    previous?.close();
  }

  private async reload(change?: CredentialRow): Promise<void> {
    if (this.busy) return;
    if (!this.client) {
      const base = cpamcBase(this.address);
      if (!base || !/^[!-~]+$/.test(this.secret.trim())) {
        this.warning = '请输入 HTTPS 地址或本机隧道地址，并填写管理密钥。';
        return;
      }
      this.address = base;
      this.client = new CpamcClient(base, this.secret.trim());
      this.secret = '';
    }
    const active = this.client;
    this.busy = true;
    this.warning = '';
    this.expanded = '';
    this.modelText = '';
    try {
      if (change) await active.toggle(change);
      if (this.client !== active) return;
      const data = await active.list();
      if (this.client !== active) return;
      this.rows = data;
      this.online = true;
      this.limit = 30;
    } catch (e) {
      if (this.client !== active) return;
      if (!this.online) this.disconnect();
      this.warning = (change ? '状态待核对，请刷新后再操作。' : '') + (e as Error).message;
      if (change) this.rows = [];
    } finally {
      if (this.client === active) this.busy = false;
    }
  }

  private async showModels(row: CredentialRow): Promise<void> {
    const active = this.client;
    if (!active || this.busy) return;
    const id = JSON.stringify([row.name, row.index]);
    if (this.expanded === id) {
      this.expanded = '';
      return;
    }
    this.warning = '';
    this.busy = true;
    try {
      const ids = await active.models(row.name);
      if (this.client !== active) return;
      this.modelText = ids.length ? ids.join('\n') : '暂无已注册模型';
      this.expanded = id;
    } catch (e) {
      if (this.client === active) this.warning = (e as Error).message;
    } finally {
      if (this.client === active) this.busy = false;
    }
  }

  private confirmChange(row: CredentialRow): void {
    const action = row.disabled ? '启用' : '停用';
    const active = this.client;
    this.getUIContext().showAlertDialog({
      title: `${action}凭据？`, message: `${this.address}\n${row.name}\n更改将直接影响服务器的请求分配。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: action, action: () => {
        if (active && active === this.client) this.reload(row);
      } }
    });
  }

  private async openPanel(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      await context.startAbility({ action: 'ohos.want.action.viewData', uri: this.address + '/management.html' });
    } catch {
      this.warning = '未能启动浏览器。';
    }
  }

  private filtered(): CredentialRow[] {
    const q = this.query.trim().toLowerCase();
    return this.rows.filter((r: CredentialRow) => (this.filter === 0 || (this.filter === 1 ? r.issue : r.disabled)) &&
      `${r.name} ${r.provider}`.toLowerCase().includes(q));
  }

  @Builder
  private metric(title: string, count: number, id: number) {
    Column({ space: 4 }) {
      Text(`${count}`).fontSize(24).fontWeight(FontWeight.Bold)
        .fontColor(this.filter === id ? Color.White : $r('sys.color.font_primary'))
      Text(title).fontSize(13).fontColor(this.filter === id ? Color.White : $r('sys.color.font_secondary'))
    }.layoutWeight(1).padding(12).borderRadius(16)
    .backgroundColor(this.filter === id ? '#1465BC' : $r('sys.color.comp_background_primary'))
    .onClick(() => { this.filter = id; this.limit = 30; })
  }

  @Builder
  private credential(row: CredentialRow) {
    Column({ space: 8 }) {
      Text(row.name).fontSize(16).fontWeight(FontWeight.Medium).wordBreak(WordBreak.BREAK_ALL)
      Text(`${row.provider}  ·  ${row.disabled ? '已停用' : row.issue ? '异常 / 暂不可用' : row.status}`)
        .fontSize(14).fontColor(row.issue ? '#D46A12' : $r('sys.color.font_secondary'))
      Row({ space: 10 }) {
        Button(this.expanded === JSON.stringify([row.name, row.index]) ? '收起' : '查看模型')
          .buttonStyle(ButtonStyleMode.TEXTUAL).fontSize(14).onClick(() => this.showModels(row))
        Blank()
        Button(row.disabled ? '启用' : '停用').buttonStyle(ButtonStyleMode.NORMAL).fontSize(14)
          .onClick(() => this.confirmChange(row))
      }.width('100%').enabled(!this.busy)
      if (this.expanded === JSON.stringify([row.name, row.index])) {
        Divider()
        Text(this.modelText).fontSize(14).lineHeight(23).copyOption(CopyOptions.InApp)
      }
    }.alignItems(HorizontalAlign.Start).padding(16).width('100%').borderRadius(18)
    .backgroundColor($r('sys.color.comp_background_primary'))
  }

  build() {
    Column() {
      Row({ space: 10 }) {
        Button('返回').buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => this.getUIContext().getRouter().back())
        Text('CPAMC').fontSize(22).fontWeight(FontWeight.Bold)
        Blank()
        if (this.online || this.busy) {
          Button(this.online ? '断开' : '取消').buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => this.disconnect())
        }
      }.width('100%').padding(8)
      if (this.busy) {
        Row({ space: 8 }) {
          LoadingProgress().width(20).height(20)
          Text('正在请求…').fontSize(13)
        }
      }
      if (this.warning) {
        Text(this.warning).fontSize(14).fontColor($r('sys.color.font_primary')).padding(12).backgroundColor('#28FF9400')
      }
      Scroll() {
        Column({ space: 14 }) {
          if (!this.online) {
            Column({ space: 16 }) {
              Text('连接 CLIProxyAPI').fontSize(21).fontWeight(FontWeight.Bold)
              Text('管理接口 v8 · 请仅连接可信服务器').fontSize(14).fontColor($r('sys.color.font_secondary'))
              TextInput({ placeholder: 'https://example.com', text: this.address })
                .onChange((v: string) => { this.address = v; })
              TextInput({ placeholder: '管理密钥（不是客户端 API Key）', text: this.secret })
                .type(InputType.Password).enableAutoFill(false).onChange((v: string) => { this.secret = v; })
              Button('连接并读取凭据').width('100%').onClick(() => this.reload())
              Text('仅本次连接使用密钥，退出页面后清除。若管理接口仅本机开放，先建立 SSH 隧道，再填写 http://127.0.0.1:8317。')
                .fontSize(14).lineHeight(22).fontColor($r('sys.color.font_secondary'))
            }.alignItems(HorizontalAlign.Start).width('100%').padding(20).borderRadius(20)
            .backgroundColor($r('sys.color.comp_background_primary')).enabled(!this.busy)
          } else {
            Row() {
              Text(this.address).layoutWeight(1).fontSize(15).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              Button('刷新').enabled(!this.busy).onClick(() => this.reload())
            }.width('100%')
            Row({ space: 8 }) {
              this.metric('全部凭据', this.rows.length, 0)
              this.metric('异常', this.rows.filter((r: CredentialRow) => r.issue).length, 1)
              this.metric('已停用', this.rows.filter((r: CredentialRow) => r.disabled).length, 2)
            }.width('100%')
            Button('浏览器打开完整面板（单独登录）').buttonStyle(ButtonStyleMode.TEXTUAL).onClick(() => this.openPanel())
            Search({ placeholder: '搜索凭据名称或提供商', value: this.query })
              .onChange((v: string) => { this.query = v; this.limit = 30; })
            if (!this.filtered().length && !this.warning) {
              Text(this.rows.length ? '没有匹配项' : '当前没有凭据').padding(24)
            }
            ForEach(this.filtered().slice(0, this.limit), (row: CredentialRow) => {
              this.credential(row)
            }, (row: CredentialRow, i: number) => JSON.stringify([i, row]))
            if (this.filtered().length > this.limit) {
              Button('加载更多').onClick(() => { this.limit += 30; })
            }
          }
        }.width('100%').constraintSize({ maxWidth: 620 }).padding(16)
      }.align(Alignment.Top).width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('sys.color.background_primary'))
    .padding({ top: `${AppUtil.getStatusBarHeight()}px`, bottom: SafeArea.bottom() })
  }
}
