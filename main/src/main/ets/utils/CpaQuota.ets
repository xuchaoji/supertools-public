import { extraQuota, resetTime } from './CpaQuotaExtra';

export interface QuotaLine { title: string; remaining: number; reset: number }
interface UsageWindow {
  used_percent?: number;
  limit_window_seconds?: number;
  reset_at?: number;
  reset_after_seconds?: number;
  utilization?: number;
  resets_at?: string;
}
interface Limit { primary_window?: UsageWindow; secondary_window?: UsageWindow }
interface Usage {
  rate_limit?: Limit;
  code_review_rate_limit?: Limit;
  additional_rate_limits?: Additional[];
}
interface Additional { rate_limit?: Limit }
interface Relay { status_code?: number; body?: Object }

export function resetHint(reset: number, now: number): string {
  if (!Number.isFinite(reset) || reset <= 0) return '';
  const delta = reset - now;
  if (delta <= 0) return '已到重置时间，请刷新额度';
  if (delta < 60000) return '不到 1 分钟后重置';
  const minutes = Math.floor(delta / 60000);
  const hours = Math.floor(minutes / 60);
  const days = Math.floor(hours / 24);
  if (days > 0) return `${days} 天` + (hours % 24 ? ` ${hours % 24} 小时` : '') + '后重置';
  if (hours > 0) return `${hours} 小时` + (minutes % 60 ? ` ${minutes % 60} 分钟` : '') + '后重置';
  return `${minutes} 分钟后重置`;
}

function addWindow(out: QuotaLine[], title: string, w?: UsageWindow): void {
  if (!w) return;
  const used = w.used_percent ?? w.utilization;
  if (typeof used !== 'number' || !Number.isFinite(used) || used < 0) return;
  out.push({title: title, remaining: Math.max(0, Math.round((100 - used) * 10) / 10), reset: resetTime(w, Date.now())});
}

function addLimit(out: QuotaLine[], prefix: string, limit?: Limit): void {
  if (!limit) return;
  const windows = [limit.primary_window, limit.secondary_window];
  windows.forEach((w: UsageWindow | undefined, i: number) => {
    if (!w) return;
    const secs = w.limit_window_seconds;
    const span = secs && secs > 0 ? (secs % 86400 === 0 ? `${secs / 86400} 天` : `${Math.round(secs / 60)} 分钟`) : `窗口 ${i + 1}`;
    addWindow(out, prefix + (secs === 18000 ? '5 小时' : span), w);
  });
}

export function quotaLines(kind: string, reply: Object): QuotaLine[] {
  if (kind === 'plugin') return extraQuota(reply, true);
  const envelope = reply as Relay;
  const status = Number(envelope.status_code);
  if (status === 429) throw new Error('上游限流，请稍后重试');
  if (status === 401 || status === 403) throw new Error('上游未授权，请检查凭据及套餐');
  if (!(status >= 200 && status < 300)) throw new Error('上游查询失败');
  let body = envelope.body;
  if (typeof body === 'string') {
    try { body = JSON.parse(body) as Object; } catch { throw new Error('额度响应不是 JSON'); }
  }
  if (!body || typeof body !== 'object') return [];
  if (kind === 'kimi' || kind === 'kimi-ai') return extraQuota(body, false);
  const lines: QuotaLine[] = [];
  if (kind === 'codex') {
    const usage = body as Usage;
    addLimit(lines, '', usage.rate_limit);
    addLimit(lines, '代码审查 · ', usage.code_review_rate_limit);
    if (Array.isArray(usage.additional_rate_limits)) {
      usage.additional_rate_limits.slice(0, 12).forEach((v: Additional, i: number) => addLimit(lines, `附加 ${i+1} · `, v?.rate_limit));
    }
  } else if (kind === 'claude') {
    const fields = ['five_hour', 'seven_day', 'seven_day_opus', 'seven_day_sonnet', 'seven_day_oauth_apps', 'seven_day_cowork'];
    const names = ['5 小时', '7 天', 'Opus · 7 天', 'Sonnet · 7 天', 'OAuth · 7 天', 'Cowork · 7 天'];
    fields.forEach((k: string, i: number) => addWindow(lines, names[i], (body as Record<string, UsageWindow>)[k]));
  }
  return lines;
}

export function quotaBody(kind: string, index: string, account: string): string {
  const header: Record<string, string> = { 'Authorization': 'Bearer $TOKEN$', 'Accept': 'application/json', 'Content-Type': 'application/json' };
  let url = '';
  if (kind === 'codex') {
    url = 'https://chatgpt.com/backend-api/wham/usage';
    if (/^[a-zA-Z0-9_-]{1,128}$/.test(account)) header['Chatgpt-Account-Id'] = account;
  } else if (kind === 'claude') {
    url = 'https://api.anthropic.com/api/oauth/usage';
    header['anthropic-beta'] = 'oauth-2025-04-20';
  } else if (kind === 'kimi-ai') {
    url = 'https://api.kimi.ai/coding/v1/usages';
  } else if (kind === 'kimi') {
    url = 'https://api.kimi.com/coding/v1/usages';
  } else throw new Error('暂不支持该提供商');
  return JSON.stringify({authIndex: index, method: 'GET', url: url, header: header});
}
