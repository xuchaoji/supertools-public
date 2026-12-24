import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { CpaAction } from '../components/CpaControls';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { ProxyConfig } from './Models';
import { controller, debugError } from './Controller';

const MUTED = $r('app.color.cpa_secondary');

@Component
export struct PanelSettings {
  initial!: ProxyConfig;
  @Prop running: boolean = false;
  onApply: (config: ProxyConfig) => void = () => {};
  onReset: () => void = () => {};
  @State private authorized: boolean = false;
  @State private exporting: boolean = false;
  @State private draft: ProxyConfig = new ProxyConfig();
  @State private port: string = '';
  @State private upstreamPort: string = '';

  aboutToAppear(): void {
    this.draft = JSON.parse(JSON.stringify(this.initial)) as ProxyConfig;
    this.authorized = !!this.initial.debugHost;
    this.port = this.initial.port.toString();
    this.upstreamPort = this.initial.upstreamPort.toString();
  }

  private notify(message: string): void {
    this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private async exportCa(): Promise<void> {
    if (this.running || this.exporting || !this.authorized) return;
    this.exporting = true;
    try {
      const host = this.draft.debugHost.trim().toLowerCase();
      const error = debugError(host, this.draft.lan, this.draft.upstreamHost);
      if (error) {
        this.notify(error);
        return;
      }
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (await controller.exportCertificate(context, host, this.draft.lan, this.draft.upstreamHost)) {
        this.notify('已导出 CA 公共证书，请信任后应用设置');
      }
    } catch (_) {
      this.notify('证书未导出，请确认代理已停止并检查保存位置');
    } finally {
      this.exporting = false;
    }
  }

  private resetCa(): void {
    if (this.running || this.exporting) return;
    this.getUIContext().showAlertDialog({ title: '销毁调试 CA？',
      message: '立即关闭 HTTPS 调试并销毁内存中的密钥。请另行移除客户端对旧 CA 的信任并删除导出的证书。',
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '销毁', action: () => {
        try {
          controller.resetCertificate();
          this.draft.debugHost = '';
          this.authorized = false;
          this.onReset();
          this.notify('已重置，请手动撤销旧 CA 的信任');
        } catch (_) {
          this.notify('请先停止代理并等待导出完成');
        }
      } }
    });
  }

  private save(): void {
    if (this.running || this.exporting) return;
    const d = this.draft;
    d.port = Number(this.port);
    d.clientIp = d.lan ? d.clientIp.trim() : '';
    d.upstreamHost = d.upstreamHost.trim();
    d.upstreamPort = d.upstreamHost ? Number(this.upstreamPort) : 8080;
    d.mockUrl = d.mockUrl.trim();
    d.replaceFrom = d.replaceFrom.trim();
    d.replaceTo = d.replaceTo.trim();
    d.debugHost = this.authorized ? d.debugHost.trim().toLowerCase() : '';
    let error = this.authorized ? debugError(d.debugHost, d.lan, d.upstreamHost) : '';
    if (error) {
      this.notify(error);
      return;
    }
    if (!/^\d{1,5}$/.test(this.port) || d.port < 1024 || d.port > 65535) {
      error = '监听端口须在 1024–65535 之间';
    } else if (d.lan && (!/^(10\.[0-9]{1,3}|192\.168|172\.(1[6-9]|2[0-9]|3[01]))\.\d{1,3}\.\d{1,3}$/.test(d.clientIp) ||
      d.clientIp.split('.').some((part: string) => String(Number(part)) !== part || Number(part) > 255))) {
      error = '请填写一台已授权设备的私网 IPv4 地址';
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
    this.onApply(JSON.parse(JSON.stringify(d)) as ProxyConfig);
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
  private field(label: string, hint: string, value: string, change: (v: string) => void, multiline: boolean = false) {
    Column({ space: 6 }) {
      Text(label).fontSize(14).fontWeight(FontWeight.Medium).width('100%')
      if (multiline) {
        TextArea({ text: value, placeholder: hint }).width('100%').height(76).fontSize(14)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(12).maxLength(8192)
          .onChange((v: string) => change(v))
      } else {
        TextInput({ text: value, placeholder: hint }).width('100%').height(44).fontSize(14)
          .backgroundColor(ImmersiveStyles.inputBg()).borderRadius(12).maxLength(2048)
          .onChange((v: string) => change(v))
      }
    }.width('100%').enabled(!this.running)
  }

  build() {
    Column({ space: 8 }) {
      Scroll() {
        Column({ space: 12 }) {
          GlassCard() {
            Column({ space: 12 }) {
              this.heading('如何使用')
              this.note('1  仅调试自己或已获授权的设备。先启动代理，再把应用或 WLAN 的手动 HTTP 代理设为实时页显示的地址和端口。不会自动更改系统设置。')
              this.note('2  仅遵循代理设置的请求可见。HTTP 可查看明文，HTTPS 默认透传，仅显示隧道信息。调试单个 HTTPS 域名请先在下方导出 CA。')
              this.note('3  优先保持应用在前台。暂停只停止记录；退出页面不停止代理。结束时先撤销客户端代理设置，再点停止，避免断网。')
              this.note('目标限公网 IPv4，HTTP 80 / 8080，隧道 443 / 8443，不可与监听端口相同。不支持分块上传或协议升级。')
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 12 }) {
              this.heading('HTTPS 调试 · CA 证书')
              Row({ space: 8 }) {
                Text('我已获授权，开启单域解密').layoutWeight(1).fontSize(15).fontWeight(FontWeight.Medium)
                Toggle({ type: ToggleType.Switch, isOn: this.authorized }).enabled(!this.running && !this.exporting)
                  .onChange((v: boolean) => { this.authorized = v; })
              }.width('100%')
              this.note('仅限本机直连，支持 HTTP/1.1（443 / 8443）。只解密精确匹配的域名，不含子域。授权域名若被排除或阻止，代理将拒绝启动。')
              if (this.authorized) {
                this.field('授权域名', 'api.example.com', this.draft.debugHost, (v: string) => { this.draft.debugHost = v; })
                this.note('导出后仅在自己的测试客户端信任此 CA，再点“应用设置”并在实时页开始抓包。证书固定或不信任用户 CA 的应用可能无法连接。')
              }
              Row({ space: 8 }) {
                CpaAction({ label: this.exporting ? '导出中' : '导出 CA 证书', wide: true, primary: true,
                  active: this.authorized && !this.running && !this.exporting, onAction: () => { this.exportCa(); } }).layoutWeight(1)
                CpaAction({ label: '重置并销毁', wide: true, active: !this.running && !this.exporting,
                  onAction: () => { this.resetCa(); } }).layoutWeight(1)
              }.width('100%')
              this.note('仅导出 DER 格式 .cer，不含私钥。有效期 24 小时，停止后可复用。更换域名、到期、重置或进程重启后需重新导出。结束时请从测试客户端移除该 CA，删除文件不会撤销信任。')
            }.padding(16).width('100%').enabled(!this.exporting)
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('监听范围')
              Row({ space: 8 }) {
                CpaAction({ label: '仅本机', selected: !this.draft.lan, wide: true, active: !this.running,
                  onAction: () => { this.draft.lan = false; } }).layoutWeight(1)
                CpaAction({ label: '授权局域网', selected: this.draft.lan, wide: true, active: !this.running,
                  onAction: () => { this.draft.lan = true; } }).layoutWeight(1)
              }.width('100%')
              if (this.draft.lan) {
                this.note('仅在可信网络使用。按来源 IP 限制一台设备，不是身份认证；IP 变化后请重新核对。')
                this.field('授权客户端 IPv4', '例如 192.168.1.20', this.draft.clientIp, (v: string) => { this.draft.clientIp = v; })
              } else {
                this.note('仅监听 127.0.0.1，本机其他应用也可能使用此代理。')
              }
              this.field('监听端口', '1024–65535', this.port, (v: string) => { this.port = v; })
              Row() {
                Text('保存脱敏历史').layoutWeight(1).fontSize(15).fontWeight(FontWeight.Medium)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.persist }).enabled(!this.running)
                  .onChange((v: boolean) => { this.draft.persist = v; })
              }.width('100%')
              this.note('开启后保留脱敏记录，不保存正文。网址路径等仍可能包含私密数据。配置仅本次运行有效。')
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('域名过滤与拦截')
              this.note('填写域名，不含协议和路径；多个用逗号或换行隔开，包含子域。前两项限定记录范围，范围外的 HTTPS 不解密。')
              this.field('只记录', '留空记录全部', this.draft.include, (v: string) => { this.draft.include = v; }, true)
              this.field('不记录', '例如 static.example.com', this.draft.exclude, (v: string) => { this.draft.exclude = v; }, true)
              this.field('阻止访问', '会拒绝转发匹配的请求', this.draft.block, (v: string) => { this.draft.block = v; }, true)
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('HTTP 响应与改写')
              this.note('只对明文 HTTP 生效，留空关闭。仅支持同源 URL 前缀替换，主机和端口必须一致。')
              this.field('模拟响应 · 精确 URL', 'http://example.com/test', this.draft.mockUrl, (v: string) => { this.draft.mockUrl = v; })
              this.field('响应正文', '文本或 JSON', this.draft.mockBody, (v: string) => { this.draft.mockBody = v; }, true)
              this.field('原 URL 前缀', 'http://example.com/v1/', this.draft.replaceFrom, (v: string) => { this.draft.replaceFrom = v; })
              this.field('替换为', 'http://example.com/v2/', this.draft.replaceTo, (v: string) => { this.draft.replaceTo = v; })
            }.padding(16).width('100%')
          }
          GlassCard() {
            Column({ space: 14 }) {
              this.heading('上游代理')
              this.note('留空直连。仅支持无鉴权的 HTTP CONNECT 代理，不可回环到本服务。')
              this.field('上游主机', '域名或 IPv4，不含协议', this.draft.upstreamHost, (v: string) => { this.draft.upstreamHost = v; })
              this.field('上游端口', '8080', this.upstreamPort, (v: string) => { this.upstreamPort = v; })
            }.padding(16).width('100%')
          }
        }.width('100%').padding({ top: 8, bottom: 12 })
      }.layoutWeight(1).align(Alignment.Top).width('100%')
      if (this.running) {
        Text('代理运行中，请停止后修改配置').width('100%').textAlign(TextAlign.Center).padding(12).fontSize(14)
      } else {
        CpaAction({ label: '应用设置 · 下次启动生效', wide: true, primary: true, active: !this.exporting, tall: 46, onAction: () => { this.save(); } })
      }
    }.width('100%').height('100%')
  }
}
