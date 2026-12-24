import { GlassCard } from '../components/GlassCard';
import { CpaAction } from '../components/CpaControls';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { ProxyConfig } from './Models';

const MUTED = $r('app.color.cpa_secondary');

@Component
export struct PanelSettings {
  initial!: ProxyConfig;
  @Prop running: boolean = false;
  onApply: (config: ProxyConfig) => void = () => {};
  @State private draft: ProxyConfig = new ProxyConfig();
  @State private port: string = '';
  @State private upstreamPort: string = '';

  aboutToAppear(): void {
    this.draft = JSON.parse(JSON.stringify(this.initial)) as ProxyConfig;
    this.port = this.initial.port.toString();
    this.upstreamPort = this.initial.upstreamPort.toString();
  }

  private save(): void {
    if (this.running) return;
    const d = this.draft;
    d.port = Number(this.port);
    d.clientIp = d.lan ? d.clientIp.trim() : '';
    d.upstreamHost = d.upstreamHost.trim();
    d.upstreamPort = d.upstreamHost ? Number(this.upstreamPort) : 8080;
    d.mockUrl = d.mockUrl.trim();
    d.replaceFrom = d.replaceFrom.trim();
    d.replaceTo = d.replaceTo.trim();
    let error = '';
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
              this.note('2  仅遵循代理设置的请求可见。HTTP 可查看明文，HTTPS 仅透传 CONNECT 隧道，不解密内容，也无需安装证书。')
              this.note('3  优先保持应用在前台。暂停只停止记录；退出页面不停止代理。结束时先撤销客户端代理设置，再点停止，避免断网。')
              this.note('目标限公网 IPv4，HTTP 80 / 8080，隧道 443 / 8443，不可与监听端口相同。不支持分块上传或协议升级。')
            }.padding(16).width('100%')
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
              this.note('填写域名，不含协议和路径；多个用逗号或换行隔开，包含子域。前两项只影响记录，不改变转发。')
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
        CpaAction({ label: '应用设置 · 下次启动生效', wide: true, primary: true, tall: 46, onAction: () => { this.save(); } })
      }
    }.width('100%').height('100%')
  }
}
