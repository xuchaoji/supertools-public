import { util } from '@kit.ArkTS';
import { ProxyConfig, ProxySession } from './Models';
import { hostMatchesPattern, splitDomainRules } from './DomainRules';

const HEAD_LIMIT: number = 65536;
const PREVIEW_LIMIT: number = 65536;

export function bytes(text: string): Uint8Array {
  return new util.TextEncoder().encodeInto(text);
}

/** Only canonical dotted decimal is accepted; never pass unusual numeric forms to connect. */
export function ipv4(ip: string): boolean {
  const parts = ip.split('.');
  return parts.length === 4 && parts.every((s: string) => /^(0|[1-9][0-9]{0,2})$/.test(s) && Number(s) < 256);
}

export function privateIp(ip: string): boolean {
  return ipv4(ip) && /^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)/.test(ip);
}

export function publicIp(ip: string): boolean {
  if (!ipv4(ip) || privateIp(ip)) return false;
  const p = ip.split('.').map((v: string) => Number(v));
  return p[0] !== 0 && p[0] !== 127 && p[0] < 224 && !(p[0] === 100 && p[1] >= 64 && p[1] <= 127) &&
    !/^(169\.254\.|192\.(0\.(0|2)|88\.99)\.|198\.(18|19|51\.100)\.|203\.0\.113\.)/.test(ip);
}

export function validHost(host: string): boolean {
  if (ipv4(host)) return true;
  if (host.length > 253 || !host.includes('.') || /\.(localhost|local|internal|home|lan|onion)$/i.test(host)) return false;
  return /\.[a-z][a-z0-9-]*$/i.test(host) && host.split('.').every((v: string) =>
    /^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$/i.test(v));
}

function blocked(host: string, rules: string): boolean {
  return splitDomainRules(rules).some((rule: string) => hostMatchesPattern(host, rule));
}

export class Header {
  private data: Uint8Array = new Uint8Array(HEAD_LIMIT);
  private length: number = 0;
  first: string = '';
  lines: string[] = [];
  raw: Uint8Array = new Uint8Array(0);

  // Consumed bytes of this fragment, or -1 if we need another fragment.
  read(part: Uint8Array): number {
    for (let i = 0; i < part.length; i++) {
      if (this.length >= HEAD_LIMIT) throw new Error('header');
      this.data[this.length++] = part[i];
      const n = this.length;
      if (n < 4 || part[i] !== 10 || this.data[n-2] !== 13 || this.data[n-3] !== 10 || this.data[n-4] !== 13) continue;
      this.raw = this.data.slice(0, n);
      let text = '';
      for (let j = 0; j < n - 4; j++) text += String.fromCharCode(this.data[j]);
      this.lines = text.split('\r\n');
      this.first = this.lines.shift() || '';
      if (/[\x00-\x1f\x7f]/.test(this.first) || this.lines.length > 200 ||
        this.lines.some((line: string) => !/^[!#$%&'*+.^_`|~0-9a-z-]+:[\t\x20-\x7e\x80-\xff]*$/i.test(line))) {
        throw new Error('header');
      }
      return i + 1;
    }
    return -1;
  }

  values(key: string): string[] {
    return this.lines.filter((line: string) => line.toLowerCase().startsWith(key + ':'))
      .map((line: string) => line.substring(key.length + 1).trim());
  }

  contentLength(): number {
    const sizes = this.values('content-length');
    if (sizes.length === 0) return -1;
    if (sizes.length !== 1 || !/^[0-9]{1,15}$/.test(sizes[0])) throw new Error('length');
    return Number(sizes[0]);
  }

  status(): number {
    if (!/^HTTP\/1\.[01] [1-5][0-9]{2}( |$)/.test(this.first)) throw new Error('status');
    return Number(this.first.substring(9, 12));
  }
}

export class Request {
  host: string = '';
  port: number = 80;
  tunnel: boolean = false;
  mock: boolean = false;
  blocked: boolean = false;
  chunked: boolean = false;
  continue100: boolean = false;
  length: number = 0;
  wire: Uint8Array = new Uint8Array(0);

  private checkTarget(config: ProxyConfig, tls: boolean): void {
    if (!validHost(this.host)) throw new Error('host');
    if (this.port === config.port || (tls ? (this.port !== 443 && this.port !== 8443) :
      (this.port !== 80 && this.port !== 8080)) || (ipv4(this.host) && !publicIp(this.host)) || blocked(this.host, config.block)) {
      this.blocked = true;
    }
  }

  private target(url: string, config: ProxyConfig): string {
    const match = this.tunnel ? /^([a-z0-9.-]+):([1-9][0-9]{0,4})$/i.exec(url) :
      /^http:\/\/([a-z0-9.-]+)(?::([1-9][0-9]{0,4}))?([/?][^#\\]*)?$/i.exec(url);
    if (!match || !/^[\x21-\x7e]+$/.test(url) || url.length > 8192) throw new Error('target');
    this.host = match[1].toLowerCase();
    this.port = Number(match[2] || '80');
    this.checkTarget(config, this.tunnel);
    const path = match[3] || '/';
    return path.startsWith('?') ? '/' + path : path;
  }

  parse(head: Header, config: ProxyConfig, s: ProxySession, secureHost: string = '', securePort: number = 443): void {
    const start = /^([A-Z]{1,16}) ([!-~]+) HTTP\/1\.[01]$/.exec(head.first);
    const hosts = head.values('host');
    if (!start || hosts.length > 1 || head.values('upgrade').length) throw new Error('unsupported');
    this.tunnel = start[1] === 'CONNECT';
    const transfer = head.values('transfer-encoding').join(',').trim().toLowerCase();
    if (transfer && (this.tunnel || transfer !== 'chunked')) throw new Error('encoding');
    this.chunked = transfer === 'chunked';
    const expects = head.values('expect');
    if (expects.length > 1 || (expects.length === 1 && expects[0].trim().toLowerCase() !== '100-continue')) {
      throw new Error('expect');
    }
    this.continue100 = expects.length === 1;
    const size = head.contentLength();
    this.length = this.chunked ? 0 : Math.max(size, 0);
    if (this.tunnel && this.length !== 0) throw new Error('body');
    const secure = secureHost !== '';
    let url = start[2];
    let path = url;
    if (secure) {
      // Never let an inner request choose a different destination from the outer CONNECT.
      const hostHeader = hosts.length ? hosts[0] : '';
      if (this.tunnel || path.length > 8192 || !path.startsWith('/') || path.startsWith('//') || /[#\\]/.test(path)) {
        throw new Error('origin');
      }
      if (hostHeader) {
        const authority = /^([a-z0-9.-]+)(?::([1-9][0-9]{0,4}))?$/i.exec(hostHeader);
        if (!authority || authority[1].toLowerCase() !== secureHost.toLowerCase() ||
          Number(authority[2] || '443') !== securePort) throw new Error('origin');
      }
      this.host = secureHost.toLowerCase();
      this.port = securePort;
      this.checkTarget(config, true);
      url = `https://${this.host}${this.port === 443 ? '' : ':' + this.port}${path}`;
    } else {
      path = this.target(url, config);
    }
    s.method = start[1];
    s.host = this.host;
    s.url = this.tunnel ? `https://${this.host}:${this.port}/` : url;
    this.mock = !secure && !this.tunnel && config.mockUrl === url;
    const originalHost = this.host;
    const originalPort = this.port;
    if (!secure && !this.mock && !this.tunnel && !this.blocked && config.replaceFrom && url.startsWith(config.replaceFrom)) {
      path = this.target(config.replaceTo + url.substring(config.replaceFrom.length), config);
    }
    const skip = ['host', 'connection', 'keep-alive', 'proxy-connection', 'proxy-authorization', 'proxy-authenticate',
      'te', 'trailer', 'content-length', 'accept-encoding', 'expect'];
    if (originalHost !== this.host || originalPort !== this.port) this.blocked = true;
    head.values('connection').join(',').split(',').forEach((key: string) => skip.push(key.trim().toLowerCase()));
    const lines = head.lines.filter((line: string) => !skip.includes(line.substring(0, line.indexOf(':')).toLowerCase()));
    lines.unshift('Host: ' + this.host + (this.port === (secure ? 443 : 80) ? '' : ':' + this.port));
    if (!this.tunnel) {
      if (size >= 0) lines.push('Content-Length: ' + this.length);
      lines.push('Accept-Encoding: identity', 'Connection: close');
    }
    s.requestHeaders = lines.join('\r\n');
    // Preserve original header octets, including obs-text, without UTF-8 re-encoding them.
    const text = `${s.method} ${path} HTTP/1.1\r\n${s.requestHeaders}\r\n\r\n`;
    this.wire = new Uint8Array(text.length);
    for (let i = 0; i < text.length; i++) this.wire[i] = text.charCodeAt(i);
  }
}

export class Preview {
  private data: Uint8Array = new Uint8Array(PREVIEW_LIMIT);
  private size: number = 0;
  binary: boolean = false;

  append(part: Uint8Array, session: ProxySession): void {
    const n = Math.min(part.length, PREVIEW_LIMIT - this.size);
    if (n < part.length) session.truncated = true;
    this.data.set(part.subarray(0, n), this.size);
    this.size += n;
  }

  text(): string {
    if (!this.size) return '';
    const data = this.data.slice(0, this.size);
    try {
      const decoded = util.TextDecoder.create('utf-8', { fatal: true }).decodeWithStream(data);
      if (!/[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(decoded)) return decoded;
    } catch (_) { /* Non-UTF8 binary data */ }
    this.binary = true;
    return new util.Base64Helper().encodeToStringSync(data);
  }
}

/** The wire remains chunked. Only the bounded preview is de-framed. */
export class ResponseBody {
  private chunked: boolean = false;
  private remaining: number = -1;
  private line: string = '';
  private trailers: boolean = false;
  private endOfChunk: boolean = false;
  private trailerLength: number = 0;
  done: boolean = false;
  preview: Preview = new Preview();

  init(head: Header, s: ProxySession): void {
    const length = head.contentLength();
    const enc = head.values('transfer-encoding');
    if (enc.length && (length >= 0 || enc.join(',').toLowerCase() !== 'chunked')) throw new Error('framing');
    this.chunked = enc.length > 0;
    this.remaining = this.chunked ? 0 : length;
    this.done = s.method === 'HEAD' || s.status === 204 || s.status === 304 || length === 0;
  }

  initChunked(): void {
    this.chunked = true;
    this.remaining = 0;
    this.done = false;
  }

  needsMore(): boolean {
    return !this.done && (this.chunked || this.remaining > 0);
  }

  read(data: Uint8Array, s: ProxySession): void {
    let i = 0;
    while (i < data.length) {
      if (this.done) throw new Error('extra');
      if (this.remaining !== 0) {
        const n = this.remaining < 0 ? data.length - i : Math.min(data.length - i, this.remaining);
        this.preview.append(data.subarray(i, i + n), s);
        s.downloaded += n;
        i += n;
        if (this.remaining > 0) this.remaining -= n;
        if (!this.remaining) {
          this.endOfChunk = this.chunked;
          this.done = !this.chunked;
        }
        continue;
      }
      this.line += String.fromCharCode(data[i++]);
      if (this.line.length > 4096 || (this.trailers && ++this.trailerLength > HEAD_LIMIT)) throw new Error('chunk');
      if (!this.line.endsWith('\r\n')) continue;
      const line = this.line.slice(0, -2);
      this.line = '';
      if (this.endOfChunk) {
        if (line !== '') throw new Error('chunk');
        this.endOfChunk = false;
      } else if (this.trailers) {
        this.done = line === '';
      } else {
        if (!/^[0-9a-f]{1,12}(;[ -~]*)?$/i.test(line)) throw new Error('chunk');
        this.remaining = parseInt(line.split(';')[0], 16);
        this.trailers = !this.remaining;
      }
    }
  }
}
