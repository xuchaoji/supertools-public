import { common } from '@kit.AbilityKit';
import { GlassCard } from '../components/GlassCard';
import { GlassBackButton } from '../components/GlassBackButton';
import { CpaAction, CpaSearch } from '../components/CpaControls';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { WebServerUtil } from '../utils/WebServerUtil';
import { controller } from './Controller';
import { ProxyDetail } from './Detail';
import { ProxyConfig, ProxySession } from './Models';
import { DomainSummary, PanelFeed, PanelFilter, SessionRow, sizeText, timeText } from './PanelFeed';
import { caNotice, PanelSettings, syncRules } from './PanelSettings';

const BLUE = $r('app.color.cpa_accent');
const RED = $r('app.color.cpa_negative');
const GREEN = $r('app.color.cpa_positive');
const MUTED = $r('app.color.cpa_secondary');
const INK = $r('sys.color.font_primary');
const TABS: string[] = ['实时', '历史', '收藏', '设置'];
const PAGE = 30;

function ruleSummary(text: string): string {
  const rules = text.split(/[,，\n]/).map((item: string) => item.trim()).filter((item: string) => !!item);
  if (!rules.length) return '无';
  const sample = rules.slice(0, 2).join('、');
  return `${rules.length} 条（${sample.length > 65 ? sample.substring(0, 65) + '…' : sample}${rules.length > 2 ? ' 等' : ''}）`;
}

function authSummary(text: string): string {
  const rules = text.split(/[,，\n]/).map((item: string) => item.trim()).filter((item: string) => !!item);
  if (!rules.length || rules.includes('*')) return '全部域名';
  return ruleSummary(text);
}

@Component
export struct ProxyPanel {
  onExit: () => void = () => {};
  bindBack: (handler: () => boolean) => void = () => {};
  @State private tab: number = 0;
  @State private running: boolean = false;
  @State private paused: boolean = false;
  @State private busy: boolean = true;
  @State private error: string = '';
  @State private warning: string = '';
  @State private address: string = '';
  @State private diagnostics: string = '';
  @State private config: ProxyConfig = new ProxyConfig();
  @State private current: ProxySession | undefined = undefined;
  @State private keyword: string = '';
  @State private searchBody: boolean = false;
  @State private filterType: string = '';
  @State private filterMethod: string = '';
  @State private filterStatus: string = '';
  @State private filterSource: string = '';
  @State private filterDomain: string = '';
  @State private filterHostPattern: string = '';
  @State private feed: PanelFeed = new PanelFeed([], 0, 0, new PanelFilter());
  @State private grouped: boolean = false;
  @State private filtering: boolean = false;
  @State private limit: number = PAGE;
  @State private retained: number = 0;
  private revision: number = -1;
  @State private settingsRevision: number = 0;
  @State private certNotice: string = '';
  private lastMinute: number = -1;
  private timer: number = -1;
  private scroll: Scroller = new Scroller();
  private active: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    this.bindBack(() => this.back());
    this.perform(async () => {
      await controller.init(this.getUIContext().getHostContext() as common.UIAbilityContext);
      if (!this.active) return;
      this.timer = setInterval(() => {
        if (this.diagnostics !== controller.diagnostics) this.diagnostics = controller.diagnostics;
        if (!this.current && (controller.revision !== this.revision || Math.floor(Date.now() / 60000) !== this.lastMinute)) {
          this.sync();
        }
      }, 500);
    });
  }

  aboutToDisappear(): void {
    this.active = false;
    if (this.timer !== -1) clearInterval(this.timer);
    this.timer = -1;
    this.bindBack(() => false);
  }

  private sync(): void {
    if (this.revision < 0 || (controller.running && !this.running)) {
      this.config = JSON.parse(JSON.stringify(controller.config)) as ProxyConfig;
    } else if (!controller.running) {
      syncRules(this.config);
    }
    if (this.tab === 3) this.settingsRevision++;
    this.lastMinute = Math.floor(Date.now() / 60000);
    this.revision = controller.revision;
    this.certNotice = caNotice();
    this.running = controller.running;
    this.diagnostics = controller.diagnostics;
    this.paused = controller.paused;
    this.warning = controller.warning;
    this.retained = controller.sessions.length;
    const ip = this.config.lan ? WebServerUtil.getInstance().getIpAddress() : '127.0.0.1';
    const host = ip === '0.0.0.0' || ip === '127.0.0.1' ? '本机 WLAN IP' : ip;
    this.address = this.config.lan ? `本机 127.0.0.1:${this.config.port}\n局域网 ${host}:${this.config.port}` :
      `本机 127.0.0.1:${this.config.port}`;
    this.rebuild();
  }

  private rebuild(): void {
    if (this.tab !== 3) {
      const filter = new PanelFilter();
      filter.keyword = this.keyword;
      filter.searchBody = this.searchBody;
      filter.type = this.filterType;
      filter.method = this.filterMethod;
      filter.status = this.filterStatus;
      filter.source = this.filterSource;
      filter.domain = this.filterDomain;
      filter.hostPattern = this.filterHostPattern;
      this.feed = new PanelFeed(controller.sessions, this.tab, controller.startedAt, filter);
    }
  }

  private applyFilter(): void {
    this.limit = PAGE;
    this.rebuild();
  }

  private resetFilter(): void {
    this.keyword = '';
    this.searchBody = false;
    this.filterType = '';
    this.filterMethod = '';
    this.filterStatus = '';
    this.filterSource = '';
    this.filterDomain = '';
    this.filterHostPattern = '';
    this.limit = PAGE;
  }

  private async perform(operation: () => Promise<void>): Promise<void> {
    this.busy = true;
    this.error = '';
    try {
      await operation();
    } catch (e) {
      if (this.active) {
        const message = (e as Error).message;
        this.error = message === '已取消' ? '' : message || '操作未完成，请重试';
      }
    } finally {
      if (this.active) {
        this.busy = false;
        this.sync();
      }
    }
  }

  private back(): boolean {
    if (this.current) {
      this.current = undefined;
      this.sync();
    } else if (this.filtering) {
      this.filtering = false;
    } else if (this.filterDomain) {
      this.domain('');
    } else if (this.filterHostPattern) {
      this.filterHostPattern = '';
      this.applyFilter();
    } else if (this.tab !== 0) {
      this.navigate(0);
    } else {
      return false;
    }
    return true;
  }

  private navigate(index: number): void {
    if (this.tab !== 3 && !this.current) this.scroll.scrollEdge(Edge.Top);
    this.tab = index;
    this.resetFilter();
    this.filtering = false;
    this.grouped = false;
    this.limit = PAGE;
    this.sync();
  }

  private domain(name: string): void {
    this.filterDomain = name;
    this.grouped = !name;
    this.limit = PAGE;
    this.rebuild();
    this.scroll.scrollEdge(Edge.Top);
  }

  private confirm(title: string, message: string, label: string, action: () => void): void {
    this.getUIContext().showAlertDialog({ title: title, message: message,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: label, action: () => { if (this.active && !this.busy) action(); } }
    });
  }

  private start(): void {
    this.sync();
    if (this.running) return;
    const revision = controller.revision;
    const cfg = JSON.parse(JSON.stringify(this.config)) as ProxyConfig;
    const info = controller.certInfo;
    if (cfg.debugEnabled && (!info.ready || !info.exported || info.expires <= Date.now())) {
      this.error = info.expires > 0 && info.expires <= Date.now() ? '请先更新 CA，重新导出并安装。' :
        '请先导出并安装当前 CA，再启动 HTTPS 解密。';
      this.navigate(3);
      return;
    }
    const mode = cfg.lan ? '默认同时监听本机与局域网，允许本机回环、同网设备及热点设备连接。' : '仅允许本机连接。';
    const storage = cfg.persist ? '将保存脱敏历史。' : controller.config.persist ? '启动后会移除已保存的历史文件。' : '';
    const debug = cfg.debugEnabled ? `抓取域名：${authSummary(cfg.debugHost)}\n排除：${ruleSummary(cfg.debugExclude)}\n` +
      '请确认已核对全部规则并在测试客户端信任此 CA。暂停记录仍会解密。\n' : '';
    this.confirm(cfg.debugEnabled ? '启动 HTTPS 解密调试？' : '启动 HTTP 代理？',
      `${debug}${mode}请只处理已获授权的流量，明文内容可能含隐私。${storage}退出页面不会停止转发。`,
      cfg.debugEnabled ? '已授权，启动' : '启动', () => {
        if (controller.revision !== revision) {
          this.sync();
          this.error = '抓包状态已变更，请核对设置后重新启动';
          return;
        }
        this.perform(async () => { await controller.start(cfg); });
      });
  }

  private stop(): void {
    const ca = this.config.debugEnabled ? '停止不会销毁证书。不再调试时请撤销 CA 信任。' : '';
    this.confirm('停止代理？', `请先在客户端或 WLAN 中撤销代理设置，否则依赖此代理的应用可能无法联网。${ca}`, '停止', () => {
      controller.stop();
      this.sync();
    });
  }

  private clearAll(): void {
    this.confirm('清空全部记录？', '同时删除实时、历史及收藏中的全部记录，包括未匹配当前筛选的记录。此操作无法撤销。', '清空', () => {
      controller.clear();
      this.navigate(this.tab);
    });
  }

  private transfer(importing: boolean): void {
    this.confirm(importing ? '从 HAR 导入？' : '导出全部记录？', importing ?
      '导入记录将合并到历史，可能挤出较早的记录和收藏。请仅选择可信文件。' :
      '导出全部保留记录，不受筛选限制。已省略正文并脱敏，路径等仍可能包含隐私，分享前请检查。',
      importing ? '选取文件' : '选择位置', () => {
        this.perform(async () => {
          const host = this.getUIContext().getHostContext() as common.UIAbilityContext;
          if (importing) await controller.importHar(host);
          else await controller.exportHar(host);
          if (!this.active) return;
          if (importing) this.navigate(1);
          this.getUIContext().getPromptAction().showToast({ message: importing ? '已导入历史' : '已导出 HAR' });
        });
      });
  }

  @Builder
  private header() {
    GlassCard() {
      Row({ space: 6 }) {
        GlassBackButton({ diameter: 40, icon: $r('app.media.cpa_back'), iconSize: 22 }).accessibilityText('返回')
          .onClick(() => { if (!this.back()) this.onExit(); })
        Text(this.tab === 0 ? '网络抓包' : TABS[this.tab]).layoutWeight(1).fontWeight(FontWeight.Bold)
          .maxLines(1).minFontSize(15).maxFontSize(21)
        if (this.busy) {
          LoadingProgress().width(26).height(26).color(BLUE)
        } else if (this.tab !== 3) {
          CpaAction({ label: '接口调试', inset: 10, onAction: () => { this.current = new ProxySession(); } })
        }
        if (!this.busy && this.running) {
          Text('停止').fontColor(RED).fontWeight(FontWeight.Medium).fontSize(14).height(40).padding({ left: 8, right: 8 })
            .onClick(() => this.stop())
        }
      }.width('100%').padding({ top: 5, bottom: 5, left: 4, right: 10 })
    }
  }

  @Builder
  private controls() {
    Row({ space: 8 }) {
      Column({ space: 4 }) {
        Row({ space: 7 }) {
          Circle().width(8).height(8).fill(!this.running ? MUTED : this.paused ? BLUE : GREEN)
          Text(this.running ? this.paused ? '暂停记录 · 仍在转发' : '记录中' : '未启动')
            .fontWeight(FontWeight.Bold).fontSize(15).fontColor(INK)
        }
        Text(this.address).fontSize(13).fontColor(MUTED).copyOption(CopyOptions.InApp).maxLines(2)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      CpaAction({ label: this.running ? this.paused ? '继续记录' : '暂停记录' : '开始抓包', primary: !this.running || this.paused,
        active: !this.busy, tall: 40, inset: 16, onAction: () => {
          if (this.running) { controller.togglePause(); this.sync(); }
          else this.start();
        } })
    }.width('100%')
    if (this.config.lan) {
      Text(`同网与热点设备可连 · 开热点时，代理主机填客户端 Wi-Fi 网关:${this.config.port}`)
        .fontSize(13).fontColor(MUTED).width('100%')
    }
    if (this.running && this.diagnostics) {
      Text(this.diagnostics).fontSize(13).fontColor(MUTED).width('100%')
    }
    Text(this.config.debugEnabled ? `HTTPS 解密 · 抓取 ${authSummary(this.config.debugHost)} ›` :
      this.config.lan ? '局域网 HTTPS 加密透传 · 无需安装 CA ›' : 'HTTPS 默认透传 · 设置解密与导出 CA ›')
      .fontSize(13).fontColor(this.config.debugEnabled ? RED : BLUE).width('100%').enabled(!this.busy)
      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      .onClick(() => this.navigate(3))
    if (this.certNotice) {
      Text(this.certNotice).fontSize(13).fontColor(RED).width('100%').enabled(!this.busy)
        .onClick(() => this.navigate(3))
    }
  }

  @Builder
  private numberTile(label: string, value: string, color: ResourceColor) {
    Column({ space: 4 }) {
      Text(value).fontWeight(FontWeight.Bold).maxLines(1).minFontSize(11).maxFontSize(17).fontColor(color)
      Text(label).fontSize(12).fontColor(MUTED)
    }.layoutWeight(1).padding({ top: 9, bottom: 9 })
  }

  @Builder
  private summary() {
    GlassCard() {
      Column({ space: 12 }) {
        if (this.tab === 0) {
          this.controls()
        } else if (this.tab === 1) {
          Row({ space: 6 }) {
            CpaAction({ label: '导入 HAR', wide: true, active: !this.busy, onAction: () => this.transfer(true) }).layoutWeight(1)
            CpaAction({ label: '导出 HAR', wide: true, active: !this.busy && this.retained > 0,
              onAction: () => this.transfer(false) }).layoutWeight(1)
          }.width('100%')
          Text('全部保留记录，最多 300 条。达到容量上限会淘汰旧记录，含收藏。').fontSize(13).fontColor(MUTED).width('100%')
        } else {
          Text('点会话右侧的星标可收藏或取消，收藏不单独归档。').fontSize(13).fontColor(MUTED).width('100%')
        }
        Row() {
          this.numberTile('匹配 / 总数', `${this.feed.rows.length}/${this.feed.total}`, BLUE)
          this.numberTile('错误', String(this.feed.errors), this.feed.errors > 0 ? RED : INK)
          this.numberTile('上传', sizeText(this.feed.up), INK)
          this.numberTile('下载', sizeText(this.feed.down), INK)
        }.width('100%').backgroundColor(ImmersiveStyles.inputBg()).borderRadius(12)
      }.padding(14).width('100%')
    }
  }

  @Builder
  private options(label: string, values: string[], field: string) {
    Row({ space: 8 }) {
      Text(label).fontSize(13).fontColor(MUTED)
      Scroll() {
        Row({ space: 6 }) {
          ForEach([''].concat(values), (value: string) => {
            CpaAction({ label: value || '全部', selected: this.filterValue(field) === value, inset: 11, tall: 34, fontSize: 13,
              onAction: () => { this.setFilterValue(field, value); this.applyFilter(); } })
          }, (value: string) => `${value}:${this.filterValue(field) === value}`)
        }
      }.layoutWeight(1).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).align(Alignment.Start)
    }.width('100%')
  }

  private filterValue(field: string): string {
    if (field === 'type') return this.filterType;
    if (field === 'method') return this.filterMethod;
    if (field === 'status') return this.filterStatus;
    if (field === 'source') return this.filterSource;
    return '';
  }

  private setFilterValue(field: string, value: string): void {
    if (field === 'type') this.filterType = value;
    else if (field === 'method') this.filterMethod = value;
    else if (field === 'status') this.filterStatus = value;
    else if (field === 'source') this.filterSource = value;
  }

  @Builder
  private search() {
    Row({ space: 8 }) {
      CpaSearch({ hint: this.searchBody ? '域名/通配、路径、正文' : '域名/通配、路径、状态码', value: this.keyword,
        onEdit: (v: string) => { this.keyword = v; this.applyFilter(); } }).layoutWeight(1)
      CpaAction({ label: this.filtering ? '收起' : '筛选', selected: this.filtering || !!this.filterType ||
        !!this.filterMethod || !!this.filterStatus || !!this.filterSource || !!this.filterHostPattern || this.searchBody, tall: 42,
        onAction: () => { this.filtering = !this.filtering; } })
    }.width('100%')
    if (this.filtering) {
      GlassCard() {
        Column({ space: 9 }) {
          Row({ space: 10 }) {
            Text('同时搜索请求和响应的文本预览').layoutWeight(1).fontSize(14).fontColor(INK)
            Toggle({ type: ToggleType.Switch, isOn: this.searchBody }).onChange((enabled: boolean) => {
              this.searchBody = enabled; this.applyFilter();
            })
          }.width('100%')
          Row({ space: 8 }) {
            Text('域名').fontSize(13).fontColor(MUTED)
            CpaSearch({ hint: '通配过滤，如 *.baidu.com', value: this.filterHostPattern,
              onEdit: (v: string) => { this.filterHostPattern = v; this.applyFilter(); } }).layoutWeight(1)
          }.width('100%')
          Text('支持 *.example.com（主域及子域）与 t*.baidu.com 标签通配；搜索框也可直接输入通配域名。')
            .fontSize(12).lineHeight(18).fontColor(MUTED).width('100%')
          this.options('类型', this.feed.types, 'type')
          this.options('方法', this.feed.methods, 'method')
          this.options('状态', ['1xx', '2xx', '3xx', '4xx', '5xx', '异常'], 'status')
          this.options('来源', this.feed.sources, 'source')
          CpaAction({ label: '重置全部条件', wide: true, onAction: () => {
            this.resetFilter(); this.rebuild();
          } })
        }.padding(12).width('100%')
      }
    }
  }

  @Builder
  private item(row: SessionRow) {
    Row({ space: 8 }) {
      Column({ space: 6 }) {
        Row({ space: 7 }) {
          Text(row.session.method).fontSize(12).fontWeight(FontWeight.Bold).fontColor(BLUE).maxLines(1)
            .constraintSize({ maxWidth: '32%' }).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(row.session.host || '未知域名').fontSize(15).fontWeight(FontWeight.Medium).fontColor(INK)
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(row.session.status ? `${row.session.status}` : '异常').fontSize(12).fontWeight(FontWeight.Bold)
            .fontColor(row.session.error || row.session.status >= 400 || !row.session.status ? RED : GREEN)
            .padding({ left: 7, right: 7, top: 3, bottom: 3 }).backgroundColor(ImmersiveStyles.inputBg()).borderRadius(7)
        }.width('100%')
        Text(row.path).fontSize(14).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(INK)
        Text(`${timeText(row.session.time)} · ${row.type} · ${row.session.duration} ms · ${sizeText(row.session.uploaded + row.session.downloaded)}`)
          .fontSize(12).fontColor(MUTED)
        if (row.session.error || row.session.truncated || row.session.source) {
          Text(`${row.session.error ? '异常 · ' : ''}${row.session.truncated ? '已截断 · ' : ''}${row.session.source || '未知来源'}`)
            .fontSize(12).fontColor(row.session.error ? RED : MUTED).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(1).onClick(() => { this.current = row.session; })
      Text(row.favorite ? '★' : '☆').fontSize(24).fontColor(row.favorite ? BLUE : MUTED).width(38).height(48)
        .textAlign(TextAlign.Center).accessibilityText(row.favorite ? '取消收藏' : '收藏').onClick(() => {
          controller.toggleFavorite(row.session.id); this.sync();
        })
    }.width('100%').padding({ top: 13, bottom: 13 })
    Divider().opacity(0.45)
  }

  @Builder
  private group(g: DomainSummary) {
    Row({ space: 10 }) {
      Column({ space: 5 }) {
        Text(g.host).fontSize(16).fontWeight(FontWeight.Medium).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(`${g.count} 条 · ${sizeText(g.bytes)} · ${g.errors} 错误`).fontSize(13).fontColor(MUTED)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
      Text('查看 ›').fontSize(14).fontColor(BLUE)
    }.width('100%').padding({ top: 14, bottom: 14 }).onClick(() => this.domain(g.host))
    Divider().opacity(0.45)
  }

  @Builder
  private records() {
    GlassCard() {
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          if (this.filterDomain) {
            GlassBackButton({ diameter: 34, ink: BLUE }).accessibilityText('返回域名列表')
              .onClick(() => this.domain(''))
            Text(this.filterDomain).fontSize(15).fontWeight(FontWeight.Bold).fontColor(BLUE).layoutWeight(1)
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).height(38).onClick(() => this.domain(''))
          } else {
            CpaAction({ label: '会话', selected: !this.grouped, onAction: () => { this.grouped = false; this.limit = PAGE; } })
            CpaAction({ label: `域名 ${this.feed.groups.length}`, selected: this.grouped,
              onAction: () => { this.grouped = true; this.limit = PAGE; } })
            Blank()
          }
          if (this.tab !== 2 && (this.retained || this.warning)) {
            Text('清空全部').fontSize(13).fontColor(RED).height(38).enabled(!this.busy).onClick(() => this.clearAll())
          }
        }.width('100%')
        if (this.feed.rows.length === 0) {
          Column({ space: 10 }) {
            Text(this.feed.total ? '没有匹配的会话' : this.tab === 2 ? '暂无收藏' : this.tab === 1 ? '暂无历史' :
              this.running ? this.paused ? '已暂停记录' : '等待代理请求' : '尚无本次记录').fontSize(17).fontWeight(FontWeight.Bold)
            if (this.feed.total) {
              CpaAction({ label: '清除筛选', onAction: () => { this.navigate(this.tab); } })
            } else if (this.tab === 0) {
              Text('启动后，请在客户端手动设置 HTTP 代理。未启用解密的 HTTPS 仅显示隧道信息，退出面板不会停止代理。')
                .fontSize(14).fontColor(MUTED).lineHeight(22).textAlign(TextAlign.Center)
              CpaAction({ label: '设置与使用说明', onAction: () => this.navigate(3) })
            }
          }.padding({ top: 20, bottom: 24, left: 8, right: 8 }).width('100%')
        } else if (this.grouped) {
          ForEach(this.feed.groups.slice(0, this.limit), (g: DomainSummary) => {
            this.group(g)
          }, (g: DomainSummary) => `${g.host}:${g.count}:${g.bytes}:${g.errors}`)
        } else {
          ForEach(this.feed.rows.slice(0, this.limit), (row: SessionRow) => {
            this.item(row)
          }, (row: SessionRow) => `${row.session.id}:${row.favorite}`)
        }
        if ((this.grouped ? this.feed.groups.length : this.feed.rows.length) > this.limit) {
          CpaAction({ label: '加载更多', wide: true, onAction: () => { this.limit += PAGE; } })
        }
      }.width('100%').padding(14)
    }
  }

  @Builder
  private tabs() {
    GlassCard() {
      Row() {
        ForEach(TABS, (title: string, i: number) => {
          Column({ space: 4 }) {
            if (i === 2) {
              Text('★').fontSize(21).height(22).fontColor(this.tab === i ? BLUE : MUTED)
            } else {
              Image(i === 0 ? $r('app.media.cpa_route') : i === 1 ? $r('app.media.cpa_logs') : $r('app.media.cpa_config'))
                .width(22).height(22).fillColor(this.tab === i ? BLUE : MUTED)
            }
            Text(title).fontSize(12).fontWeight(FontWeight.Bold).fontColor(this.tab === i ? BLUE : MUTED)
          }.layoutWeight(1).height(54).justifyContent(FlexAlign.Center).borderRadius(16)
            .backgroundColor(this.tab === i ? '#20246BFD' : Color.Transparent).onClick(() => {
              if (!this.busy && this.tab !== i) this.navigate(i);
            })
        })
      }.padding(5).width('100%')
    }
  }

  build() {
    Column() {
      if (this.current) {
        ProxyDetail({ session: this.current, onBack: () => { this.back(); },
          onReplay: (s: ProxySession) => { controller.add(s); } })
      } else {
        Column({ space: 8 }) {
          this.header()
          if (this.error || this.warning) {
            GlassCard() {
              Text(this.error || this.warning).fontSize(14).lineHeight(20).width('100%').padding(10)
                .backgroundColor('#28FF9400').onClick(() => { this.error = ''; })
            }
          }
          if (this.tab === 3) {
            PanelSettings({ initial: this.config, running: this.running, revision: this.settingsRevision,
              onApply: (cfg: ProxyConfig) => {
                this.config = cfg; this.error = ''; this.navigate(0);
              } }).layoutWeight(1)
          } else {
            Scroll(this.scroll) {
              Column({ space: 12 }) {
                this.summary()
                this.search()
                this.records()
              }.width('100%').padding({ top: 3, bottom: 10 })
            }.align(Alignment.Top).layoutWeight(1).width('100%').clip(true)
          }
          this.tabs()
        }.width('100%').height('100%').constraintSize({ maxWidth: 700 })
          .padding({ left: 12, right: 12, top: 6, bottom: 8 })
      }
    }.width('100%').height('100%')
  }
}
