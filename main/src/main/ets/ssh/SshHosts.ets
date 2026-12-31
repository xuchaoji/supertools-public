import { common } from '@kit.AbilityKit';
import { GlassButton } from '../components/GlassButton';
import { GlassCard } from '../components/GlassCard';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { Toast } from '../utils/Toast';
import { ToolLayout } from '../utils/ToolLayout';
import { SshSession } from './SshSession';
import { pickPrivateKey, privateKeyText, SshConnect, SshHost, SshIdentity, SshStore } from './SshStore';

@ComponentV2
export struct SshHosts {
  @Param reconnect: SshConnect | null = null;
  @Param gateways: SshSession[] = [];
  @Local jumpId: number = -1;
  @Event bindBack: (handler: (() => boolean) | null) => void = () => {};
  @Event onConnect: (config: SshConnect) => void = () => {};
  @Local rows: SshHost[] = [];
  @Local identities: SshIdentity[] = [];
  @Local identityMode: boolean = false;
  @Local identity: SshIdentity | null = null;
  @Local groupName: string = '';
  @Local groupFilter: string = '';
  @Local viewMode: string = '全部';
  @Local searchText: string = '';
  @Local busy: boolean = false;
  @Local loadFailed: boolean = false;
  @Local editing: boolean = false;
  @Local filesOnly: boolean = false;
  @Local proxyKind: number = 0;
  @Local proxyHost: string = '';
  @Local proxyPort: string = '';
  @Local proxyUser: string = '';
  @Local proxyPassword: string = '';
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
    this.bindBack(() => this.backToHosts());
    this.openInitial();
  }

  private backToHosts(): boolean {
    if (!this.editing && !this.identityMode) return false;
    if (this.busy) return true;
    this.closeEditor();
    this.identityMode = false;
    return true;
  }

  private async openInitial(): Promise<void> {
    await this.reload();
    const target = this.reconnect;
    if (!this.active || !target) return;
    const matches = this.rows.filter((row: SshHost) => row.host === target.host &&
      row.port === target.port && row.user === target.user);
    const match = target.hostId ? matches.find((row: SshHost) => row.id === target.hostId) :
      (matches.length === 1 ? matches[0] : matches.find((row: SshHost) => row.label === target.label));
    if (match) {
      this.edit(match, target.filesOnly === true);
    } else {
      this.edit(null, target.filesOnly === true);
      this.nickname = target.label;
      this.address = target.host;
      this.portText = target.port.toString();
      this.username = target.user;
    }
    this.proxyKind = target.proxyKind || 0;
    this.jumpId = target.jumpId || -1;
    this.proxyHost = target.proxyHost || '';
    this.proxyPort = target.proxyPort ? target.proxyPort.toString() : '';
  }

  aboutToDisappear(): void {
    this.proxyPassword = '';
    this.proxyUser = '';
    this.active = false;
    this.bindBack(null);
    this.clearCredentials();
  }

  private async reload(): Promise<void> {
    this.busy = true;
    try {
      this.store = await SshStore.open(this.getUIContext().getHostContext() as common.UIAbilityContext);
      const rows = await this.store.list();
      const identities = await this.store.identities();
      if (this.active) {
        this.rows = rows;
        this.identities = identities;
        if (this.groupFilter && !this.groups().includes(this.groupFilter)) this.groupFilter = '';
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
    const rows = this.rows.filter((r: SshHost) => (!this.groupFilter || r.group === this.groupFilter) &&
      (this.viewMode !== '收藏' || !!r.favorite) && (this.viewMode !== '最近' || !!r.lastConnected) &&
      `${r.label} ${r.user}@${r.host}:${r.port} ${r.group || ''} ${this.identityName(r)}`.toLowerCase().includes(query));
    if (this.viewMode === '最近') rows.sort((a: SshHost, b: SshHost) => (b.lastConnected || 0) - (a.lastConnected || 0));
    return rows;
  }

  private groups(): string[] {
    const groups = new Set<string>();
    for (const row of this.rows) {
      if (row.group) groups.add(row.group);
    }
    return Array.from(groups).sort();
  }

  private identityName(row: SshHost): string {
    if (!row.identityId) return '';
    return this.identities.find((item: SshIdentity) => item.id === row.identityId)?.label || '身份不可用';
  }

  private boundNames(row: SshIdentity): string[] {
    return this.rows.filter((host: SshHost) => host.identityId === row.id).map((host: SshHost) => host.label || host.host);
  }

  private async favorite(row: SshHost): Promise<void> {
    if (!this.store || this.busy) return;
    this.busy = true;
    try {
      await this.store.toggleFavorite(row);
      if (this.active) await this.reload();
    } catch (_) {
      if (this.active) Toast.show('收藏更新失败，请刷新后重试');
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private clearCredentials(): void {
    this.keyText = '';
    this.password = '';
    this.remember = false;
    this.keep = false;
    if (!this.identityMode) this.identity = null;
  }

  private edit(row: SshHost | null, filesOnly: boolean = false): void {
    this.filesOnly = filesOnly;
    this.proxyKind = 0;
    this.jumpId = -1;
    this.proxyHost = '';
    this.proxyPort = '';
    this.proxyUser = '';
    this.proxyPassword = '';
    this.identityMode = false;
    this.clearCredentials();
    this.groupName = row ? row.group || '' : this.groupFilter;
    if (row && row.identityId) this.identity = this.identities.find((item: SshIdentity) => item.id === row.identityId) || null;
    this.original = row;
    this.nickname = row ? row.label : '';
    this.address = row ? row.host : '';
    this.portText = row ? row.port.toString() : '22';
    this.username = row ? row.user : '';
    this.useKey = row ? row.useKey : false;
    this.keep = row !== null && row.parts > 0 && (!row.identityId || !!this.identity);
    this.remember = this.keep;
    this.editing = true;
    this.scroller.scrollEdge(Edge.Top);
  }

  private closeEditor(): void {
    this.clearCredentials();
    this.identity = null;
    this.original = null;
    this.editing = false;
    this.scroller.scrollEdge(Edge.Top);
  }

  private async connectRow(row: SshHost, filesOnly: boolean = false, via?: SshConnect): Promise<void> {
    if (this.busy || !this.store) return;
    if (!row.parts) {
      this.edit(row, filesOnly);
      return;
    }
    this.busy = true;
    let config: SshConnect;
    try {
      config = await this.store.savedConnection(row);
      config.filesOnly = filesOnly;
      config.proxyKind = via?.proxyKind;
      config.jumpId = via?.jumpId;
      config.proxyHost = via?.proxyHost;
      config.proxyPort = via?.proxyPort;
      config.proxyUser = via?.proxyUser;
      config.proxyPassword = via?.proxyPassword;
    } catch (_) {
      if (this.active) {
        this.edit(row, filesOnly);
        this.proxyKind = via?.proxyKind || 0;
        this.jumpId = via?.jumpId || -1;
        this.proxyHost = via?.proxyHost || '';
        this.proxyPort = via?.proxyPort ? via.proxyPort.toString() : '';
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

  private editIdentity(item: SshIdentity | null): void {
    this.clearCredentials();
    this.original = null;
    this.identity = item;
    this.keep = !!item;
    this.nickname = item ? item.label : '';
    this.username = item ? item.user : '';
    this.useKey = item ? item.useKey : false;
    this.editing = true;
    this.scroller.scrollEdge(Edge.Top);
  }

  private chooseIdentity(item: SshIdentity): void {
    this.clearCredentials();
    this.identity = item;
    this.username = item.user;
    this.useKey = item.useKey;
    this.remember = true;
  }

  private async updateIdentity(remove: boolean): Promise<void> {
    if (this.busy || !this.store || !this.active) return;
    const item = this.identity;
    const name = this.nickname.trim();
    const user = this.username.trim();
    const key = this.useKey ? privateKeyText(this.keyText) : '';
    if (!remove) {
      if (!name || !user || /[\x00-\x1f\x7f]/.test(name + user) || this.password.includes('\0')) {
        Toast.show('请输入有效的身份名称、用户名和凭据');
        return;
      }
      if (this.identities.some((i: SshIdentity) => i.label === name && i.id !== item?.id)) {
        Toast.show('这个身份名称已被使用');
        return;
      }
      if (!this.keep && (this.useKey ? !key : !this.password)) {
        Toast.show(this.useKey ? '请导入或粘贴完整私钥' : '请输入密码');
        return;
      }
    }
    this.busy = true;
    try {
      if (remove && item) await this.store.removeIdentity(item);
      else await this.store.saveIdentity(item, name, user, this.useKey, key, this.password, this.keep);
      if (!this.active) return;
      this.closeEditor();
      Toast.show(remove ? '已删除身份' : '已安全保存身份');
      await this.reload();
    } catch (_) {
      if (this.active) Toast.show(remove ? '删除失败，请检查是否仍有主机绑定并解锁设备' : '身份保存失败，请解锁设备或刷新后重试');
    } finally {
      if (this.active) this.busy = false;
    }
  }

  private confirmIdentityChange(remove: boolean): void {
    const item = this.identity;
    const names = item ? this.boundNames(item) : [];
    if (remove && names.length) {
      Toast.show('请先编辑关联主机，解除身份并保存');
      return;
    }
    if (!remove && (!names.length || this.keep)) {
      this.updateIdentity(false);
      return;
    }
    this.getUIContext().showAlertDialog({ title: remove ? '删除身份？' : '更换共享凭据？',
      message: remove ? `将移除「${this.nickname}」和保存在本机的凭据。` :
        `下次连接时，${names.length} 台主机将使用新凭据：${names.join('、')}`,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: remove ? '删除' : '更换', action: () => { this.updateIdentity(remove); } }
    });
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
    if (!host || /[\s\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069/@?#\\\[\]]/.test(host) || (host.includes(':') && host.split(':').length < 3)) {
      Toast.show('请输入域名或 IP 地址，端口请单独填写');
      return;
    }
    if (!/^\d{1,5}$/.test(this.portText) || port < 1 || port > 65535) {
      Toast.show('端口范围为 1–65535');
      return;
    }
    if (!user || /[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(user)) {
      Toast.show('请输入用户名');
      return;
    }
    const key = this.useKey ? privateKeyText(this.keyText) : '';
    if (!this.identity && !this.keep && (this.useKey ? (!save || this.remember) && !key : save && this.remember && !this.password)) {
      Toast.show(this.useKey ? '请导入或粘贴完整私钥' : '请输入密码');
      return;
    }
    if (this.password.includes('\0')) {
      Toast.show('密码或口令不能包含空字符');
      return;
    }
    const config: SshConnect = { host: host, port: port, user: user, password: this.password,
      key: key, label: this.nickname.trim() };
    if (!save) config.filesOnly = this.filesOnly;
    if (!save && this.proxyKind === 3) {
      if (!this.gateways.some((g: SshSession) => g.id === this.jumpId && g.state === 'ready')) {
        Toast.show('请先建立 SSH 终端连接，并选择在线跳板');
        return;
      }
      config.proxyKind = 3;
      config.jumpId = this.jumpId;
    } else if (!save && this.proxyKind) {
      const proxy = this.proxyHost.trim();
      const viaPort = Number(this.proxyPort);
      if (!/^[A-Za-z0-9._:-]{1,253}$/.test(proxy) || !/^\d{1,5}$/.test(this.proxyPort) || viaPort < 1 || viaPort > 65535) {
        Toast.show('请输入有效的代理地址和端口');
        return;
      }
      config.proxyKind = this.proxyKind;
      config.proxyHost = proxy;
      config.proxyPort = viaPort;
      if (this.proxyUser || this.proxyPassword) {
        if (!this.proxyUser || !this.proxyPassword || /[:\x00-\x1f]/.test(this.proxyUser) || /[\x00-\x1f]/.test(this.proxyPassword)) {
          Toast.show('代理账号和密码须同时填写，账号不能含冒号');
          return;
        }
        config.proxyUser = this.proxyUser;
        config.proxyPassword = this.proxyPassword;
      }
    }
    const old = this.original;
    if (old && old.host === host && old.port === port && old.user === user) config.hostId = old.id;
    const identity = this.identity;
    if (identity && !this.keep) {
      const destination = `${host.includes(':') ? '[' + host + ']' : host}:${port}`;
      this.getUIContext().showAlertDialog({ title: save ? '绑定身份到此主机？' : '仅本次使用身份？',
        message: `目标：${destination}\n用户：${user}\n身份：${identity.label}\n${save ? '以后连接此目标将使用该身份。' : '不会保存新的绑定。'}请核对地址与用户。`,
        primaryButton: { value: '取消', action: () => {} },
        secondaryButton: { value: save ? '确认绑定' : '确认连接', action: () => { this.finishSubmit(config, save, identity); } }
      });
      return;
    }
    await this.finishSubmit(config, save, identity);
  }

  private async finishSubmit(config: SshConnect, save: boolean, identity: SshIdentity | null): Promise<void> {
    if (!this.active || this.busy || this.identity !== identity) return;
    if (!save) {
      if (this.keep && this.original) {
        await this.connectRow(this.original, config.filesOnly === true, config);
      } else {
        if (identity && this.store) {
          this.busy = true;
          try {
            config = await this.store.useIdentity(identity, config);
          } catch (_) {
            if (this.active) Toast.show('无法读取身份，请解锁设备或刷新后重试');
            return;
          } finally {
            if (this.active) this.busy = false;
          }
          if (!this.active) return;
        }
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
      await this.store.save(this.original, config, this.useKey, remembered, this.keep, this.groupName.trim(), identity);
      if (!this.active) return;
      this.searchText = '';
      this.viewMode = '全部';
      this.groupFilter = '';
      this.closeEditor();
      Toast.show(identity ? '已保存主机和身份绑定' : (remembered ? '已保存主机和凭据' : '已保存主机，未保留凭据'));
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
      message: `将移除 ${row.user}@${row.host}:${row.port} 的记录${row.identityId ? '和绑定，保留共享身份。' : '和已保存的登录凭据。'}`,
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
  groupsBar(editor: boolean) {
    Scroll() {
      Row({ space: 6 }) {
        ForEach([''].concat(this.groups()), (name: string) => {
          GlassButton({ label: name || (editor ? '不分组' : '所有分组'), btnHeight: 32, padX: 10,
            textColor: (editor ? this.groupName : this.groupFilter) === name ? $r('sys.color.font_emphasize') : $r('sys.color.font_secondary'),
            onAction: () => {
              if (editor) this.groupName = name;
              else this.groupFilter = name;
            } })
        }, (name: string) => `group:${name}`)
      }
    }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
  }

  @Builder
  hostList() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row({ space: 8 }) {
          Text(`主机 · ${this.rows.length}`).fontSize(16).fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary')).layoutWeight(1)
          GlassButton({ label: '身份', padX: 12, isEnabled: !this.loadFailed,
            onAction: () => { this.identityMode = true; this.scroller.scrollEdge(Edge.Top); } })
          GlassButton({ label: '＋ 快速连接', bgColor: $r('sys.color.comp_background_emphasize'),
            textColor: $r('sys.color.font_on_primary'), strokeWidth: 0, padX: 14,
            onAction: () => { this.edit(null); } })
        }.width('100%')
        if (this.loadFailed) {
          GlassButton({ label: '读取失败，点击重试', onAction: () => { this.reload(); } })
        } else if (this.rows.length > 0) {
          TextInput({ text: this.searchText, placeholder: '搜索主机、分组、用户名或身份' })
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .cancelButton({ style: CancelButtonStyle.INPUT }).onChange((v: string) => { this.searchText = v; })
          Row({ space: 8 }) {
            ForEach(['全部', '收藏', '最近'], (mode: string) => {
              GlassButton({ label: mode, fillWidth: true, btnHeight: 34,
                textColor: this.viewMode === mode ? $r('sys.color.font_on_primary') : $r('sys.color.font_primary'),
                bgColor: this.viewMode === mode ? $r('sys.color.comp_background_emphasize') : ImmersiveStyles.inputBg(),
                onAction: () => { this.viewMode = mode; } }).layoutWeight(1)
            })
          }.width('100%')
          if (this.groups().length) {
            this.groupsBar(false)
          }
          if (this.filtered().length === 0) {
            this.hint(this.viewMode === '最近' ? '这里会显示成功连接过的已保存主机。' : '没有匹配的主机')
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
            Row({ space: 8 }) {
              Text(row.label || row.host).fontSize(16).fontWeight(FontWeight.Medium).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor($r('sys.color.font_primary')).layoutWeight(1)
              GlassButton({ label: row.favorite ? '★ 已收藏' : '☆ 收藏', padX: 10, btnHeight: 32,
                textColor: row.favorite ? $r('sys.color.font_emphasize') : $r('sys.color.font_secondary'),
                onAction: () => { this.favorite(row); } })
            }.width('100%')
            this.hint(`${row.user}@${row.host.includes(':') ? '[' + row.host + ']' : row.host}:${row.port}`)
            if (row.group) {
              this.hint(`分组 · ${row.group}`)
            }
            if (row.lastConnected && this.viewMode === '最近') {
              this.hint(`上次连接 · ${new Date(row.lastConnected).toLocaleString()}`)
            }
            Text(row.identityId ? `身份 · ${this.identityName(row)}` : `${row.useKey ? '私钥' : '密码'} · ${row.parts ? '已记住' : '未保存'}`)
              .fontSize(12).fontColor($r('sys.color.font_secondary')).width('100%')
            Row({ space: 8 }) {
              GlassButton({ label: '编辑', padX: 12, btnHeight: 36, onAction: () => { this.edit(row); } })
              GlassButton({ label: 'SFTP 文件', fillWidth: true, padX: 4, btnHeight: 36,
                onAction: () => { this.connectRow(row, true); } }).layoutWeight(1)
              GlassButton({ label: 'SSH 终端', fillWidth: true, padX: 4, btnHeight: 36, bgColor: $r('sys.color.comp_background_emphasize'),
                textColor: $r('sys.color.font_on_primary'), strokeWidth: 0, onAction: () => { this.connectRow(row); } }).layoutWeight(1)
            }.width('100%')
          }.padding(ToolLayout.card).width('100%')
        }
      }, (row: SshHost) => `${this.viewMode}:${JSON.stringify(row)}:${this.identityName(row)}`)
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
        Row({ space: 8 }) {
          Text('仅连接 SFTP 文件服务').fontSize(14).fontColor($r('sys.color.font_primary')).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.filesOnly }).onChange((value: boolean) => { this.filesOnly = value; })
        }.width('100%')
        if (this.filesOnly) {
          this.hint('本次不打开终端，适用于只允许 SFTP 的账户。')
        }
        Row({ space: 6 }) {
          ForEach(['直连', 'SOCKS5', 'HTTP CONNECT', '跳板'], (name: string, i: number) => {
            Button(name).height(34).fontSize(12).layoutWeight(i === 2 ? 1.6 : 1).padding(0)
              .backgroundColor(this.proxyKind === i ? '#2265BB' : '#405166')
              .onClick(() => { if (this.proxyKind !== i) { this.proxyPassword = ''; this.proxyUser = ''; } this.proxyKind = i; })
          }, (name: string) => name)
        }.width('100%')
        if (this.proxyKind === 3) {
          this.hint('选择同窗口已认证的 SSH 终端。跳板需允许转发，一次限一个目标，转发期间跳板本身暂停文件操作。仅本次连接生效。')
          if (!this.gateways.length) { this.hint('请先连接跳板服务器并返回主机列表。') }
          ForEach(this.gateways, (gateway: SshSession) => {
            Button(`${this.jumpId === gateway.id ? '✓ ' : ''}${gateway.target.user}@${gateway.target.host}:${gateway.target.port}`)
              .width('100%').fontSize(13).height(36).backgroundColor(this.jumpId === gateway.id ? '#2265BB' : '#405166')
              .onClick(() => { this.jumpId = gateway.id; })
          }, (gateway: SshSession) => gateway.id.toString())
        } else if (this.proxyKind) {
          Row({ space: 8 }) {
            TextInput({ text: this.proxyHost, placeholder: '代理 IP 或域名' }).layoutWeight(1).maxLength(253)
              .onChange((v: string) => { this.proxyHost = v; this.proxyPassword = ''; })
            TextInput({ text: this.proxyPort, placeholder: '端口' }).width(96).type(InputType.Number).maxLength(5)
              .onChange((v: string) => { this.proxyPort = v; this.proxyPassword = ''; })
          }.width('100%')
          Row({ space: 8 }) {
            TextInput({ text: this.proxyUser, placeholder: '代理账号（选填）' }).layoutWeight(1).maxLength(255)
              .enableAutoFill(false).onChange((v: string) => { this.proxyUser = v; })
            TextInput({ text: this.proxyPassword, placeholder: '代理密码' }).layoutWeight(1).type(InputType.Password)
              .enableAutoFill(false).maxLength(255).onChange((v: string) => { this.proxyPassword = v; })
          }.width('100%')
          this.hint('留空免认证。代理认证发生在 SSH 加密之前，账号密码未加密，仅用于可信网络，勿复用 SSH 密码。本次不保存，不回退直连。')
        }
        TextInput({ text: this.nickname, placeholder: '主机名称（选填）' }).maxLength(64)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
          .onChange((v: string) => { this.nickname = v; })
        TextInput({ text: this.groupName, placeholder: '分组（选填，输入新名称即可创建）' }).maxLength(32)
          .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
          .borderRadius(ImmersiveStyles.inputRadius()).onChange((v: string) => { this.groupName = v; })
        if (this.groups().length) {
          this.groupsBar(true)
        }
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
  credentialFields() {
    if (!this.identity || this.identityMode) {
        Row() {
          this.heading('身份验证')
          Blank()
          Text('使用私钥').fontSize(14).fontColor($r('sys.color.font_primary'))
          Toggle({ type: ToggleType.Switch, isOn: this.useKey })
            .enabled(!this.identityMode || !this.identity)
            .onChange((v: boolean) => { this.useKey = v; this.clearCredentials(); })
        }.width('100%')
        if (this.keep) {
          this.hint(this.useKey ? '将使用本机已保存的私钥和口令。' : '将使用本机已保存的密码。')
          GlassButton({ label: this.identityMode ? '更换凭据' : '更换或移除凭据', fillWidth: true, onAction: () => { this.clearCredentials(); } })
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
          TextInput({ text: this.password, placeholder: this.useKey ? '私钥口令（未加密可留空）' :
            (this.identityMode ? '登录密码' : '登录密码（留空仅尝试交互认证）') })
            .type(InputType.Password).enableAutoFill(false).maxLength(2048)
            .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(ImmersiveStyles.inputRadius())
            .onChange((v: string) => { this.password = v; })
          if (!this.identityMode) {
            Row() {
              Text(this.useKey ? '记住私钥和口令' : '记住密码').fontSize(14).fontColor($r('sys.color.font_primary'))
              Blank()
              Toggle({ type: ToggleType.Switch, isOn: this.remember }).onChange((v: boolean) => { this.remember = v; })
            }.width('100%')
          }
        }
    }
  }

  @Builder
  identityList() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row() {
          GlassButton({ label: '‹ 主机', padX: 10, onAction: () => { this.identityMode = false; } })
          Blank()
          this.heading(`身份 · ${this.identities.length}`)
          Blank()
          GlassButton({ label: '＋ 新建', padX: 10, onAction: () => { this.editIdentity(null); } })
        }.width('100%')
        this.hint('身份可供多台主机使用。在主机编辑页选择并确认目标，改址后需重新绑定。')
      }.padding(ToolLayout.card).width('100%')
    }
    ForEach(this.identities, (item: SshIdentity) => {
      GlassCard() {
        Column({ space: 6 }) {
          Row({ space: 8 }) {
            Text(item.label).fontSize(16).fontWeight(FontWeight.Medium).layoutWeight(1).fontColor($r('sys.color.font_primary'))
            GlassButton({ label: '编辑', btnHeight: 34, padX: 12, onAction: () => { this.editIdentity(item); } })
          }.width('100%')
          this.hint(`${item.user} · ${item.useKey ? '私钥' : '密码'} · ${this.boundNames(item).length} 台主机`)
        }.padding(ToolLayout.card).width('100%')
      }
    }, (item: SshIdentity) => JSON.stringify(item))
  }

  @Builder
  identityEditor() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        Row() {
          this.heading(this.identity ? '编辑身份' : '新建身份')
          Blank()
          GlassButton({ label: '取消', btnHeight: 34, padX: 12, onAction: () => { this.closeEditor(); } })
        }.width('100%')
        TextInput({ text: this.nickname, placeholder: '身份名称' }).maxLength(64)
          .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
          .borderRadius(ImmersiveStyles.inputRadius()).onChange((v: string) => { this.nickname = v; })
        TextInput({ text: this.username, placeholder: '用户名' }).maxLength(128).enableAutoFill(false).enabled(!this.identity)
          .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
          .borderRadius(ImmersiveStyles.inputRadius()).onChange((v: string) => { this.username = v; this.clearCredentials(); })
        this.credentialFields()
        this.hint('凭据使用本机安全存储，解锁后可用，不同步。要更换用户名或认证类型，请新建身份。')
        if (this.identity && this.boundNames(this.identity).length) {
          this.hint(`已绑定：${this.boundNames(this.identity).join('、')}。删除前请先解除绑定。`)
        }
        GlassButton({ label: '保存身份', fillWidth: true, bgColor: $r('sys.color.comp_background_emphasize'),
          textColor: $r('sys.color.font_on_primary'), strokeWidth: 0,
          onAction: () => { this.confirmIdentityChange(false); } }).width('100%')
        if (this.identity) {
          GlassButton({ label: '删除身份', fillWidth: true, textColor: $r('sys.color.ohos_id_color_warning'),
            isEnabled: this.boundNames(this.identity).length === 0,
            onAction: () => { this.confirmIdentityChange(true); } }).width('100%')
        }
      }.padding(ToolLayout.card).width('100%')
    }
  }

  @Builder
  credentials() {
    GlassCard() {
      Column({ space: ToolLayout.controlGap }) {
        if (this.identity) {
          this.hint(`身份 · ${this.identity.label}（${this.identity.useKey ? '私钥' : '密码'}）`)
          this.hint('更改地址、端口或用户名会解除身份选择。')
          GlassButton({ label: '解除身份选择', fillWidth: true, onAction: () => { this.clearCredentials(); } }).width('100%')
        } else if (this.identities.length) {
          this.hint('选择共享身份会填入用户名，并清空当前输入的凭据。')
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.identities, (item: SshIdentity) => {
                GlassButton({ label: `${item.label} · ${item.user}`, padX: 12, btnHeight: 34,
                  onAction: () => { this.chooseIdentity(item); } })
              }, (item: SshIdentity) => JSON.stringify(item))
            }
          }.scrollable(ScrollDirection.Horizontal).width('100%').scrollBar(BarState.Off).align(Alignment.Start)
        }
        this.credentialFields()
        if (this.original && this.original.parts && !this.keep) {
          this.hint(this.original.identityId ? '保存后将解除原绑定，不删除共享身份。' : '保存后将删除原有主机凭据。')
        }
        if (!this.identity) {
          this.hint(this.remember ? '保存时使用本机安全存储，解锁后可用，不同步。' : '保存时仅记录主机信息，不保存登录凭据。')
        }
        Row({ space: 10 }) {
          GlassButton({ label: '保存主机', fillWidth: true, isEnabled: !this.loadFailed,
            onAction: () => { this.submit(true); } }).layoutWeight(1)
          GlassButton({ label: this.filesOnly ? '连接 SFTP' : '仅连接', fillWidth: true, bgColor: $r('sys.color.comp_background_emphasize'),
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
        if (this.identityMode && this.editing) {
          this.identityEditor()
        } else if (this.identityMode) {
          this.identityList()
        } else if (this.editing) {
          this.destination()
          this.credentials()
        } else {
          this.hostList()
        }
      }.width('100%').constraintSize({ maxWidth: 800 }).padding(ToolLayout.scrollArea()).enabled(!this.busy)
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
  }
}
