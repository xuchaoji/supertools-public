import { FramePreview, ProxySession } from './Models';
import { MAX_HEADERS, PREVIEW_BYTES, byteSize, project } from './ArchivePrivacy';

export const MAX_BYTES = 8 * 1024 * 1024;
export const MAX_ITEMS = 300;

interface Pair {
  name: string;
  value: string;
}
interface Content {
  mimeType: string;
  size: number;
  text?: string;
  encoding?: string;
}
interface PostData {
  text?: string;
  mimeType?: string;
}
interface RequestData {
  method: string;
  url: string;
  headers: Pair[];
  cookies: Pair[];
  queryString: Pair[];
  httpVersion: string;
  headersSize: number;
  bodySize: number;
  postData?: PostData;
}
interface ResponseData {
  status: number;
  statusText: string;
  httpVersion: string;
  headers: Pair[];
  cookies: Pair[];
  content: Content;
  redirectURL: string;
  headersSize: number;
  bodySize: number;
}
interface Timings {
  dns?: number;
  connect?: number;
  send: number;
  wait: number;
  receive: number;
}
interface HarFrame {
  type: string;
  time: number;
  opcode: number;
  data: string;
}
interface Entry {
  _webSocketMessages?: HarFrame[];
  startedDateTime: string;
  time: number;
  request: RequestData;
  response: ResponseData;
  cache: Record<string, string>;
  timings: Timings;
  _truncated?: boolean;
}
interface Creator {
  name: string;
  version: string;
}
interface HarLog {
  version: string;
  creator: Creator;
  entries: Entry[];
}
interface Har {
  log: HarLog;
}

function invalid(): Error {
  return new Error('HAR 格式或字段无效，请选择标准 HTTP(S) HAR 文件');
}

function joinHeaders(pairs: Pair[] | undefined, s: ProxySession): string {
  if (pairs === undefined) return '';
  if (!Array.isArray(pairs)) throw invalid();
  const headers: string[] = [];
  let length = 0;
  for (const pair of pairs) {
    if (!pair || typeof pair.name !== 'string' || !/^[\w!#$%&'*+.^`|~:-]{1,128}$/.test(pair.name) ||
      typeof pair.value !== 'string' || /[\r\n\x00]/.test(pair.value)) throw invalid();
    if (pair.name.startsWith(':')) continue; // HTTP/2 pseudoheaders duplicate other HAR fields.
    if (pair.name.includes(':')) throw invalid();
    length += pair.name.length + pair.value.length + 4;
    if (headers.length >= 256 || length > MAX_HEADERS) {
      s.truncated = true;
      break;
    }
    headers.push(pair.name + ': ' + pair.value);
  }
  return headers.join('\r\n');
}

function size(value: number | undefined, fallback: number): number {
  if (value === undefined || value === -1) return fallback;
  if (!Number.isSafeInteger(value) || value < 0) throw invalid();
  return value;
}

function fromEntry(entry: Entry): ProxySession {
  if (!entry || !entry.request || !entry.response || typeof entry.startedDateTime !== 'string' ||
    !Number.isFinite(entry.time) || entry.time < 0 || entry.time > Number.MAX_SAFE_INTEGER) throw invalid();
  const req = entry.request;
  const res = entry.response;
  const time = Date.parse(entry.startedDateTime);
  if (!Number.isFinite(time) || time < 0 || typeof req.method !== 'string' || !/^[a-zA-Z-]{1,24}$/.test(req.method) ||
    typeof req.url !== 'string' || !Number.isInteger(res.status) ||
    (res.status !== 0 && (res.status < 100 || res.status > 599))) throw invalid();
  if (req.postData !== undefined && (!req.postData || typeof req.postData !== 'object' || Array.isArray(req.postData))) throw invalid();
  if (res.content !== undefined && (!res.content || typeof res.content !== 'object' || Array.isArray(res.content))) throw invalid();
  const requestText = req.postData?.text ?? '';
  const responseText = res.content?.text ?? '';
  const encoding = res.content?.encoding ?? '';
  if (typeof requestText !== 'string' || typeof responseText !== 'string' || (encoding !== '' && encoding !== 'base64')) throw invalid();
  const s = new ProxySession();
  s.source = 'HAR';
  s.time = time;
  s.duration = Math.round(entry.time);
  s.method = req.method;
  s.url = req.url;
  s.protocol = /^wss?:/i.test(req.url) ? req.url.split(':')[0].toUpperCase() : res.httpVersion;
  s.dnsMs = entry.timings?.dns ?? -1;
  s.connectMs = entry.timings?.connect ?? -1;
  s.waitMs = entry.timings?.wait ?? -1;
  s.receiveMs = entry.timings?.receive ?? -1;
  s.status = res.status;
  s.truncated = entry._truncated === true;
  if (entry._webSocketMessages !== undefined) {
    const frames = entry._webSocketMessages;
    if (!Array.isArray(frames)) throw invalid();
    if (frames.length > 100) s.truncated = true;
    let remaining = PREVIEW_BYTES;
    for (const f of frames.slice(0, 100)) {
      if (!f || (f.type !== 'send' && f.type !== 'receive') || !Number.isFinite(f.time) ||
        f.time < 0 || f.time > 8640000000000 || ![0, 1, 2, 8, 9, 10].includes(f.opcode) || typeof f.data !== 'string') throw invalid();
      const frame = new FramePreview();
      frame.outgoing = f.type === 'send';
      frame.at = Math.round(f.time * 1000);
      frame.opcode = f.opcode;
      if (f.opcode === 1) {
        remaining -= byteSize(f.data);
        if (remaining < 0) { s.truncated = true; break; }
        frame.text = f.data;
      }
      s.frames.push(frame);
    }
  }
  s.requestHeaders = joinHeaders(req.headers, s);
  s.responseHeaders = joinHeaders(res.headers, s);
  const mime = res.content?.mimeType;
  if (mime !== undefined) {
    if (typeof mime !== 'string' || /[\r\n\x00]/.test(mime)) throw invalid();
    if (mime && mime.length <= 128 && !/^content-type:/im.test(s.responseHeaders)) {
      s.responseHeaders += (s.responseHeaders ? '\r\n' : '') + 'Content-Type: ' + mime;
    }
  }
  s.requestBody = requestText;
  s.responseBody = responseText;
  s.responseBase64 = encoding === 'base64';
  if (s.responseBase64 && responseText.length <= PREVIEW_BYTES &&
    (responseText.length % 4 !== 0 || !/^[A-Za-z0-9+/]*={0,2}$/.test(responseText))) throw invalid();
  s.uploaded = size(req.bodySize, byteSize(requestText));
  s.downloaded = size(res.bodySize, size(res.content?.size, s.responseBase64 ? 0 : byteSize(responseText)));
  const safe = project(s, false);
  if (!safe.url) throw invalid();
  return safe;
}

export function parseHar(text: string): ProxySession[] {
  let har: Har;
  try {
    har = JSON.parse(text.replace(/^\uFEFF/, '')) as Har;
  } catch (_) {
    throw invalid();
  }
  if (!har || !har.log || !Array.isArray(har.log.entries)) throw invalid();
  if (har.log.entries.length > MAX_ITEMS) throw new Error('HAR 记录超过 300 条，请拆分后导入');
  if (har.log.entries.length === 0) throw new Error('HAR 中没有会话');
  const sessions = har.log.entries.map((entry: Entry) => fromEntry(entry));
  return sessions.sort((a: ProxySession, b: ProxySession) => b.time - a.time);
}

function splitPairs(raw: string, separator: string, delimiter: string): Pair[] {
  const pairs: Pair[] = [];
  for (const item of raw.split(separator)) {
    const index = item.indexOf(delimiter);
    if (index > 0) pairs.push({ name: item.slice(0, index), value: item.slice(index + delimiter.length) });
  }
  return pairs;
}

function toEntry(session: ProxySession): Entry {
  const s = project(session, true);
  if (!s.url) throw new Error('存在无效会话地址，不能导出');
  const responseHeaders = splitPairs(s.responseHeaders, '\r\n', ': ');
  const contentType = responseHeaders.find((h: Pair) => h.name.toLowerCase() === 'content-type');
  const query = s.url.split('?')[1] || '';
  const request: RequestData = {
    method: s.method, url: s.url, httpVersion: '', cookies: [], headers: splitPairs(s.requestHeaders, '\r\n', ': '),
    queryString: splitPairs(query, '&', '='), headersSize: -1, bodySize: s.uploaded
  };
  const response: ResponseData = {
    status: s.status, statusText: '', httpVersion: /^http|^h[23]/i.test(s.protocol) ? s.protocol : '', cookies: [], headers: responseHeaders,
    content: { size: s.downloaded, mimeType: contentType?.value || '' },
    redirectURL: '', headersSize: -1, bodySize: s.downloaded
  };
  const measured = [s.dnsMs, s.connectMs, s.waitMs, s.receiveMs].reduce((total: number, n: number) => total + Math.max(0, n), 0);
  const timings: Timings = measured <= s.duration ? { dns: s.dnsMs, connect: s.connectMs,
    send: s.duration - measured, wait: Math.max(0, s.waitMs), receive: Math.max(0, s.receiveMs) } :
    { send: 0, wait: s.duration, receive: 0 };
  return {
    startedDateTime: new Date(s.time).toISOString(), time: s.duration, request: request, response: response,
    cache: {}, timings: timings, _truncated: s.truncated
  };
}

export function encodeHar(sessions: ProxySession[]): string {
  if (!sessions.length) throw new Error('没有可导出的会话');
  if (sessions.length > MAX_ITEMS) throw new Error('每次最多导出 300 条会话');
  const log: HarLog = {
    version: '1.2', creator: { name: 'SuperTools', version: '1' }, entries: []
  };
  const har: Har = { log: log };
  let total = byteSize(JSON.stringify(har));
  for (const session of sessions) {
    const entry = toEntry(session);
    total += byteSize(JSON.stringify(entry)) + (log.entries.length ? 1 : 0);
    if (total > MAX_BYTES) throw new Error('HAR 超过 8 MiB，请减少会话后导出');
    log.entries.push(entry);
  }
  return JSON.stringify(har);
}
