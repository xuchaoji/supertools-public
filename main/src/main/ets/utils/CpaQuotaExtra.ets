import { QuotaLine } from './CpaQuota';

type QuotaFields = Record<string, Object>;

function fields(value?: Object): QuotaFields {
  return value && typeof value === 'object' && !Array.isArray(value) ? value as QuotaFields : {} as QuotaFields;
}

function entries(value: Object): Object[] {
  return Array.isArray(value) ? value as Object[] : [];
}

function positiveOrZero(value: Object): number {
  if (typeof value !== 'number' && !(typeof value === 'string' && /^\d+(\.\d+)?$/.test(value.trim()))) return -1;
  const n = Number(value);
  return Number.isFinite(n) && n >= 0 ? n : -1;
}

function localTime(ms: number): string {
  const date = new Date(ms);
  if (!Number.isFinite(date.getTime())) return '';
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  const hour = String(date.getHours()).padStart(2, '0');
  const minute = String(date.getMinutes()).padStart(2, '0');
  return `${date.getFullYear()}-${month}-${day} ${hour}:${minute}`;
}

function resetTime(data: QuotaFields, now: number): string {
  for (const key of ['reset_at', 'resetAt', 'reset_time', 'resetTime']) {
    const raw = data[key];
    if (typeof raw === 'string' && /^\d{4}-\d{2}-\d{2}T\d\d:\d\d/.test(raw)) {
      const ms = Date.parse(raw.replace(/(\.\d{3})\d+/, '$1'));
      if (Number.isFinite(ms)) return localTime(ms);
    }
  }
  for (const key of ['reset_in', 'resetIn', 'ttl']) {
    const seconds = positiveOrZero(data[key]);
    if (seconds > 0) return localTime(now + seconds * 1000);
  }
  return '';
}

function kimiWindow(item: QuotaFields, detail: QuotaFields, index: number): string {
  const win = fields(item['window']);
  const duration = positiveOrZero(win['duration'] ?? item['duration'] ?? detail['duration']);
  const unit = win['timeUnit'] ?? item['timeUnit'] ?? detail['timeUnit'] ?? 'MINUTE';
  if (duration > 0 && Number.isInteger(duration) && duration <= 604800 && typeof unit === 'string') {
    switch (unit.trim().toUpperCase().replace(/^TIME_UNIT_/, '').replace(/S$/, '')) {
      case 'SECOND': return `${duration} 秒额度`;
      case 'MINUTE': return duration % 60 === 0 ? `${duration / 60} 小时额度` : `${duration} 分钟额度`;
      case 'HOUR': return `${duration} 小时额度`;
      case 'DAY': return `${duration} 天额度`;
      case 'WEEK': return `${duration} 周额度`;
    }
  }
  return `窗口 ${index + 1}`;
}

function appendKimi(rows: QuotaLine[], data: QuotaFields, title: string, now: number): void {
  const limit = positiveOrZero(data['limit']);
  if (limit <= 0) return;
  const used = positiveOrZero(data['used']);
  const left = used >= 0 ? Math.max(0, limit - used) : positiveOrZero(data['remaining']);
  if (left < 0 || left > limit) return;
  rows.push({ title: title, remaining: Math.round(left / limit * 100), reset: resetTime(data, now) });
}

function pluginRows(data: QuotaFields, now: number): QuotaLine[] {
  const rows: QuotaLine[] = [];
  entries(data['groups']).forEach((value: Object, i: number) => {
    entries(fields(value)['buckets']).forEach((raw: Object, j: number) => {
      const bucket = fields(raw);
      const fraction = positiveOrZero(bucket['remainingFraction'] ?? bucket['remaining_fraction']);
      if (fraction < 0 || fraction > 1) return;
      const window = bucket['window'];
      const period = typeof window === 'string' ? window.trim().toLowerCase() : '';
      const name = ['5h', 'five-hour', 'five_hour'].includes(period) ? '5 小时' :
        ['week', 'weekly'].includes(period) ? '每周' : `窗口 ${j + 1}`;
      rows.push({ title: `分组 ${i + 1} · ${name}`, remaining: Math.round(fraction * 100), reset: resetTime(bucket, now) });
    });
  });
  // Plugin summary values can be balances, counts or costs. Only explicit remaining percentages fit QuotaLine.
  entries(data['summary']).forEach((raw: Object, i: number) => {
    const metric = fields(raw);
    const key = metric['key'];
    const label = metric['label'];
    const value = metric['value'];
    if (typeof key !== 'string' || typeof label !== 'string' || !label.trim() || metric['format'] === 'currency' ||
      metric['unit'] !== '%' || typeof value !== 'number' || !Number.isFinite(value) || value < 0 || value > 100) return;
    if (!/^remaining(?:_percent|_percentage)?$/i.test(key.trim())) return;
    rows.push({ title: `剩余额度 ${i + 1}`, remaining: Math.round(value), reset: '' });
  });
  return rows;
}

export function extraQuota(payload: Object, plugin: boolean): QuotaLine[] {
  const data = fields(payload);
  const now = Date.now();
  if (plugin) return pluginRows(data, now);
  const rows: QuotaLine[] = [];
  entries(data['limits']).forEach((raw: Object, index: number) => {
    const item = fields(raw);
    const detail = fields(item['detail'] ?? item);
    appendKimi(rows, detail, kimiWindow(item, detail, index), now);
  });
  appendKimi(rows, fields(data['usage']), '周额度', now);
  const month = fields(fields(data['usages'])['limit_month_total']);
  const ratio = positiveOrZero(month['used_ratio']);
  if (ratio >= 0 && ratio <= 1) {
    rows.push({ title: '月额度', remaining: 100 - Math.round(ratio * 100), reset: resetTime(month, now) });
  }
  return rows;
}
