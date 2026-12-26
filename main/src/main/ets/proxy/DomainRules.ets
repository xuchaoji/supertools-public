// 抓包记录的域名规则：支持完整域名、*.example.com 与标签内 * 通配。
// 为避免误放行，拒绝空规则、全局 *、协议、端口、路径和空白字符。

export function normalizeHostName(host: string): string {
  return host.trim().toLowerCase().replace(/:\d+$/, '').replace(/\.$/, '');
}

export function splitDomainRules(text: string): string[] {
  const out: string[] = [];
  for (const raw of text.split(/[,，\n]/)) {
    const item = raw.trim().toLowerCase().replace(/\.$/, '');
    if (item && !out.includes(item)) out.push(item);
  }
  return out;
}

function validLabel(label: string): boolean {
  if (!label || label.length > 63) return false;
  if (label === '*') return true;
  if (!/^[a-z0-9*]([a-z0-9*-]*[a-z0-9*])?$/.test(label)) return false;
  return !label.includes('*') || /[a-z0-9]/.test(label);
}

export function validDomainPattern(rule: string): boolean {
  const value = rule.trim().toLowerCase().replace(/\.$/, '');
  if (!value || value === '*' || value.length > 253) return false;
  if (/[\/:?#@\s\\]/.test(value)) return false;
  const labels = value.split('.');
  if (labels.length < 2) return false;
  let concrete = 0;
  for (const label of labels) {
    if (!validLabel(label)) return false;
    if (label !== '*') concrete++;
  }
  return concrete > 0;
}

function escapeRegex(text: string): string {
  return text.replace(/[.+?^${}()|[\]\\]/g, '\\$&');
}

// 记录过滤、排除与阻止：不带 * 的域名匹配主域及子域；*.example.com 同样匹配主域及子域；
// 标签内使用 * 时按通配匹配整个主机名（如 t*.baidu.com）。
export function hostMatchesPattern(host: string, rule: string): boolean {
  const name = normalizeHostName(host);
  let pattern = rule.trim().toLowerCase().replace(/\.$/, '');
  if (!name || !pattern || pattern === '*') return false;
  pattern = pattern.replace(/^\*\./, '');
  if (!pattern.includes('*')) return name === pattern || name.endsWith('.' + pattern);
  const body = pattern.split('*').map((part: string) => escapeRegex(part)).join('[a-z0-9.-]*');
  try {
    return new RegExp('^' + body + '$').test(name);
  } catch (_) {
    return false;
  }
}
