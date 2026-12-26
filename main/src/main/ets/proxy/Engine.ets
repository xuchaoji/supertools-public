import { connection, socket } from '@kit.NetworkKit';
import { debugOpen, debugClose, debugRead, debugWrite, debugVerifyHost } from 'libhdc_z.so';
import { shouldDebug, validateDebug } from './DebugRules';
import { ProxyConfig, ProxySession } from './Models';
import { bytes, Header, ipv4, privateIp, publicIp, Preview, Request, ResponseBody, validHost } from './EngineHttp';

const MAX_CLIENTS: number = 48;
class QueueBudget {
  used: number = 0;
}
const MAX_PENDING: number = 2 * 1024 * 1024;

async function resolveIp(host: string, upstream: boolean): Promise<string> {
  const addresses = ipv4(host) ? [host] : (await connection.getAddressesByName(host))
    .map((a: connection.NetAddress) => a.address).filter((v: string) => ipv4(v));
  if (!addresses.length || addresses.some((ip: string) => !publicIp(ip) && !(upstream && privateIp(ip)))) {
    throw new Error('地址不可用');
  }
  return addresses[0];
}

function closeClient(client: socket.TCPSocketConnection): void {
  try { client.close().catch(() => {}); } catch (_) { /* already closed */ }
}

function badRequest(reason: string): string {
  switch (reason) {
    case 'host': return '目标域名无效';
    case 'target': return '目标地址无效或过长';
    case 'origin': return 'Host 与隧道目标不一致或路径无效';
    case 'unsupported': return '方法、头部数量或 Upgrade 不受支持';
    case 'encoding': return '不支持该传输编码';
    case 'expect': return 'Expect 头不受支持';
    case 'body': return 'CONNECT 不应携带正文';
    case 'header':
    case 'chunk':
    case 'framing':
    case 'length':
    case 'status': return '头部或长度格式无效';
    default: return '格式无效';
  }
}

// Two independent ordered queues: a slow write must not reorder fragments or block the opposite direction.
class Flow {
  private client: socket.TCPSocketConnection;
  private remote: socket.TCPSocket | null = null;
  private origin: socket.TLSSocket | null = null;
  private tlsId: number = 0;
  private secureHost: string = '';
  private securePort: number = 443;
  private clientWrites: Promise<void> = Promise.resolve();
  private config: ProxyConfig;
  private ended: (s: ProxySession) => void;
  private s: ProxySession = new ProxySession();
  private request: Request = new Request();
  private requestHead: Header = new Header();
  private responseHead: Header = new Header();
  private upload: Preview = new Preview();
  private body: ResponseBody = new ResponseBody();
  private uploadChunks: ResponseBody | null = null;
  private uploadSink: ProxySession = new ProxySession();
  private incoming: Promise<void> = Promise.resolve();
  private outgoing: Promise<void> = Promise.resolve();
  private pending: number = 0;
  private fragments: number = 0;
  private timer: number = -1;
  private ready: boolean = false;
  private sentAt: number = 0;
  private firstAt: number = 0;
  private responded: boolean = false;
  private closed: boolean = false;
  private upstreamReady: (() => void) | null = null;
  private sourceReady: Promise<void> | null = null;

  private budget: QueueBudget;
  constructor(client: socket.TCPSocketConnection, config: ProxyConfig, budget: QueueBudget, ended: (s: ProxySession) => void) {
    this.budget = budget;
    this.client = client;
    this.config = config;
    this.ended = ended;
  }

  begin(): void {
    this.timeout(15000);
    this.client.on('close', () => this.finish(this.tlsId && !this.ready ? '客户端中断，请检查 CA 信任及域名' : ''));
    this.client.on('error', () => this.finish('客户端连接异常'));
    this.client.on('message', (info: socket.SocketMessageInfo) => {
      if (!this.sourceReady) {
        this.sourceReady = this.acceptSource(info.remoteInfo?.address || '').then((ip: string) => {
          if (this.closed) return;
          if (!ip) {
            this.finish('来源不是本机或私网地址，请确认测试设备与本机在同一 Wi-Fi 或热点内');
            return;
          }
          this.s.source = ip;
        });
      }
      this.sourceReady.then(() => {
        if (!this.closed) this.enqueue(info.message, true);
      }).catch(() => {});
    });
  }

  private async acceptSource(remoteInfoAddress: string): Promise<string> {
    let ip = (remoteInfoAddress || '').trim().replace(/^::ffff:/i, '');
    if (!ip) {
      try {
        const address = await this.client.getRemoteAddress();
        ip = (address?.address || '').trim().replace(/^::ffff:/i, '');
      } catch (_) { /* address unavailable */ }
    }
    if (!ip) return '';
    if (!this.config.lan) return ip === '127.0.0.1' ? ip : '';
    // LAN mode accepts loopback (same phone) and any private IPv4 (same Wi-Fi or hotspot client).
    return ip === '127.0.0.1' || privateIp(ip) ? ip : '';
  }

  private timeout(ms: number): void {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.finish('连接超时'), ms);
  }

  private enqueue(message: ArrayBuffer, fromClient: boolean): void {
    if (this.closed || !message.byteLength) return;
    const size = message.byteLength;
    if (this.pending + size > MAX_PENDING || this.budget.used + size > 16 * 1024 * 1024 || this.fragments >= 1024) {
      this.finish('发送队列超限');
      return;
    }
    this.pending += size;
    this.budget.used += size;
    this.fragments++;
    const run = async (): Promise<void> => {
      try {
        if (this.closed) return;
        if (this.ready) this.timeout(90000);
        if (fromClient && this.tlsId) await this.unwrap(message);
        else if (fromClient) await this.receive(new Uint8Array(message));
        else await this.reply(new Uint8Array(message));
      } catch (_) {
        if (this.tlsId && !this.ready) this.finish('HTTPS 握手失败，请检查测试证书信任和域名');
        else await this.fail(502, '上游连接或报文异常');
      } finally {
        this.pending -= size;
        this.budget.used -= size;
        this.fragments--;
      }
    };
    if (fromClient) this.incoming = this.incoming.then(run);
    else this.outgoing = this.outgoing.then(run);
  }

  private async receive(data: Uint8Array): Promise<void> {
    if (!this.ready) {
      let n = 0;
      try {
        n = this.requestHead.read(data);
        if (n < 0) return;
        this.request.parse(this.requestHead, this.config, this.s, this.secureHost, this.securePort);
      } catch (e) {
        await this.fail(400, `请求格式错误或不支持（${badRequest((e as Error).message)}）`);
        return;
      }
      if (this.request.blocked) {
        await this.fail(403, `规则或地址限制：${this.request.host}:${this.request.port}`);
        return;
      }
      if (this.request.continue100) await this.sendClient(bytes('HTTP/1.1 100 Continue\r\n\r\n'));
      data = data.slice(n);
      if (this.request.tunnel && !this.tlsId && shouldDebug(this.request.host, this.config)) {
        this.secureHost = this.request.host;
        this.securePort = this.request.port;
        this.tlsId = debugOpen(this.request.host);
        if (!this.tlsId) throw new Error('certificate');
        this.requestHead = new Header();
        this.request = new Request();
        this.s.protocol = 'CONNECT';
        this.s.requestHeaders = '';
        await this.sendWire(bytes('HTTP/1.1 200 Connection Established\r\n\r\n').buffer as ArrayBuffer);
        if (data.length && !this.closed) await this.unwrap(data.buffer as ArrayBuffer);
        return;
      }
      if (!this.request.tunnel && !this.request.chunked && data.length > this.request.length) {
        await this.fail(400, '不支持流水线请求');
        return;
      }
      if (this.tlsId) {
        try { await this.openOrigin(); } catch (_) {
          await this.fail(502, 'HTTPS 源站连接或证书校验失败');
          return;
        }
      } else if (!this.request.mock) await this.open();
      if (this.closed) return;
      this.ready = true;
      this.timeout(90000);
    }
    if (!this.request.tunnel) {
      if (this.request.chunked) {
        if (!this.uploadChunks) {
          this.uploadChunks = new ResponseBody();
          this.uploadChunks.initChunked();
        }
        this.uploadChunks.read(data, this.uploadSink);
        if (this.uploadSink.truncated) this.s.truncated = true;
      } else {
        if (this.s.uploaded + data.length > this.request.length) {
          this.finish('超出请求长度');
          return;
        }
        this.upload.append(data, this.s);
        this.s.uploaded += data.length;
      }
    } else {
      this.s.uploaded += data.length;
    }
    if (this.request.mock) {
      if (!this.request.chunked && this.s.uploaded === this.request.length) await this.local(200, this.config.mockBody, '');
    } else if (data.length) {
      await this.sendRemote(data);
    }
  }

  private async unwrap(message: ArrayBuffer): Promise<void> {
    const parts = debugRead(this.tlsId, message);
    if (parts[0].byteLength) await this.sendWire(parts[0]);
    if (!this.closed && parts[1].byteLength) await this.receive(new Uint8Array(parts[1]));
  }

  // Connect once to the checked numeric address, then upgrade that very socket.
  // No application bytes are sent until both platform trust and DNS SAN pass.
  private async openOrigin(): Promise<void> {
    this.timeout(25000);
    const lookup = Date.now();
    const host = this.secureHost;
    const ip = await resolveIp(host, false);
    if (this.closed) return;
    const connecting = Date.now();
    this.s.dnsMs = Math.max(0, connecting - lookup);
    const tcp = socket.constructTCPSocketInstance();
    this.remote = tcp;
    await tcp.connect({ address: { address: ip, family: 1, port: this.securePort }, timeout: 10000 });
    if (this.closed) return;
    const tls = socket.constructTLSSocketInstance(tcp);
    this.remote = null;
    this.origin = tls;
    tls.on('error', () => this.remoteClosed('源站 TLS 连接异常'));
    tls.on('close', () => this.remoteClosed(''));
    await tls.connect({ address: { address: host, family: 1, port: this.securePort },
      secureOptions: { protocols: [socket.Protocol.TLSv12, socket.Protocol.TLSv13] },
      ALPNProtocols: ['http/1.1'], skipRemoteValidation: false, timeout: 10000 });
    if (this.closed) return;
    const peer = await tls.getRemoteCertificate();
    if (this.closed) return;
    if (!debugVerifyHost(host, peer.data.slice().buffer as ArrayBuffer)) throw new Error('SAN');
    tls.on('message', (info: socket.SocketMessageInfo) => this.enqueue(info.message, false));
    this.sentAt = Date.now();
    this.s.connectMs = Math.max(0, this.sentAt - connecting);
    this.s.protocol = 'HTTP/1.1';
    await this.sendRemote(this.request.wire);
  }

  private async open(): Promise<void> {
    this.timeout(20000);
    const lookup = Date.now();
    const proxy = this.config.upstreamHost;
    let target = '';
    let ip = '';
    try {
      target = await resolveIp(this.request.host, false);
      ip = proxy ? await resolveIp(proxy, true) : target;
    } catch (_) {
      await this.fail(502, 'DNS 解析失败或目标 IPv4 不符合限制');
      return;
    }
    if (this.closed) return;
    const connecting = Date.now();
    this.s.dnsMs = Math.max(0, connecting - lookup);
    const remote = socket.constructTCPSocketInstance();
    this.remote = remote;
    remote.on('error', () => this.remoteClosed('上游连接异常'));
    remote.on('close', () => this.remoteClosed(''));
    remote.on('message', (info: socket.SocketMessageInfo) => this.enqueue(info.message, false));
    // Raw TCP, numeric destination, no TCPConnectOptions.proxy: never inherit the system HTTP proxy.
    await remote.connect({ address: { address: ip, family: 1, port: proxy ? this.config.upstreamPort : this.request.port },
      timeout: 10000 });
    if (this.closed) return;
    if (proxy) {
      // Pin the validated address even through an upstream proxy (including plain HTTP).
      const peer = `${target}:${this.request.port}`;
      const established = new Promise<void>((resolve) => { this.upstreamReady = resolve; });
      await this.sendRemote(bytes(`CONNECT ${peer} HTTP/1.1\r\nHost: ${peer}\r\n\r\n`));
      await established;
      if (this.closed) return;
    }
    this.sentAt = Date.now();
    this.s.connectMs = Math.max(0, this.sentAt - connecting);
    if (this.request.tunnel) {
      this.s.protocol = 'CONNECT';
      this.s.status = 200;
      this.responded = true;
      await this.sendClient(bytes('HTTP/1.1 200 Connection Established\r\n\r\n'));
    } else {
      await this.sendRemote(this.request.wire);
    }
  }

  private async sendRemote(data: Uint8Array): Promise<void> {
    if (this.origin && !this.closed) await this.origin.send(data.buffer as ArrayBuffer);
    if (this.remote && !this.closed) await this.remote.send({ data: data.buffer as ArrayBuffer });
  }

  private sendWire(data: ArrayBuffer): Promise<void> {
    this.clientWrites = this.clientWrites.then(async () => {
      if (!this.closed && data.byteLength) await this.client.send({ data: data });
    });
    return this.clientWrites;
  }

  private async sendClient(data: Uint8Array): Promise<void> {
    if (this.closed || !data.length) return;
    const raw = data.buffer as ArrayBuffer;
    await this.sendWire(this.tlsId ? debugWrite(this.tlsId, raw) : raw);
  }

  private async complete(reason: string = ''): Promise<void> {
    if (this.closed) return;
    if (this.tlsId) {
      try { await this.sendWire(debugWrite(this.tlsId, new ArrayBuffer(0))); } catch (_) { /* peer closed */ }
    }
    this.finish(reason);
  }

  private async reply(data: Uint8Array): Promise<void> {
    if (this.upstreamReady) {
      const n = this.responseHead.read(data);
      if (n < 0) return;
      if (this.responseHead.status() !== 200 || n !== data.length) throw new Error('upstream');
      this.responseHead = new Header();
      this.upstreamReady();
      this.upstreamReady = null;
      return;
    }
    if (this.request.tunnel) {
      if (!this.responded) throw new Error('tunnel');
      this.s.downloaded += data.length;
      await this.sendClient(data);
      return;
    }
    while (!this.responded) {
      const n = this.responseHead.read(data);
      if (n < 0) return;
      const code = this.responseHead.status();
      if (code === 101) throw new Error('upgrade');
      if (code >= 200) {
        this.firstAt = Date.now();
        this.s.waitMs = Math.max(0, this.firstAt - this.sentAt);
        this.s.protocol = this.responseHead.first.split(' ')[0];
        this.s.status = code;
        this.s.responseHeaders = this.responseHead.lines.join('\r\n');
        this.body.init(this.responseHead, this.s);
        this.responded = true;
      }
      await this.sendClient(this.responseHead.raw);
      if (!this.responded) this.responseHead = new Header();
      data = data.slice(n);
      if (!data.length) break;
    }
    if (data.length) {
      this.body.read(data, this.s);
      await this.sendClient(data);
    }
    if (this.body.done) await this.complete();
  }

  private remoteClosed(error: string): void {
    this.outgoing = this.outgoing.then(async () => {
      if (this.closed) return;
      if (!this.responded) await this.fail(502, '上游未返回有效响应');
      else await this.complete(this.body.needsMore() ? '上游响应不完整' : error);
    });
  }

  private async fail(code: number, reason: string): Promise<void> {
    if (this.closed) return;
    if (this.responded) this.finish(reason);
    else await this.local(code, reason, reason);
  }

  private async local(code: number, text: string, error: string): Promise<void> {
    this.responded = true;
    this.s.status = code;
    const data = bytes(text);
    this.s.responseHeaders = `Content-Type: text/plain; charset=utf-8\r\nContent-Length: ${data.length}\r\nConnection: close`;
    try {
      await this.sendClient(bytes(`HTTP/1.1 ${code} ${error ? 'Error' : 'OK'}\r\n${this.s.responseHeaders}\r\n\r\n`));
      if (this.s.method !== 'HEAD') {
        this.body.preview.append(data, this.s);
        this.s.downloaded = data.length;
        await this.sendClient(data);
      }
      await this.complete(error);
    } catch (_) { this.finish('客户端写入失败'); }
  }

  finish(reason: string = ''): void {
    if (this.closed) return;
    this.closed = true;
    clearTimeout(this.timer);
    if (this.upstreamReady) this.upstreamReady();
    closeClient(this.client);
    if (this.tlsId) {
      try { debugClose(this.tlsId); } catch (_) { /* already closed */ }
      this.tlsId = 0;
    }
    try { this.origin?.close().catch(() => {}); } catch (_) { /* already closed */ }
    try { this.remote?.close().catch(() => {}); } catch (_) { /* already closed */ }
    this.s.duration = Date.now() - this.s.time;
    if (this.firstAt) this.s.receiveMs = Math.max(0, Date.now() - this.firstAt);
    this.s.error = reason;
    if (!this.request.tunnel) {
      if (this.request.chunked && this.uploadChunks) {
        this.s.requestBody = this.uploadChunks.preview.text();
        this.s.requestBase64 = this.uploadChunks.preview.binary;
        this.s.uploaded = this.uploadSink.downloaded;
      } else {
        this.s.requestBody = this.upload.text();
        this.s.requestBase64 = this.upload.binary;
      }
      this.s.responseBody = this.body.preview.text();
      this.s.responseBase64 = this.body.preview.binary;
    }
    this.ended(this.s);
  }
}

export class ProxyEngine {
  private server: socket.TCPSocketServer | null = null;
  private flows: Set<Flow> = new Set<Flow>();
  private accepted: number = 0;
  private failures: number = 0;
  private lastError: string = '';

  private problem(reason: string): void {
    this.failures++;
    this.lastError = reason;
  }

  get diagnostics(): string {
    if (!this.accepted) return '等待连接 · 请核对代理地址、端口和网络可达性';
    return `接入 ${this.accepted} · 当前 ${this.flows.size}/${MAX_CLIENTS} · 异常 ${this.failures}` +
      (this.lastError ? `\n最近异常：${this.lastError}` : '');
  }

  async start(config: ProxyConfig, onSession: (s: ProxySession) => void, shouldRecord: () => boolean): Promise<void> {
    if (this.server) throw new Error('代理已启动');
    const invalid = validateDebug(config);
    if (invalid) throw new Error(invalid);
    if (!Number.isInteger(config.port) || config.port < 1024 || config.port > 65535) throw new Error('监听端口无效');
    if (config.upstreamHost && (!validHost(config.upstreamHost) || !Number.isInteger(config.upstreamPort) ||
      config.upstreamPort < 1 || config.upstreamPort > 65535 || config.upstreamPort === config.port ||
      (ipv4(config.upstreamHost) && !privateIp(config.upstreamHost) && !publicIp(config.upstreamHost)))) {
      throw new Error('上游地址或端口无效');
    }
    const snapshot = JSON.parse(JSON.stringify(config)) as ProxyConfig;
    const server = socket.constructTCPSocketServerInstance();
    const budget = new QueueBudget();
    this.accepted = 0;
    this.failures = 0;
    this.lastError = '';
    this.server = server;
    try {
      server.on('connect', (client: socket.TCPSocketConnection) => {
        if (this.server !== server) { closeClient(client); return; }
        this.accepted++;
        if (this.flows.size >= MAX_CLIENTS) {
          this.problem('并发连接已满，请稍后重试');
          closeClient(client);
          return;
        }
        const capture = shouldRecord();
        const flow: Flow = new Flow(client, snapshot, budget, (s: ProxySession) => {
          this.flows.delete(flow);
          if (this.server === server && s.error) this.problem(s.error);
          if (s.url && capture && shouldRecord()) onSession(s);
        });
        this.flows.add(flow);
        try { flow.begin(); } catch (_) { flow.finish('客户端事件注册失败'); }
      });
      await server.listen({ address: snapshot.lan ? '0.0.0.0' : '127.0.0.1', family: 1, port: snapshot.port });
      if (this.server !== server) {
        server.close().catch(() => {});
        throw new Error('已停止');
      }
    } catch (_) {
      if (this.server === server) this.stop();
      throw new Error('代理监听失败，请检查端口');
    }
  }

  stop(): void {
    const server = this.server;
    this.server = null;
    if (server) {
      try { server.off('connect'); } catch (_) { /* not listening */ }
      try { server.close().catch(() => {}); } catch (_) { /* already closed */ }
    }
    this.flows.forEach((flow: Flow) => flow.finish('代理已停止'));
    this.flows.clear();
  }
}
