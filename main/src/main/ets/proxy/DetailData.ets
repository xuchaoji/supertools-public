import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { ProxySession } from './Models';

export const METHODS: http.RequestMethod[] = [http.RequestMethod.GET, http.RequestMethod.POST,
  http.RequestMethod.PUT, http.RequestMethod.DELETE, http.RequestMethod.HEAD];
export const TYPES: string[] = ['application/json', 'text/plain', 'application/x-www-form-urlencoded'];

// The editor never imports headers from observed traffic. Keep transport and credential fields out.
export function testHeaders(input: string): Record<string, string> {
  const result: Record<string, string> = {};
  if (input.length > 4096) throw new Error('测试头过长');
  for (const line of input.split(/\r?\n/)) {
    if (!line.trim()) continue;
    const match = /^(Accept|Accept-Language|Cache-Control|If-None-Match|If-Modified-Since|X-Request-ID|X-Test-[A-Za-z0-9-]{1,32}): *([\x20-\x7e]{1,512})$/i.exec(line);
    if (!match || !match[2].trim() || /token|secret|password|auth|cookie|key/i.test(match[1])) {
      throw new Error('测试头格式不正确或名称不在允许列表');
    }
    const name = match[1].toLowerCase();
    if (result[name] !== undefined) throw new Error('测试头名称重复');
    result[name] = match[2].trim();
  }
  return result;
}

export function originOf(address: string): string {
  if (address.length > 4096 || /[\s\\#\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]/.test(address)) return '';
  const match = /^(https?:\/\/)([a-z0-9._-]+|\[[a-f0-9:]+\])(?::([0-9]{1,5}))?(?=[/?]|$)/i.exec(address);
  if (!match || (match[3] && (Number(match[3]) < 1 || Number(match[3]) > 65535))) return '';
  return match[0];
}

function mimeOf(headers: string): string {
  const match = /^content-type:[ \t]*([^;\s]+)/im.exec(headers);
  return match ? match[1].toLowerCase() : '';
}

// Export a command template, never interpolate arbitrary headers or entity data into shell syntax.
export function curlTemplate(s: ProxySession): string {
  const origin = originOf(s.url);
  if (!origin || !/^(GET|HEAD|POST|PUT|DELETE|OPTIONS|PATCH)$/.test(s.method)) return '';
  const type = mimeOf(s.requestHeaders);
  const flag = TYPES.includes(type) ? ` -H 'Content-Type: ${type}'` : '';
  const path = s.url.slice(origin.length).split('?')[0];
  const safePath = path.split('/').map((part: string) => /^[a-zA-Z0-9._~-]{0,20}$/.test(part) ? part : 'REDACTED').join('/');
  const method = s.method === 'HEAD' ? '-I' : `-X ${s.method}`;
  return `curl -q -g ${method}${flag} --url '${origin}${safePath}'`;
}

function headerText(headers: Object): string {
  const map = headers as Record<string, Object>;
  return Object.keys(map).map((key: string) => `${key}: ${String(map[key])}`).join('\n');
}

export function saveResponse(s: ProxySession, response: http.HttpResponse): void {
  s.status = response.responseCode;
  s.responseHeaders = headerText(response.header);
  const bytes = new Uint8Array(response.result as ArrayBuffer);
  s.downloaded = bytes.length;
  const mime = mimeOf(s.responseHeaders);
  if (!bytes.length) return;
  if (!mime || mime.startsWith('text/') || /json|xml|javascript|urlencoded/.test(mime)) {
    try {
      s.truncated = bytes.length > 65536;
      let end = Math.min(65536, bytes.length);
      while (end < bytes.length && end > 0 && (bytes[end] & 0xc0) === 0x80) end--;
      s.responseBody = util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes.slice(0, end));
      return;
    } catch {
      // Preserve undecodable bytes rather than silently replacing characters.
    }
  }
  s.responseBase64 = true;
  s.truncated = bytes.length > 49152;
  if (!s.truncated) s.responseBody = new util.Base64Helper().encodeToStringSync(bytes);
}

export class TreeLine {
  index: string = '';
  level: number = 0;
  label: string = '';
  value: string = '';
  branch: boolean = false;
  open: boolean = false;
}

export class BodyView {
  raw: string = '';
  pretty: string = '';
  imageUri: string = '';
  bytes: Uint8Array = new Uint8Array(0);
  lines: TreeLine[] = [];
  limited: boolean = false;
  private root: Object | null = null;
  private expanded: string[] = ['0'];

  constructor(raw: string, encoded: boolean, headers: string) {
    this.raw = raw;
    if (!raw) return;
    if (encoded) {
      try {
        this.bytes = new util.Base64Helper().decodeSync(raw);
        const mime = mimeOf(headers);
        if (/^image\/(png|jpeg|gif|webp|bmp)$/.test(mime) && /^[A-Za-z0-9+/]+=*$/.test(raw)) {
          this.imageUri = `data:${mime};base64,${raw}`;
        }
      } catch {
        this.bytes = new Uint8Array(0);
      }
      return;
    }
    this.bytes = new util.TextEncoder().encodeInto(raw);
    if (raw.length > 65536) return;
    try {
      this.root = JSON.parse(raw) as Object | null;
      this.pretty = JSON.stringify(this.root, null, 2);
      this.visit(this.root, '$', 0);
    } catch {
      this.pretty = '';
      this.lines = [];
    }
  }

  toggle(index: string): void {
    const i = this.expanded.indexOf(index);
    if (i < 0) this.expanded.push(index);
    else this.expanded.splice(i, 1);
    this.lines = [];
    this.limited = false;
    this.visit(this.root, '$', 0);
  }

  private visit(value: Object | null, key: string, level: number, index: string = '0'): void {
    const line = new TreeLine();
    line.index = index;
    line.level = level;
    line.label = key.length > 80 ? key.slice(0, 80) + '…' : key;
    this.lines.push(line);
    if (value === null || typeof value !== 'object') {
      const repr = JSON.stringify(value);
      line.value = repr.length > 240 ? repr.slice(0, 240) + '…' : repr;
      return;
    }
    const keys = Object.keys(value);
    line.value = Array.isArray(value) ? `[${keys.length}]` : `{${keys.length}}`;
    line.branch = keys.length > 0 && level < 10;
    if (keys.length && !line.branch) this.limited = true;
    line.open = line.branch && this.expanded.includes(line.index);
    if (!line.open) return;
    const map = value as Record<string, Object | null>;
    for (let k = 0; k < keys.length; k++) {
      const child = keys[k];
      if (this.lines.length >= 180) {
        this.limited = true;
        return;
      }
      this.visit(map[child], child, level + 1, `${index}.${k}`);
    }
  }

  hex(page: number): string {
    const rows: string[] = [];
    const end = Math.min(this.bytes.length, (page + 1) * 512);
    for (let pos = page * 512; pos < end; pos += 8) {
      let row = pos.toString(16).padStart(6, '0') + '  ';
      for (let i = pos; i < Math.min(pos + 8, end); i++) {
        row += this.bytes[i].toString(16).padStart(2, '0') + ' ';
      }
      rows.push(row);
    }
    return rows.join('\n');
  }
}
