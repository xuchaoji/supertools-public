import { connection, socket } from '@kit.NetworkKit';
import { ProxyConfig, ProxySession } from './Models';
import { bytes, Header, ipv4, privateIp, publicIp, Preview, Request, ResponseBody, validHost } from './EngineHttp';

const MAX_CLIENTS: number = 16;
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

// Two independent ordered queues: a slow write must not reorder fragments or block the opposite direction.
class Flow {
  private client: socket.TCPSocketConnection;
  private remote: socket.TCPSocket | null = null;
  private config: ProxyConfig;
  private ended: (s: ProxySession) => void;
  private s: ProxySession = new ProxySession();
  private request: Request = new Request();
  private requestHead: Header = new Header();
  private responseHead: Header = new Header();
  private upload: Preview = new Preview();
  private body: ResponseBody = new ResponseBody();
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

  constructor(client: socket.TCPSocketConnection, config: ProxyConfig, ended: (s: ProxySession) => void) {
    this.client = client;
    this.config = config;
    this.ended = ended;
  }

  begin(): void {
    this.timeout(15000);
    this.client.on('close', () => this.finish());
    this.client.on('error', () => this.finish('客户端连接异常'));
    this.client.on('message', (info: socket.SocketMessageInfo) => {
      if (!this.s.source) {
        const ip = info.remoteInfo.address;
        if (ip !== (this.config.lan ? this.config.clientIp : '127.0.0.1')) {
          this.finish();
          return;
        }
        this.s.source = ip;
      }
      this.enqueue(info.message, true);
    });
  }

  private timeout(ms: number): void {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.finish('连接超时'), ms);
  }

  private enqueue(message: ArrayBuffer, fromClient: boolean): void {
    if (this.closed || !message.byteLength) return;
    this.pending += message.byteLength;
    if (this.pending > MAX_PENDING || ++this.fragments > 1024) {
      this.finish('发送队列超限');
      return;
    }
    const run = async (): Promise<void> => {
      if (this.closed) return;
      try {
        if (this.ready) this.timeout(90000);
        if (fromClient) await this.receive(new Uint8Array(message));
        else await this.reply(new Uint8Array(message));
      } catch (_) {
        await this.fail(502, '上游连接或报文异常');
      } finally {
        this.pending -= message.byteLength;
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
        this.request.parse(this.requestHead, this.config, this.s);
      } catch (_) {
        await this.fail(400, '请求格式错误或不支持');
        return;
      }
      if (this.request.blocked) {
        await this.fail(403, '规则或地址限制');
        return;
      }
      data = data.slice(n);
      if (!this.request.tunnel && data.length > this.request.length) {
        await this.fail(400, '不支持流水线请求');
        return;
      }
      if (!this.request.mock) await this.open();
      if (this.closed) return;
      this.ready = true;
      this.timeout(90000);
    }
    if (!this.request.tunnel) {
      if (this.s.uploaded + data.length > this.request.length) {
        this.finish('超出请求长度');
        return;
      }
      this.upload.append(data, this.s);
    }
    this.s.uploaded += data.length;
    if (this.request.mock) {
      if (this.s.uploaded === this.request.length) await this.local(200, this.config.mockBody, '');
    } else if (data.length) {
      await this.sendRemote(data);
    }
  }

  private async open(): Promise<void> {
    this.timeout(20000);
    const lookup = Date.now();
    const target = await resolveIp(this.request.host, false);
    const proxy = this.config.upstreamHost;
    const ip = proxy ? await resolveIp(proxy, true) : target;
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
    if (this.remote && !this.closed) await this.remote.send({ data: data.buffer as ArrayBuffer });
  }

  private async sendClient(data: Uint8Array): Promise<void> {
    if (!this.closed && data.length) await this.client.send({ data: data.buffer as ArrayBuffer });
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
    if (this.body.done) this.finish();
  }

  private remoteClosed(error: string): void {
    this.outgoing = this.outgoing.then(async () => {
      if (this.closed) return;
      if (!this.responded) await this.fail(502, '上游未返回有效响应');
      else this.finish(this.body.needsMore() ? '上游响应不完整' : error);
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
      this.finish(error);
    } catch (_) { this.finish('客户端写入失败'); }
  }

  finish(reason: string = ''): void {
    if (this.closed) return;
    this.closed = true;
    clearTimeout(this.timer);
    if (this.upstreamReady) this.upstreamReady();
    closeClient(this.client);
    try { this.remote?.close().catch(() => {}); } catch (_) { /* already closed */ }
    this.s.duration = Date.now() - this.s.time;
    if (this.firstAt) this.s.receiveMs = Math.max(0, Date.now() - this.firstAt);
    this.s.error = reason;
    if (!this.request.tunnel) {
      this.s.requestBody = this.upload.text();
      this.s.requestBase64 = this.upload.binary;
      this.s.responseBody = this.body.preview.text();
      this.s.responseBase64 = this.body.preview.binary;
    }
    this.ended(this.s);
  }
}

export class ProxyEngine {
  private server: socket.TCPSocketServer | null = null;
  private flows: Set<Flow> = new Set<Flow>();

  async start(config: ProxyConfig, onSession: (s: ProxySession) => void, shouldRecord: () => boolean): Promise<void> {
    if (this.server) throw new Error('代理已启动');
    if (!Number.isInteger(config.port) || config.port < 1024 || config.port > 65535) throw new Error('监听端口无效');
    if (config.lan && !privateIp(config.clientIp)) throw new Error('请指定单个私网 IPv4');
    if (config.upstreamHost && (!validHost(config.upstreamHost) || !Number.isInteger(config.upstreamPort) ||
      config.upstreamPort < 1 || config.upstreamPort > 65535 || config.upstreamPort === config.port ||
      (ipv4(config.upstreamHost) && !privateIp(config.upstreamHost) && !publicIp(config.upstreamHost)))) {
      throw new Error('上游地址或端口无效');
    }
    const snapshot = JSON.parse(JSON.stringify(config)) as ProxyConfig;
    const server = socket.constructTCPSocketServerInstance();
    this.server = server;
    try {
      server.on('connect', (client: socket.TCPSocketConnection) => {
        if (this.server !== server || this.flows.size >= MAX_CLIENTS) {
          closeClient(client);
          return;
        }
        const capture = shouldRecord();
        const flow: Flow = new Flow(client, snapshot, (s: ProxySession) => {
          this.flows.delete(flow);
          if (s.url && capture && shouldRecord()) onSession(s);
        });
        this.flows.add(flow);
        try { flow.begin(); } catch (_) { flow.finish(); }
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
