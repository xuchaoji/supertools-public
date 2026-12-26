import { rcp } from '@kit.RemoteCommunicationKit';
import { quotaBody, QuotaLine, quotaLines } from './CpaQuota';

export interface CredentialRow {
  quotaKind?: string;
  plugin?: string;
  name: string;
  provider: string;
  index: string;
  status: string;
  disabled: boolean;
  issue: boolean;
  quotaBlocked: boolean;
  retryAt: number;
  requiresSignIn: boolean;
  success: number;
  failed: number;
  recent: number[];
  priority?: number;
}

interface RequestBucket { success: number; failed: number }

function count(value?: number | string): number {
  const n = Number(value);
  return Number.isSafeInteger(n) && n >= 0 ? n : 0;
}

interface AccountRef { chatgpt_account_id?: string; chatgptAccountId?: string }
interface CooldownWire {
  scope?: string;
  reason?: string;
  retry_at?: string;
  remaining_seconds?: number;
  model_key?: string;
  http_status?: number;
}
interface StatusErrorWire { resets_at?: number }
interface StatusMessageWire { error?: StatusErrorWire }
interface CredentialWire extends AccountRef {
  quota_plugin_id?: string;
  quota_provider?: string;
  id_token?: AccountRef;
  attributes?: AccountRef;
  metadata?: AccountRef;
  name?: string;
  provider?: string;
  type?: string;
  auth_index?: string | number;
  priority?: number;
  success?: number | string;
  failed?: number | string;
  recent_requests?: RequestBucket[];
  status?: string;
  unavailable?: boolean;
  disabled?: boolean;
  quota_blocked?: boolean;
  recovery_stage?: string;
  next_retry_after?: string;
  cooldowns?: CooldownWire[];
  status_message?: string;
  requires_sign_in?: boolean;
}
interface ModelWire { id: string }
interface ApiReply {
  files?: CredentialWire[];
  models?: ModelWire[];
  disabled?: boolean;
}

// Only accept explicit origins / simple reverse proxy prefixes. Never send a key to a redirect.
export function cpamcBase(input: string): string {
  const base = input.trim().replace(/\/+$/, '').replace(/\/(management\.html|v8\/management)$/, '');
  const match = /^(https?):\/\/([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*|\[::1\])(?::([0-9]{1,5}))?(?:\/[a-zA-Z0-9_-]+)*$/.exec(base);
  if (!match || (match[3] && (Number(match[3]) < 1 || Number(match[3]) > 65535))) return '';
  if (match[1] === 'http' && !['127.0.0.1', 'localhost', '[::1]'].includes(match[2])) return '';
  return base;
}

function label(value: string | undefined): string {
  return typeof value === 'string' ? value : '';
}

function parseTime(value: string | undefined): number {
  if (typeof value !== 'string' || !value) return 0;
  const time = Date.parse(value);
  return Number.isFinite(time) && time > 0 ? time : 0;
}

function quotaRetryAt(file: CredentialWire): number {
  const cooldowns = Array.isArray(file.cooldowns) ? file.cooldowns : [];
  let retry = 0;
  for (const item of cooldowns) {
    if (!item) continue;
    const reason = label(item.reason);
    if (reason !== 'credential_quota' && reason !== 'quota') continue;
    const time = parseTime(item.retry_at);
    if (time > 0 && (!retry || time < retry)) retry = time;
  }
  if (!retry) retry = parseTime(file.next_retry_after);
  if (!retry && typeof file.status_message === 'string' && file.status_message) {
    try {
      const parsed = JSON.parse(file.status_message) as StatusMessageWire;
      const resets = parsed && parsed.error ? parsed.error.resets_at : undefined;
      if (typeof resets === 'number' && Number.isFinite(resets) && resets > 0) retry = resets * 1000;
    } catch (_) {
      // 非 JSON 状态消息不参与时间解析。
    }
  }
  return retry;
}

export interface ConfigSnapshot {
  data: Record<string, Object>;
  etag: string;
}

export class CpamcClient {
  private session: rcp.Session = rcp.createSession({ requestConfiguration: {
    transfer: { autoRedirect: false, timeout: { connectMs: 6000, transferMs: 15000 } }
  } });
  private base: string;
  private key: string;
  private accounts: Map<string, string> = new Map();

  constructor(base: string, key: string) {
    this.base = base;
    this.key = key;
  }

  close(): void {
    this.accounts.clear();
    this.key = '';
    this.session.close();
  }

  async quota(row: CredentialRow): Promise<QuotaLine[]> {
    if (!row.index || !row.quotaKind || row.disabled) throw new Error('该凭据不能查询额度');
    if (row.quotaKind === 'plugin' && row.plugin && /^[\w-]+$/.test(row.plugin)) {
      return quotaLines('plugin', await this.request(`/plugins/${row.plugin}/quota`, 'POST', JSON.stringify({auth_index: row.index})));
    }
    const body = quotaBody(row.quotaKind, row.index, this.accounts.get(row.index) || '');
    return quotaLines(row.quotaKind, await this.request('/requests/api-call', 'POST', body));
  }

  private async exchange(path: string, method: 'GET' | 'PUT' | 'PATCH' | 'POST', body?: string, etag?: string): Promise<rcp.Response> {
    if (!this.key || !path.startsWith('/') || path.includes('..')) throw new Error('连接已关闭或路径无效。');
    const headers: rcp.RequestHeaders = {
      'Authorization': 'Bearer ' + this.key, 'Content-Type': 'application/json', 'Cache-Control': 'no-store'
    };
    if (etag) headers['If-Match'] = etag;
    const req = new rcp.Request(this.base + '/v8/management' + path, method, headers, body);
    let response: rcp.Response;
    try {
      response = await this.session.fetch(req);
    } catch {
      throw new Error('连接失败，请检查网络、证书或本机隧道。');
    }
    const code = response.statusCode;
    if (code === 401 || code === 403) throw new Error('管理密钥不正确或服务器禁止此来源访问。');
    if (code === 404) throw new Error('管理接口不存在（404），请检查服务版本和代理路径。');
    if (code === 412 || code === 409) throw new Error('配置已变化，请刷新后重新确认。');
    if (code === 428) throw new Error('服务要求配置版本标记，请检查代理是否保留 If-Match。');
    if (code < 200 || code >= 300) throw new Error(`请求失败（HTTP ${code}），请确认最终地址。`);
    return response;
  }

  async configSnapshot(): Promise<ConfigSnapshot> {
    const response = await this.exchange('/config', 'GET');
    const data = response.toJSON();
    if (!data || Array.isArray(data) || typeof data !== 'object') throw new Error('服务未返回有效的 v8 配置对象。');
    const headers = response.headers;
    const name = Object.keys(headers).find((k: string) => k.toLowerCase() === 'etag');
    const raw = name ? headers[name] : undefined;
    const etag = Array.isArray(raw) ? raw[0] : raw;
    return { data: data as Record<string, Object>, etag: etag?.trim() || '' };
  }

  async patchConfig(patch: Object, etag: string): Promise<void> {
    if (!etag || etag === '*' || /[\r\n]/.test(etag)) throw new Error('缺少有效 ETag，已阻止覆盖配置。');
    await this.exchange('/config', 'PATCH', JSON.stringify(patch), etag);
  }

  async request(path: string, method: 'GET' | 'PUT' | 'PATCH' | 'POST' = 'GET', body?: string): Promise<Object> {
    const response = await this.exchange(path, method, body);
    if (response.statusCode === 204 || path === '/credentials/refresh') return {} as ApiReply;
    const result = response.toJSON();
    if (!result) throw new Error('返回的不是 v8 管理数据。');
    return result;
  }

  private async call(path: string, body?: string): Promise<ApiReply> {
    return await this.request('/credentials' + path, body ? 'PATCH' : 'GET', body) as ApiReply;
  }

  async renew(row: CredentialRow): Promise<void> {
    await this.request('/credentials/refresh', 'POST', JSON.stringify({name: row.name, auth_index: row.index || undefined}));
  }

  async setPriority(row: CredentialRow, priority: number): Promise<void> {
    await this.request('/credentials/fields', 'PATCH', JSON.stringify({name: row.name, priority: priority}));
  }

  async list(): Promise<CredentialRow[]> {
    const files = (await this.call('')).files;
    if (!Array.isArray(files)) throw new Error('凭据列表格式不正确。');
    this.accounts.clear();
    // Never retain account, token, metadata or raw error details in view state.
    return files.map((file: CredentialWire): CredentialRow => {
      if (!file || !label(file.name)) throw new Error('凭据缺少名称。');
      const status = label(file.status);
      const disabled = file.disabled === true || status === 'disabled';
      const index = typeof file.auth_index === 'number' ? String(file.auth_index) : label(file.auth_index);
      const cooldowns = Array.isArray(file.cooldowns) ? file.cooldowns : [];
      const cooling = file.quota_blocked === true || label(file.recovery_stage) === 'quota_blocked' ||
        cooldowns.some((item: CooldownWire) => !!item && (label(item.reason) === 'credential_quota' || label(item.reason) === 'quota'));
      const quotaBlocked = !disabled && cooling;
      const requiresSignIn = file.requires_sign_in === true;
      const plugin = label(file.quota_plugin_id);
      const candidates = [label(file.quota_provider), label(file.type), label(file.provider)];
      const kind = /^[\w-]+$/.test(plugin) ? 'plugin' : candidates.some((s: string) => /^kimi[-_.]ai$/i.test(s)) ? 'kimi-ai' : candidates.map((s: string) => s.toLowerCase())
        .find((s: string) => ['codex', 'claude', 'kimi'].includes(s));
      if (kind === 'codex' && index) {
        const id = file.chatgpt_account_id || file.chatgptAccountId || file.id_token?.chatgpt_account_id ||
          file.metadata?.chatgpt_account_id || file.attributes?.chatgpt_account_id;
        if (typeof id === 'string') this.accounts.set(index, id);
      }
      return { name: label(file.name), provider: label(file.provider) || label(file.type) || '其他',
        index: index, quotaKind: kind, plugin: plugin,
        status: status || '未知', disabled: disabled, success: count(file.success), failed: count(file.failed),
        quotaBlocked: quotaBlocked, retryAt: quotaBlocked ? quotaRetryAt(file) : 0, requiresSignIn: requiresSignIn,
        priority: typeof file.priority === 'number' ? file.priority : undefined,
        recent: Array.isArray(file.recent_requests) ? file.recent_requests.slice(-20).map((b: RequestBucket) =>
          !b ? 0 : count(b.failed) ? (count(b.success) ? 2 : -1) : count(b.success) ? 1 : 0) : [],
        issue: !disabled && !quotaBlocked &&
          (file.unavailable === true || status === 'error' || status === 'unavailable' || requiresSignIn) };
    });
  }

  async models(name: string): Promise<string[]> {
    const models = (await this.call('/models?name=' + encodeURIComponent(name))).models;
    if (!Array.isArray(models)) throw new Error('模型列表格式不正确。');
    return models.filter((model: ModelWire) => !!model && !!label(model.id)).map((model: ModelWire) => model.id);
  }

  async toggle(row: CredentialRow): Promise<void> {
    const result = await this.call('/status', JSON.stringify({ name: row.name, disabled: !row.disabled,
      auth_index: row.index || undefined }));
    if (result.disabled !== !row.disabled) throw new Error('服务器未确认新状态。');
  }
}
