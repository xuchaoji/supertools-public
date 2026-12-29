import { common } from '@kit.AbilityKit';
import { GlassButton } from '../components/GlassButton';
import { GlassCard } from '../components/GlassCard';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { Toast } from '../utils/Toast';
import { ToolLayout } from '../utils/ToolLayout';
import { pickPrivateKey, privateKeyText, savedConnection, SshConnect, SshHost, SshStore } from './SshStore';

@ComponentV2
export struct SshHosts {
  @Param reconnect: SshConnect | null = null;
  @Event onConnect: (config: SshConnect) => void = () => {};
  @Local rows: SshHost[] = [];
  @Local searchText: string = '';
  @Local busy: boolean = false;
  @Local loadFailed: boolean = false;
  @Local editing: boolean = false;
  @Local original: SshHost | null = null;
  @Local nickname: string = '';
  @Local address: string = '';
  @Local portText: string = '22';
  @Local username: string = '';
  @Local useKey: boolean = false;
  @Local keyText: string = '';
  @Local password: string = '';
  @Local remember: boolean = false;
  @Local keep: boolean = false;
  private store: SshStore | null = null;
  private active: boolean = false;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    this.active = true;
    this.openInitial();
  }

  private async openInitial(): Promise<void> {
    await this.reload();
    const target = this.reconnect;
    if (!this.active || !target) return;
    const matches = this.rows.filter((row: SshHost) => row.host === target.host &&
      row.port === target.port && row.user === target.user);
    const match = matches.length === 1 ? matches[0] : matches.find((row: SshHost) => row.label === target.label);
    if (match) {
      this.edit(match);
    } else {
      this.edit(null);
      this.nickname = target.label;
      this.address = target.host;
      this.portText = target.port.toString();
      this.username = target.user;
    }
  }

  aboutToDisappear(): void {
    this.active = false;
    this.clearCredentials();
  }

  private async reload(): Promise<void> {
    this.busy = true;
    try {
      this.store = await SshStore.open(this.getUIContext().getHostContext() as common.UIAbilityContext);
      const rows = await this.store.list();
      if (this.active) {
        this.rows = rows;
        this.loadFailed = false;
      }
    } catch (_) {
      if (this.active) this.loadFailed = true;
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private filtered(): SshHost[] {
    const query = this.searchText.trim().toLowerCase();
    return this.rows.filter((r: SshHost) => `${r.label} ${r.user}@${r.host}:${r.port}`.toLowerCase().includes(query));
  }

  private clearCredentials(): void {
    this.keyText = '';
    this.password = '';
    this.remember = false;
    this.keep = false;
  }

  private edit(row: SshHost | null): void {
    this.clearCredentials();
    this.original = row;
    this.nickname = row ? row.label : '';
    this.address = row ? row.host : '';
    this.portText = row ? row.port.toString() : '22';
    this.username = row ? row.user : '';
    this.useKey = row ? row.useKey : false;
    this.keep = row !== null && row.parts > 0;
    this.remember = this.keep;
    this.editing = true;
    this.scroller.scrollEdge(Edge.Top);
  }

  private closeEditor(): void {
    this.clearCredentials();
    this.original = null;
    this.editing = false;
    this.scroller.scrollEdge(Edge.Top);
  }

  private async connectRow(row: SshHost): Promise<void> {
    if (this.busy) return;
    if (!row.parts) {
      this.edit(row);
      return;
    }
    this.busy = true;
    let config: SshConnect;
    try {
      config = await savedConnection(row);
    } catch (_) {
      if (this.active) {
        this.edit(row);
        this.clearCredentials();
        Toast.show('无法读取凭据，请解锁设备或重新输入');
      }
      return;
    } finally {
      if (this.active) this.busy = false;
    }
    if (this.active) {
      this.closeEditor();
      this.onConnect(config);
    }
  }

  private async importKey(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      const key = await pickPrivateKey(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (this.active && key) this.keyText = key;
    } catch (_) {
      if (this.active) Toast.show('请选择 32 KiB 以内的 OpenSSH 或 PEM 私钥文件');
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private async submit(save: boolean): Promise<void> {
    if (this.busy) return;
    const host = this.address.trim().replace(/^\[([^\]]+:[^\]]*)\]$/, '$1');
    const port = Number(this.portText);
    const user = this.username.trim();
    if (!host || /[\s\x00-\x1f/@?#\\\[\]]/.test(host) || (host.includes(':') && host.split(':').length < 3)) {
      Toast.show('请输入域名或 IP 地址，端口请单独填写');
      return;
    }
    if (!/^\d{1,5}$/.test(this.portText) || port < 1 || port > 65535) {
      Toast.show('端口范围为 1–65535');
      return;
    }
    if (!user || user.includes('\0')) {
      Toast.show('请输入用户名');
      return;
    }
    const key = this.useKey ? privateKeyText(this.keyText) : '';
    if (!this.keep && (!save || this.remember) && (this.useKey ? !key : !this.password)) {
      Toast.show(this.useKey ? '请导入或粘贴完整私钥' : '请输入密码');
      return;
    }
    if (this.password.includes('\0')) {
      Toast.show('密码或口令不能包含空字符');
      return;
    }
    const config: SshConnect = { host: host, port: port, user: user, password: this.password,
      key: key, label: this.nickname.trim() };
    if (!save) {
      if (this.keep && this.original) {
        await this.connectRow(this.original);
      } else {
        this.closeEditor();
        this.onConnect(config);
      }
      return;
    }
    if (!this.store || this.loadFailed) {
      Toast.show('主机列表不可用，请返回重试');
      return;
    }
    this.busy = true;
    try {
      const remembered = this.remember;
      await this.store.save(this.original, config, this.useKey, remembered, this.keep);
      if (!this.active) return;
      this.searchText = '';
      this.closeEditor();
      Toast.show(remembered ? '已保存主机和凭据' : '已保存主机，未保留凭据');
      await this.reload();
    } catch (_) {
      if (this.active) Toast.show('保存失败，请解锁设备并检查存储空间');
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private async removeRow(row: SshHost): Promise<void> {
    if (this.busy || !this.store || !this.active) return;
    this.busy = true;
    try {
      await this.store.remove(row);
      if (!this.active) return;
      this.closeEditor();
      await this.reload();
    } catch (_) {
      if (this.active) Toast.show('删除失败，请解锁设备后重试');
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private confirmRemoval(): void {
    const row = this.original;
    if (!row) return;
    this.getUIContext().showAlertDialog({ title: '删除主机？',
      message: `将移除 ${row.user}@${row.host}:${row.port} 的这条记录和已保存的登录凭据。`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => { this.removeRow(row); } }
    });
  }

  @Builder
  heading(title: string) {
    Text(title).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('sys.color.font_primary'))
  }

  @Builder
  hint(message: string) {
    Text(message).width('100%').fontSize(13).fontColor($r('sys.color.font_secondary'))
  }

  @Builder
  hostList() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row({ space: 8 }) {
          Text(`我的主机 · ${this.rows.length}`).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
          Blank()
          GlassButton({ label: '＋ 快速连接', bgColor: $r('sys.color.comp_background_emphasize'),
            textColor: $r('sys.color.font_on_primary'), strokeWidth: 0, padX: 14,
            onAction: () => { this.edit(null); } })
        }.width('100%')
        if (this.loadFailed) {
          GlassButton({ label: '读取失败，点击重试', onAction: () => { this.reload(); } })
        } else if (this.rows.length > 0) {
          TextInput({ text: this.searchText, placeholder: '搜索名称、地址或用户名' })
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .cancelButton({ style: CancelButtonStyle.INPUT }).onChange((v: string) => { this.searchText = v; })
          if (this.filtered().length === 0) {
            this.hint('没有匹配的主机')
          }
        } else if (!this.busy) {
          this.hint('从快速连接开始。可以仅连接一次，也可以保存常用主机。')
        }
      }.padding(ToolLayout.card).width('100%')
    }
    if (!this.loadFailed) {
      ForEach(this.filtered(), (row: SshHost) => {
        GlassCard() {
          Column({ space: 6 }) {
            Text(row.label || row.host).fontSize(16).fontWeight(FontWeight.Medium).maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('sys.color.font_primary')).width('100%')
            this.hint(`${row.user}@${row.host.includes(':') ? '[' + row.host + ']' : row.host}:${row.port}`)
            Row({ space: 8 }) {
              Text(`${row.useKey ? '私钥' : '密码'} · ${row.parts ? '已记住' : '未保存'}`)
                .fontSize(12).fontColor($r('sys.color.font_secondary')).layoutWeight(1)
              GlassButton({ label: '编辑', padX: 12, btnHeight: 36, onAction: () => { this.edit(row); } })
              GlassButton({ label: '连接', padX: 12, btnHeight: 36, bgColor: $r('sys.color.comp_background_emphasize'),
                textColor: $r('sys.color.font_on_primary'), strokeWidth: 0, onAction: () => { this.connectRow(row); } })
            }.width('100%')
          }.padding(ToolLayout.card).width('100%')
        }
      }, (row: SshHost) => JSON.stringify(row))
    }
  }

  @Builder
  destination() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row() {
          this.heading(this.original ? '编辑主机' : '快速连接')
          Blank()
          GlassButton({ label: '取消', padX: 12, btnHeight: 34, onAction: () => { this.closeEditor(); } })
        }.width('100%')
        TextInput({ text: this.nickname, placeholder: '主机名称（选填）' }).maxLength(64)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
          .onChange((v: string) => { this.nickname = v; })
        Row({ space: 8 }) {
          TextInput({ text: this.address, placeholder: '域名或 IP 地址' }).maxLength(255).layoutWeight(1)
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .onChange((v: string) => { this.address = v; this.clearCredentials(); })
          TextInput({ text: this.portText, placeholder: '端口' }).type(InputType.Number).maxLength(5).width(90)
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .onChange((v: string) => { this.portText = v; this.clearCredentials(); })
        }.width('100%')
        TextInput({ text: this.username, placeholder: '用户名' }).maxLength(128).enableAutoFill(false)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
          .onChange((v: string) => { this.username = v; this.clearCredentials(); })
      }.padding(ToolLayout.card).width('100%')
    }
  }

  @Builder
  credentials() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row() {
          this.heading('身份验证')
          Blank()
          Text('使用私钥').fontSize(14).fontColor($r('sys.color.font_primary'))
          Toggle({ type: ToggleType.Switch, isOn: this.useKey })
            .onChange((v: boolean) => { this.useKey = v; this.clearCredentials(); })
        }.width('100%')
        if (this.keep) {
          this.hint(this.useKey ? '将使用本机已保存的私钥和口令。' : '将使用本机已保存的密码。')
          GlassButton({ label: '更换或移除凭据', fillWidth: true, onAction: () => { this.clearCredentials(); } })
            .width('100%')
        } else {
          if (this.useKey) {
            Row({ space: 8 }) {
              GlassButton({ label: '从文件导入', padX: 12, onAction: () => { this.importKey(); } })
              if (this.keyText.length > 0) {
                GlassButton({ label: '移除私钥', padX: 12, onAction: () => { this.keyText = ''; } })
              }
            }.width('100%')
            if (this.keyText.length > 0) {
              this.hint('已载入私钥 · 内容已隐藏')
            } else {
              TextArea({ placeholder: '或长按此处粘贴完整私钥（OpenSSH / PEM）' })
                .height(76).fontSize(14).enableAutoFill(false).backgroundColor(ImmersiveStyles.inputBg())
                .borderRadius(ImmersiveStyles.inputRadius()).padding(ToolLayout.field)
                .onPaste((value, event) => {
                  event?.preventDefault?.();
                  this.keyText = privateKeyText(value);
                  if (!this.keyText) Toast.show('请粘贴完整的 OpenSSH 或 PEM 私钥，最大 32 KiB');
                })
            }
          }
          TextInput({ text: this.password, placeholder: this.useKey ? '私钥口令（未加密可留空）' : '登录密码' })
            .type(InputType.Password).enableAutoFill(false).maxLength(2048)
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .onChange((v: string) => { this.password = v; })
          Row() {
            Text(this.useKey ? '记住私钥和口令' : '记住密码').fontSize(14).fontColor($r('sys.color.font_primary'))
            Blank()
            Toggle({ type: ToggleType.Switch, isOn: this.remember }).onChange((v: boolean) => { this.remember = v; })
          }.width('100%')
        }
        Text(this.remember ? '保存时使用本机安全存储，解锁后可用，不同步。' :
          (this.original && this.original.parts ? '保存时将删除原有登录凭据。' : '保存时仅记录主机信息，不保存登录凭据。'))
          .width('100%').fontSize(13).fontColor($r('sys.color.font_secondary'))
        Row({ space: 10 }) {
          GlassButton({ label: '保存主机', fillWidth: true, isEnabled: !this.loadFailed,
            onAction: () => { this.submit(true); } }).layoutWeight(1)
          GlassButton({ label: '仅连接', fillWidth: true, bgColor: $r('sys.color.comp_background_emphasize'),
            textColor: $r('sys.color.font_on_primary'), strokeWidth: 0,
            onAction: () => { this.submit(false); } }).layoutWeight(1)
        }.width('100%')
        if (this.original) {
          GlassButton({ label: '删除主机', textColor: $r('sys.color.ohos_id_color_warning'), fillWidth: true,
            onAction: () => { this.confirmRemoval(); } }).width('100%')
        }
      }.width('100%').padding(ToolLayout.card)
    }
  }

  build() {
    Scroll(this.scroller) {
      Column({ space: ToolLayout.gap }) {
        if (this.editing) {
          this.destination()
          this.credentials()
        } else {
          this.hostList()
        }
      }.width('100%').constraintSize({ maxWidth: 800 }).padding(ToolLayout.scrollArea()).enabled(!this.busy)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
  }
}
