import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { CpaAction } from '../components/CpaControls';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { ProxyConfig } from './Models';
import { controller, debugError } from './Controller';

const MUTED = $r('app.color.cpa_secondary');
const RED = $r('app.color.cpa_negative');
const DAY = 86400000;

export function caNotice(): string {
  const info = controller.certInfo;
  const remaining = info.expires - Date.now();
  if (info.expires > 0 && remaining <= 0) return 'CA 已过期，请更新并重新导出、安装。';
  if (info.expires > 0 && remaining <= 30 * DAY) {
    return `CA 将在 ${Math.ceil(remaining / DAY)} 天内到期，请提前更新并重新安装。`;
  }
  if (info.warning) return info.warning;
  if (info.ready && !info.exported) return '请导出并信任当前 CA 后再启动 HTTPS 解密。';
  return '';
}

// Only these fields are shared across windows before a proxy is started.
export function syncRules(target: ProxyConfig): void {
  const saved = controller.config;
  target.debugEnabled = saved.debugEnabled && target.lan === saved.lan && !target.upstreamHost.trim();
  target.clientIp = '';
  target.debugHost = saved.debugHost;
  target.debugExclude = saved.debugExclude;
  target.include = saved.include;
  target.exclude = saved.exclude;
  target.block = saved.block;
}

@Component
export struct PanelSettings {
  initial!: ProxyConfig;
  @Prop running: boolean = false;
  @Prop @Watch('refresh') revision: number = 0;
  onApply: (config: ProxyConfig) => void = () => {};
  @State private pending: string = '';
  @State private status: string = '';
  @State private expiry: string = '';
  @State private fingerprint: string = '';
  @State private notice: string = '';
  @State private showDetails: boolean = false;
  @State private showHelp: boolean = false;
  @State private canExport: boolean = false;
  @State private hasCert: boolean = false;
  private active: boolean = false;
  private ruleSnapshot: string = '';
  @State private draft: ProxyConfig = new ProxyConfig();
  @State private port: string = '';
  @State private upstreamPort: string = '';

  aboutToAppear(): void {
    this.active = true;
    this.draft = JSON.parse(JSON.stringify(this.initial)) as ProxyConfig;
    this.port = this.initial.port.toString();
    this.upstreamPort = this.initial.upstreamPort.toString();
    this.refresh();
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private patch(change: (draft: ProxyConfig) => void): void {
    const next = JSON.parse(JSON.stringify(this.draft)) as ProxyConfig;
    change(next);
    this.draft = next;
  }

  private refresh(): void {
    const info = controller.certInfo;
    const saved = controller.config;
    const rules = JSON.stringify([String(saved.debugEnabled), saved.debugHost, saved.debugExclude,
      saved.include, saved.exclude, saved.block]);
    if (this.ruleSnapshot && this.ruleSnapshot !== rules) {
      this.patch((draft: ProxyConfig) => { syncRules(draft); });
    }
    this.ruleSnapshot = rules;
    if (this.fingerprint && this.fingerprint !== info.fingerprint) {
      this.patch((draft: ProxyConfig) => {
        draft.debugEnabled = false;
        if (!info.fingerprint) {
          draft.debugHost = '';
          draft.debugExclude = '';
        }
      });
      this.showDetails = false;
    }
    this.fingerprint = info.fingerprint;
    this.expiry = info.expires > 0 ? new Date(info.expires).toLocaleString() : '';
    this.hasCert = info.ready || !!info.fingerprint || !!info.expires || !!info.warning;
    this.canExport = !info.expires || info.expires > Date.now();
    this.status = !this.hasCert ? '未生成' : info.expires > 0 && info.expires <= Date.now() ? '已过期' :
      !info.ready ? '不可用' : info.exported ? '已导出' : '已生成，待导出';
    this.notice = caNotice();
  }

  private notify(message: string): void {
    if (this.active) this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private async exportCa(): Promise<void> {
    if (this.running || this.pending || !this.active) return;
    this.pending = '导出中';
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (await controller.exportCertificate(context) && this.active) {
        this.showHelp = true;
        this.notify('CA 已导出，请核对指纹后安装');
      }
    } catch (e) {
      this.notify((e as Error).message || '证书未导出，请检查保存位置');
    } finally {
      if (this.active) { this.pending = ''; this.refresh(); }
    }
  }

  private confirmChange(renew: boolean): void {
    if (this.running || this.pending) return;
    const expected = controller.certInfo.fingerprint;
    this.getUIContext().showAlertDialog({ title: renew ? '更新调试 CA？' : '销毁调试 CA？',
      message: renew ? '将替换旧证书并关闭解密，保留域名规则。请撤销旧 CA 信任，重新导出并安装新证书。此操作无法撤销。' :
        '将删除本机调试密钥和授权、排除规则，关闭 HTTPS 解密。请另外移除测试客户端对旧 CA 的信任。此操作无法撤销。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: renew ? '确认更新' : '确认销毁', action: () => { this.changeCa(renew, expected); } }
    });
  }

  private async changeCa(renew: boolean, expected: string): Promise<void> {
    if (this.running || this.pending || !this.active) return;
    if (expected !== controller.certInfo.fingerprint) {
      this.refresh();
      this.notify('证书已变更，请重新确认');
      return;
    }
    this.pending = renew ? '更新中' : '销毁中';
    try {
      if (renew) await controller.renewCertificate();
      else await controller.resetCertificate();
      if (!this.active) return;
      this.patch((draft: ProxyConfig) => {
        draft.debugEnabled = false;
        if (!renew) {
          draft.debugHost = '';
          draft.debugExclude = '';
        }
      });
      this.showDetails = false;
      this.notify(renew ? '已更新，请重新导出并安装新 CA' : '已销毁，请手动撤销旧 CA 信任');
    } catch (e) {
      this.notify((e as Error).message || '证书操作失败，请稍后重试');
    } finally {
      if (this.active) { this.pending = ''; this.refresh(); }
    }
  }

  private async save(): Promise<void> {
    if (this.running || this.pending) return;
    const d = JSON.parse(JSON.stringify(this.draft)) as ProxyConfig;
    d.port = Number(this.port);
    d.clientIp = '';
    d.upstreamHost = d.upstreamHost.trim();
    d.upstreamPort = d.upstreamHost ? Number(this.upstreamPort) : 8080;
    d.mockUrl = d.mockUrl.trim();
    d.replaceFrom = d.replaceFrom.trim();
    d.replaceTo = d.replaceTo.trim();
    d.debugHost = d.debugHost.trim().toLowerCase();
    d.debugExclude = d.debugExclude.trim().toLowerCase();
    let error = debugError(d);
    if (error) {
      this.notify(error);
      return;
    }
    if (!/^\d{1,5}$/.test(this.port) || d.port < 1024 || d.port > 65535) {
      error = '监听端口须在 1024–65535 之间';
    } else if (d.upstreamHost && (!/^\d{1,5}$/.test(this.upstreamPort) || d.upstreamPort < 1 ||
      d.upstreamPort > 65535 || d.upstreamPort === d.port)) {
      error = '上游端口须在 1–65535 之间，且不能与监听端口相同';
    } else if ((d.mockUrl && !/^http:\/\/[^\s/]+/i.test(d.mockUrl)) || ((d.replaceFrom || d.replaceTo) &&
      (!/^http:\/\/[^\s/]+/i.test(d.replaceFrom) || !/^http:\/\/[^\s/]+/i.test(d.replaceTo)))) {
      error = '模拟地址及成对的替换前缀须使用 http:// 完整地址';
    } else if (d.replaceFrom && d.replaceFrom.split('/')[2].toLowerCase() !== d.replaceTo.split('/')[2].toLowerCase()) {
      error = '仅支持同源替换，请保持主机和端口一致';
    }
    if (error) {
      this.getUIContext().getPromptAction().showToast({ message: error });
      return;
    }
    this.pending = '正在保存';
    try {
      await controller.saveSettings(d);
      if (!this.active) return;
      syncRules(d);
      this.onApply(d);
    } catch (e) {
      this.notify((e as Error).message || '设置保存失败，请重试');
    } finally {
      if (this.active) this.pending = '';
    }
  }

  @Builder
  private note(message: string) {
    Text(message).fontSize(13).lineHeight(20).fontColor(MUTED).width('100%')
  }

  @Builder
  private heading(title: string) {
    Text(title).fontSize(17).fontWeight(FontWeight.Bold).width('100%')
  }

  @Builder
  private field(label: string, hint: string, value: () => string, change: (v: string) => void, multiline: boolean = false) {
    Column({ space: 6 }) {
      Text(label).fontSize(14).fontWeight(FontWeight.Medium).width('100%')
      if (multiline) {
        TextArea({ text: value(), placeholder: hint }).width('100%').height(76).fontSize(14)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(12).maxLength(8192)
          .onChange((v: string) => change(v))
      } else {
        TextInput({ text: value(), placeholder: hint }).width('100%').height(44).fontSize(14)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(12).maxLength(2048)
          .onChange((v: string) => change(v))
      }
    }.width('100%').enabled(!this.running)
  }

  @Builder
  private certificates() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text('CA 证书管理').fontSize(17).fontWeight(FontWeight.Bold).layoutWeight(1)
          Text(this.status).fontSize(14).fontColor(this.canExport ? MUTED : RED)
        }.width('100%')
        if (this.expiry) {
          Text(`到期时间 · ${this.expiry}`).fontSize(14).width('100%')
        }
        if (this.notice) {
          Text(this.notice).fontSize(14).fontColor(RED).lineHeight(21).width('100%')
        }
        this.note('有效期 5 年。重启应用或手机、更改域名均可复用。仅导出 .cer 公共证书，不含私钥。')
        CpaAction({ label: this.hasCert ? '导出 CA 证书' : '生成并导出 CA 证书', primary: true, wide: true,
          active: !this.running && this.canExport, onAction: () => { this.exportCa(); } })
        Row({ space: 8 }) {
          CpaAction({ label: this.showDetails ? '收起指纹' : '查看指纹', wide: true, active: !!this.fingerprint,
            onAction: () => { this.showDetails = !this.showDetails; } }).layoutWeight(1)
          CpaAction({ label: this.showHelp ? '收起说明' : '安装说明', wide: true,
            onAction: () => { this.showHelp = !this.showHelp; } }).layoutWeight(1)
        }.width('100%')
        if (this.showDetails && this.fingerprint) {
          Text('SHA-256 指纹').fontSize(14).fontWeight(FontWeight.Medium).width('100%')
          Text(this.fingerprint).fontSize(13).lineHeight(20).width('100%').wordBreak(WordBreak.BREAK_ALL)
            .copyOption(CopyOptions.LocalDevice)
        }
        if (this.showHelp) {
          this.note('1  保存 .cer 文件。在自己的测试客户端导入 CA，核对上方指纹后再信任。若需系统安装，可在设置搜索“安装证书”，选择 CA 证书并按提示操作。')
          this.note('2  开启下方解密、填写授权规则，应用设置后开始抓包。已导出不表示已安装。证书固定或不信任用户 CA 的应用可能无法连接。')
          this.note('3  更新、销毁或不再调试时，请在客户端或系统用户证书中移除旧 CA。仅删除文件无法撤销信任。')
        }
        if (this.hasCert || this.draft.debugHost || this.draft.debugExclude) {
          Divider().opacity(0.4)
          Row({ space: 8 }) {
            CpaAction({ label: '更新证书', wide: true, active: !this.running && this.hasCert,
              onAction: () => { this.confirmChange(true); } }).layoutWeight(1)
            CpaAction({ label: '重置并销毁', wide: true, active: !this.running,
              onAction: () => { this.confirmChange(false); } }).layoutWeight(1)
          }.width('100%')
        }
      }.padding(16).width('100%')
    }
  }

  @Builder
  private rules() {
    GlassCard() {
      Column({ space: 12 }) {
        Row({ space: 8 }) {
          Text('已获授权，开启 HTTPS 解密').layoutWeight(1).fontSize(16).fontWeight(FontWeight.Bold)
          Toggle({ type: ToggleType.Switch, isOn: this.draft.debugEnabled })
            .enabled(!this.running && !this.draft.upstreamHost.trim())
            .onChange((v: boolean) => { this.patch((draft: ProxyConfig) => { draft.debugEnabled = v; }); })
        }.width('100%')
        this.note('支持本机或一台授权测试手机，须清空上游代理。关闭后保留规则，HTTPS 全部透传。')
        if (this.draft.debugEnabled) {
          this.field('授权域名', '留空或 * 抓取全部域名，也可填 *.example.com', () => this.draft.debugHost,
            (v: string) => { this.patch((draft: ProxyConfig) => { draft.debugHost = v; }); }, true)
          this.field('排除解密', '例如 login.example.org', () => this.draft.debugExclude,
            (v: string) => { this.patch((draft: ProxyConfig) => { draft.debugExclude = v; }); }, true)
          this.note('留空或填写 * 表示抓取全部域名（未设置排除时等同 ProxyPin 全量解密）。也可填完整域名精确匹配，或 *.example.com 通配子域（不含根域）。排除优先，被排除的连接加密透传。')
          this.note('两栏共 24 条，用逗号或换行分隔。')
          this.note('支持 HTTP/1.1（443 / 8443）。仅对你有权测试的域名启用，切勿采集生产凭证。')
        }
      }.padding(16).width('100%')
    }
  }

  build() {
    Column({ space: 8 }) {
      Scroll() {
        Column({ space: 12 }) {
          this.certificates()
          this.rules()
          GlassCard() {
            Column({ space: 12 }) {
              this.heading('如何使用')
              this.note('1  仅调试自己或已获授权的设备。先启动代理，再把应用或 WLAN 的手动 HTTP 代理设为实时页显示的地址和端口。不会自动更改系统设置。')
              this.note('2  仅遵循代理设置的请求可见。加密透传无需 CA；解密时请在测试客户端核对指纹并信任当前 CA。')
              this.note('3  优先保持应用在前台。暂停只停止记录；退出页面不停止代理。结束时先撤销客户端代理设置，再点停止，避免断网。')
              this.note('目标限公网 IPv4，HTTP 80 / 8080，隧道 443 / 8443，不可与监听端口相同。支持分块上传与 100-continue，不支持协议升级。')
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('监听范围')
              Row({ space: 8 }) {
                CpaAction({ label: '仅本机', selected: !this.draft.lan, wide: true, active: !this.running,
                  onAction: () => { this.patch((draft: ProxyConfig) => { draft.lan = false; }); } }).layoutWeight(1)
                CpaAction({ label: '本机 + 局域网', selected: this.draft.lan, wide: true, active: !this.running,
                  onAction: () => { this.patch((draft: ProxyConfig) => { draft.lan = true; }); } }).layoutWeight(1)
              }.width('100%')
              if (this.draft.lan) {
                this.note(this.draft.debugEnabled ? '默认同时监听本机与局域网。仅调试自有或已获授权的设备；来源 IP 不等同身份认证。' :
                  '当前加密透传。需要查看 HTTPS 内容时，在上方开启解密并导出安装 CA 即可，授权域名留空默认抓取全部。')
                this.note('同网设备、本机回环以及本机开热点时的热点设备都可直接连接。开热点时，另一台手机的代理主机填其 Wi-Fi 详情中的网关，端口填下方监听端口。')
              } else {
                this.note('仅监听 127.0.0.1，本机其他应用也可能使用此代理。')
              }
              this.field('监听端口', '1024–65535', () => this.port, (v: string) => { this.port = v; })
              Row() {
                Text('保存脱敏历史').layoutWeight(1).fontSize(15).fontWeight(FontWeight.Medium)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.persist }).enabled(!this.running)
                  .onChange((v: boolean) => { this.patch((draft: ProxyConfig) => { draft.persist = v; }); })
              }.width('100%')
              this.note('开启后保留脱敏记录，不保存正文。网址路径等仍可能包含私密数据。代理不会自动启动。')
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('域名过滤与拦截')
              this.note('支持完整域名、*.example.com 与 t*.example.com 标签通配，不含协议和路径；多个用逗号或换行隔开。不带 * 或 *. 前缀的域名匹配主域及子域。前两项限定记录范围，范围外的 HTTPS 不解密。')
              this.field('只记录', '留空记录全部', () => this.draft.include,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.include = v; }); }, true)
              this.field('不记录', '例如 static.example.com', () => this.draft.exclude,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.exclude = v; }); }, true)
              this.field('阻止访问', '会拒绝转发匹配的请求', () => this.draft.block,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.block = v; }); }, true)
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('HTTP 响应与改写')
              this.note('只对明文 HTTP 生效，留空关闭。仅支持同源 URL 前缀替换，主机和端口必须一致。')
              this.field('模拟响应 · 精确 URL', 'http://example.com/test', () => this.draft.mockUrl,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.mockUrl = v; }); })
              this.field('响应正文', '文本或 JSON', () => this.draft.mockBody,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.mockBody = v; }); }, true)
              this.field('原 URL 前缀', 'http://example.com/v1/', () => this.draft.replaceFrom,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.replaceFrom = v; }); })
              this.field('替换为', 'http://example.com/v2/', () => this.draft.replaceTo,
                (v: string) => { this.patch((draft: ProxyConfig) => { draft.replaceTo = v; }); })
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('上游代理')
              this.note('留空直连。仅支持无鉴权的 HTTP CONNECT 代理，不可回环到本服务。')
                this.field('上游主机', '域名或 IPv4，不含协议', () => this.draft.upstreamHost, (v: string) => {
                  this.patch((draft: ProxyConfig) => {
                    if (v.trim()) draft.debugEnabled = false;
                    draft.upstreamHost = v;
                  });
                })
              this.field('上游端口', '8080', () => this.upstreamPort, (v: string) => { this.upstreamPort = v; })
            }.padding(16).width('100%')
          }
        }.width('100%').padding({ top: 8, bottom: 12 }).enabled(!this.pending)
      }.layoutWeight(1).align(Alignment.Top).width('100%')
      if (this.running) {
        Text('代理运行中，请停止后修改配置').width('100%').textAlign(TextAlign.Center).padding(12).fontSize(14)
      } else {
        CpaAction({ label: this.pending || '应用设置 · 下次启动生效', wide: true, primary: true, active: !this.pending,
          tall: 46, onAction: () => { this.save(); } })
      }
    }.width('100%').height('100%')
  }
}
