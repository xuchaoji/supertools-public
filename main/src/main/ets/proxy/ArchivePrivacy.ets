import { util } from '@kit.ArkTS';
import { FramePreview, ProxySession } from './Models';

export const PREVIEW_BYTES = 64 * 1024;
export const MAX_HEADERS = 16 * 1024;
const MASK = '[REDACTED]';
const encoder = new util.TextEncoder();

export function byteSize(value: string): number {
  return encoder.encodeInto(value).byteLength;
}

// Never cut a UTF-8 character in half, including supplementary code points.
function preview(value: string, s: ProxySession): string {
  const bytes = encoder.encodeInto(value.slice(0, PREVIEW_BYTES));
  if (value.length <= PREVIEW_BYTES && bytes.length <= PREVIEW_BYTES) return value;
  s.truncated = true;
  let end = PREVIEW_BYTES;
  while (end > 0 && (bytes[end] & 0xc0) === 0x80) end--;
  return util.TextDecoder.create('utf-8').decodeToString(bytes.subarray(0, end));
}

function decoded(value: string): string {
  try {
    const first = decodeURIComponent(value);
    return first.includes('%') ? decodeURIComponent(first) : first;
  } catch (_) {
    return MASK;
  }
}

function sensitive(key: string): boolean {
  const name = decoded(key).toLowerCase().replace(/[-_.\s+\[\]]/g, '');
  return /auth|cookie|session|token|password|passwd|passphrase|pwd|secret|key|signature|credential|bearer|csrf|xsrf|ticket|refresh|验证码|密码|密钥|令牌|redacted/.test(name) ||
    /^(sig|jwt|sid|code|otp|pin|pass|access|login|state|sso|user(name)?|email|phone|mobile)$/.test(name);
}

function looksPrivate(value: string): boolean {
  return /(?:basic|bearer|digest)\s+\S|eyJ[\w-]+\.[\w-]+\.|-----BEGIN .*PRIVATE KEY|(?:sk-|ghp_|github_pat_|AKIA)[\w-]{8,}/i.test(value);
}

function parameters(raw: string, strict: boolean): string {
  const safe: string[] = [];
  for (const pair of raw.split('&')) {
    const equal = pair.indexOf('=');
    if (equal <= 0) {
      safe.push(MASK);
      continue;
    }
    const name = pair.slice(0, equal);
    const value = pair.slice(equal + 1);
    const text = decoded(value);
    if (!/^[\w.%+\[\]-]{1,96}$/.test(name) || looksPrivate(name)) {
      safe.push(MASK);
    } else {
      const hide = strict || sensitive(name) || looksPrivate(text) || /[;=&]|:\/\//.test(text);
      safe.push(name + '=' + (hide ? MASK : value));
    }
  }
  return safe.join('&');
}

// Preserve ordinary routes, not userinfo, fragments, matrix parameters or credential segments.
function address(raw: string, target: ProxySession, strict: boolean): void {
  if (typeof raw !== 'string' || raw.length > 16384 || /[\x00-\x20\\\x7f]/.test(raw)) return;
  const match = /^(https?|wss?):\/\/([^/?#]+)([^?#]*)(?:\?([^#]*))?/i.exec(raw);
  if (!match) return;
  const authority = match[2].slice(match[2].lastIndexOf('@') + 1).toLowerCase();
  const parts = /^(\[[a-f0-9:.]+\]|[a-z0-9_.-]{1,253})(?::(\d{1,5}))?$/.exec(authority);
  if (!parts || (parts[2] && (Number(parts[2]) < 1 || Number(parts[2]) > 65535))) return;
  target.host = parts[1];
  const path: string[] = [];
  let maskNext = false;
  for (const part of (match[3] || '/').split('/')) {
    const segment = decoded(part);
    const mask = maskNext || looksPrivate(segment) || /[;=\/?#@:\\%]|[\w-]{24,}/.test(segment) || segment === MASK;
    if (part) maskNext = segment !== MASK && sensitive(segment);
    path.push(mask ? MASK : part);
  }
  target.url = match[1].toLowerCase() + '://' + authority + path.join('/') +
    (match[4] ? '?' + parameters(match[4], strict) : '');
  if (target.url.length > 16384) {
    target.url = match[1].toLowerCase() + '://' + authority + '/' + MASK;
    target.truncated = true;
  }
}

function safeHeader(name: string, value: string, strict: boolean): string {
  if (sensitive(name) || looksPrivate(value)) return MASK;
  if (name === 'content-type') {
    const mime = value.split(';')[0].trim();
    return /^[\w.+-]+\/[\w.+-]+$/.test(mime) ? mime : MASK;
  }
  if (name === 'content-length' && /^\d{1,16}$/.test(value)) return value;
  if (name === 'content-encoding' && /^(gzip|deflate|br|identity|zstd)$/i.test(value)) return value;
  if (strict || /[=?@]|:\/\//.test(value)) return MASK;
  return value;
}

function headers(raw: string, strict: boolean, s: ProxySession): string {
  if (typeof raw !== 'string' || !raw) return '';
  const output: string[] = [];
  let length = 0;
  if (raw.length > MAX_HEADERS) s.truncated = true;
  for (const line of raw.slice(0, MAX_HEADERS).split(/\r?\n/)) {
    const match = /^([\w-]{1,96}):[ \t]*([^\x00-\x1f\x7f]*)$/.exec(line);
    if (!match) continue;
    const text = match[1] + ': ' + safeHeader(match[1].toLowerCase(), match[2], strict);
    length += text.length + 2;
    if (length > MAX_HEADERS || output.length >= 256) {
      s.truncated = true;
      break;
    }
    output.push(text);
  }
  return output.join('\r\n');
}

function scrubJson(value: Object | null, depth: number): Object | null {
  if (depth > 24) return MASK;
  if (typeof value === 'string') return suspiciousText(value) ? MASK : value;
  if (value === null || typeof value !== 'object') return value;
  if (Array.isArray(value)) {
    const list = value as (Object | null)[];
    return list.map((item: Object | null) => scrubJson(item, depth + 1));
  }
  const map = value as Record<string, Object | null>;
  for (const field of Object.keys(map)) {
    if (field === '__proto__' || field === 'constructor' || field === 'prototype') return MASK;
    map[field] = sensitive(field) ? MASK : scrubJson(map[field], depth + 1);
  }
  return map;
}

function suspiciousText(value: string): boolean {
  const text = decoded(value);
  return looksPrivate(text) || /(?:password|passwd|pwd|secret|token|cookie|authorization|api[-_ ]?key|credential|密码|密钥|令牌)|:\/\/[^/\s]+@/i.test(text);
}

function body(raw: string, base64: boolean, s: ProxySession, request: boolean): string {
  if (typeof raw !== 'string' || !raw) return '';
  if (base64) {
    const header = request ? s.requestHeaders : s.responseHeaders;
    if (raw.length > PREVIEW_BYTES || !/^content-type: image\/(png|jpe?g|gif|webp|bmp)$/im.test(header) ||
      raw.length % 4 !== 0 || !/^[a-zA-Z0-9+/]+={0,2}$/.test(raw)) {
      s.truncated = true;
      return '';
    }
    if (request) s.requestBase64 = true;
    else s.responseBase64 = true;
    return raw;
  }
  const text = preview(raw, s);
  const trimmed = text.trim();
  if (/^[{\[]/.test(trimmed)) {
    try {
      return preview(JSON.stringify(scrubJson(JSON.parse(trimmed) as Object, 0)), s);
    } catch (_) {
      // A cut-off or malformed object may contain escaped credential names.
      return MASK;
    }
  }
  if (/^[\w.%+\[\]-]{1,96}=/.test(trimmed)) return preview(parameters(trimmed, false), s);
  return suspiciousText(text) ? MASK : text;
}

function count(value: number): number {
  return Number.isFinite(value) && value >= 0 && value <= Number.MAX_SAFE_INTEGER ? Math.floor(value) : 0;
}

function elapsed(ms: number): number {
  return Number.isFinite(ms) && ms >= 0 && ms <= Number.MAX_SAFE_INTEGER ? Math.round(ms) : -1;
}

// Rebuild rather than clone: extra fields from untrusted JSON must never cross this boundary.
export function project(s: ProxySession, strict: boolean): ProxySession {
  const out = new ProxySession();
  if (typeof s.id === 'string' && /^\d{1,16}-[\d.e-]{1,32}$/.test(s.id)) out.id = s.id;
  out.time = count(s.time) <= 8640000000000000 ? count(s.time) : 0;
  out.duration = count(s.duration);
  if (typeof s.protocol === 'string' && /^(HTTP\/[123](\.[01])?|h[23]|CONNECT|WSS?)$/i.test(s.protocol)) {
    out.protocol = s.protocol;
  }
  out.dnsMs = elapsed(s.dnsMs);
  out.connectMs = elapsed(s.connectMs);
  out.waitMs = elapsed(s.waitMs);
  out.receiveMs = elapsed(s.receiveMs);
  if (!strict && s.source === 'HAR' && Array.isArray(s.frames)) {
    let remaining = PREVIEW_BYTES;
    for (const f of s.frames.slice(0, 100)) {
      const row = new FramePreview();
      row.outgoing = f.outgoing === true;
      row.at = count(f.at);
      row.opcode = count(f.opcode);
      row.text = f.opcode === 1 ? body(f.text, false, out, false) : '';
      remaining -= byteSize(row.text);
      if (remaining < 0) { out.truncated = true; break; }
      out.frames.push(row);
    }
  } else if (s.frames?.length) out.truncated = true;
  out.source = typeof s.source === 'string' && /^(HAR|重发|[\da-fA-F:.]{1,45})$/.test(s.source) ? s.source : '';
  out.method = typeof s.method === 'string' && /^[a-zA-Z-]{1,24}$/.test(s.method) ? s.method.toUpperCase() : 'OTHER';
  out.truncated = s.truncated === true;
  address(s.url, out, strict);
  out.status = s.status >= 100 && s.status <= 599 ? count(s.status) : 0;
  out.uploaded = count(s.uploaded);
  out.downloaded = count(s.downloaded);
  out.favorite = s.favorite === true;
  out.requestHeaders = headers(s.requestHeaders, strict, out);
  out.responseHeaders = headers(s.responseHeaders, strict, out);
  if (strict) {
    out.truncated = out.truncated || !!s.requestBody || !!s.responseBody;
  } else {
    out.requestBody = body(s.requestBody, s.requestBase64, out, true);
    out.responseBody = body(s.responseBody, s.responseBase64, out, false);
  }
  if (s.error) {
    out.error = !strict && typeof s.error === 'string' && !suspiciousText(s.error) && !/[=?@]/.test(s.error) ?
      s.error.slice(0, 256) : '请求异常（详情已隐藏）';
  }
  return out;
}
