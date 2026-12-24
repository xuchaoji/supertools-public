import { ProxyConfig } from './Models';
import { validHost, ipv4 } from './EngineHttp';

function splitRules(text: string): string[] {
  return text.split(/[,，\n]/).map((v: string) => v.trim().toLowerCase()).filter((v: string) => !!v);
}

function validRule(rule: string): boolean {
  const wildcard = rule.startsWith('*.');
  const host = wildcard ? rule.slice(2) : rule;
  if (!validHost(host) || ipv4(host)) return false;
  // Disallow broad country-code registries, e.g. *.co.uk or *.com.cn.
  return !wildcard || !/^(ac|co|com|edu|gov|mil|net|org)\.[a-z]{2}$/.test(host);
}

export function validateDebug(c: ProxyConfig): string {
  if (!c.debugEnabled) return '';
  if (c.lan || c.upstreamHost.trim()) return 'HTTPS 调试仅限本机直连，请关闭局域网和上游代理';
  const allow = splitRules(c.debugHost);
  if (!allow.length) return '请至少填写一个明确授权的测试域名';
  const rules = allow.concat(splitRules(c.debugExclude));
  if (rules.length > 24) return 'HTTPS 授权和排除合计最多 24 条';
  if (!rules.every(validRule)) return '仅支持完整域名或 *.example.com，不支持全局通配、IP 或路径';
  return '';
}

function match(host: string, rule: string): boolean {
  return rule.startsWith('*.') ? host.endsWith(rule.slice(1)) : host === rule;
}

export function shouldDebug(host: string, c: ProxyConfig): boolean {
  if (!c.debugEnabled || validateDebug(c) || !validHost(host) || ipv4(host)) return false;
  if (splitRules(c.debugExclude).some((r: string) => match(host, r))) return false;
  const include = splitRules(c.include);
  const excluded = splitRules(c.exclude).concat(splitRules(c.block));
  const covers = (rule: string): boolean => {
    const base = rule.replace(/^\*\./, '').replace(/\.$/, '');
    return host === base || host.endsWith('.' + base);
  };
  if (excluded.some(covers) || (include.length && !include.some(covers))) return false;
  return splitRules(c.debugHost).some((r: string) => match(host, r));
}
