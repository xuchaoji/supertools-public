import { rcp } from '@kit.RemoteCommunicationKit';

export interface CredentialRow {
  name: string;
  provider: string;
  index: string;
  status: string;
  disabled: boolean;
  issue: boolean;
}

interface CredentialWire {
  name?: string;
  provider?: string;
  type?: string;
  auth_index?: string;
  status?: string;
  unavailable?: boolean;
  disabled?: boolean;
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

export class CpamcClient {
  private session: rcp.Session = rcp.createSession({ requestConfiguration: {
    transfer: { autoRedirect: false, timeout: { connectMs: 6000, transferMs: 15000 } }
  } });
  private base: string;
  private key: string;

  constructor(base: string, key: string) {
    this.base = base;
    this.key = key;
  }

  close(): void {
    this.key = '';
    this.session.close();
  }

  private async call(path: string, body?: string): Promise<ApiReply> {
    const req = new rcp.Request(this.base + '/v8/management/credentials' + path, body ? 'PATCH' : 'GET', {
      'Authorization': 'Bearer ' + this.key, 'Content-Type': 'application/json', 'Cache-Control': 'no-store'
    }, body);
    let response: rcp.Response;
    try {
      response = await this.session.fetch(req);
    } catch {
      throw new Error('连接失败，请检查网络、证书或本机隧道。');
    }
    const code = response.statusCode;
    if (code === 401 || code === 403) throw new Error('管理密钥不正确或服务器禁止此来源访问。');
    if (code === 404) throw new Error('未找到 v8 管理接口，请检查地址及反向代理访问策略。');
    if (code < 200 || code >= 300) throw new Error(`请求失败（HTTP ${code}），请确认最终地址。`);
    const result = response.toJSON() as ApiReply | null;
    if (!result) throw new Error('返回的不是 v8 管理数据。');
    return result;
  }

  async list(): Promise<CredentialRow[]> {
    const files = (await this.call('')).files;
    if (!Array.isArray(files)) throw new Error('凭据列表格式不正确。');
    // Never retain account, token, metadata or raw error details in view state.
    return files.map((file: CredentialWire): CredentialRow => {
      if (!file || !label(file.name)) throw new Error('凭据缺少名称。');
      const status = label(file.status);
      const disabled = file.disabled === true || status === 'disabled';
      return { name: label(file.name), provider: label(file.provider) || label(file.type) || '其他',
        index: label(file.auth_index), status: status || '未知', disabled: disabled,
        issue: !disabled && (file.unavailable === true || status === 'error' || status === 'unavailable') };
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
