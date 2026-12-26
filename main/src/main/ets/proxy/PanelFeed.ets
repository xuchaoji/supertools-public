import { ProxySession } from './Models';
import { hostMatchesPattern, normalizeHostName } from './DomainRules';

export function sizeText(n: number): string {
  if (n < 1024) return `${n} B`;
  if (n < 1048576) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / 1048576).toFixed(1)} MB`;
}

export function timeText(at: number): string {
  const d = new Date(at);
  const pad = (v: number): string => String(v).padStart(2, '0');
  return `${pad(d.getMonth() + 1)}/${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`;
}

function contentType(s: ProxySession): string {
  if (s.frames.length || s.protocol === 'WS' || s.protocol === 'WSS') return 'WebSocket';
  if (s.method === 'CONNECT') return '隧道';
  const match = /(?:^|\n)content-type:\s*([^;\r\n]+)/i.exec(s.responseHeaders);
  const mime = match ? match[1].toLowerCase() : '';
  if (mime.includes('json')) return 'JSON';
  if (mime.startsWith('image/')) return '图片';
  if (mime.includes('html')) return '网页';
  if (mime.includes('javascript') || mime.includes('css')) return '脚本样式';
  if (mime.startsWith('audio/') || mime.startsWith('video/')) return '音视频';
  if (mime.startsWith('text/') || mime.includes('xml')) return '文本';
  return '其他';
}

export class PanelFilter {
  keyword: string = '';
  searchBody: boolean = false;
  type: string = '';
  method: string = '';
  status: string = '';
  source: string = '';
  domain: string = '';
  hostPattern: string = '';
}

export class DomainSummary {
  host: string = '';
  count: number = 0;
  bytes: number = 0;
  errors: number = 0;
}

export class SessionRow {
  session: ProxySession;
  type: string;
  favorite: boolean;
  path: string;
  constructor(s: ProxySession, type: string) {
    this.session = s;
    this.type = type;
    this.favorite = s.favorite;
    // 列表不显示查询参数值。详情里由用户主动展开。
    this.path = s.method === 'CONNECT' ? 'CONNECT · 加密透传' :
      (s.url.split(/[?#]/)[0].replace(/^(https?|wss?):\/\/[^/]+/i, '') || '/');
  }
}

// 一次刷新使用同一份快照计算列表、可选项和统计，避免为每个计数重新扫描头部。
export class PanelFeed {
  rows: SessionRow[] = [];
  groups: DomainSummary[] = [];
  types: string[] = [];
  methods: string[] = [];
  sources: string[] = [];
  total: number = 0;
  errors: number = 0;
  up: number = 0;
  down: number = 0;

  constructor(items: ProxySession[], tab: number, since: number, f: PanelFilter) {
    const hosts = new Map<string, DomainSummary>();
    const types = new Set<string>();
    const methods = new Set<string>();
    const sources = new Set<string>();
    const q = f.keyword.trim().toLowerCase();
    const pattern = f.hostPattern.trim().toLowerCase();
    for (const s of items) {
      if (tab === 0 && (!since || s.time < since || s.source === 'HAR')) continue;
      if (tab === 2 && !s.favorite) continue;
      this.total++;
      const type = contentType(s);
      const source = s.source || '未知来源';
      const host = normalizeHostName(s.host) || '未知域名';
      types.add(type);
      methods.add(s.method);
      sources.add(source);
      if ((f.type && type !== f.type) || (f.method && s.method !== f.method) ||
        (f.source && source !== f.source) || (f.domain && f.domain !== host) ||
        (pattern && !hostMatchesPattern(host, pattern))) continue;
      const failed = !!s.error || s.status === 0;
      const status = failed ? '异常' : `${Math.floor(s.status / 100)}xx`;
      if (f.status && f.status !== status) continue;
      const wildcardHit = q.includes('*') && hostMatchesPattern(host, q);
      if (q && !wildcardHit && !`${s.method} ${host} ${s.url} ${source} ${s.status} ${s.error}`.toLowerCase().includes(q)) {
        if (!f.searchBody) continue;
        const requestMatch = !s.requestBase64 && s.requestBody.toLowerCase().includes(q);
        if (!requestMatch && (s.responseBase64 || !s.responseBody.toLowerCase().includes(q))) continue;
      }
      const group = hosts.get(host) || new DomainSummary();
      group.host = host;
      group.count++;
      group.bytes += s.uploaded + s.downloaded;
      if (failed || s.status >= 400) {
        this.errors++;
        group.errors++;
      }
      hosts.set(host, group);
      this.up += s.uploaded;
      this.down += s.downloaded;
      this.rows.push(new SessionRow(s, type));
    }
    this.groups = Array.from(hosts.values()).sort((a: DomainSummary, b: DomainSummary) => b.count - a.count);
    this.types = Array.from(types).sort();
    this.methods = Array.from(methods).sort();
    this.sources = Array.from(sources).sort();
  }
}
