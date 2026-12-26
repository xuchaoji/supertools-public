export class FramePreview {
  outgoing: boolean = false;
  at: number = 0;
  opcode: number = 1;
  text: string = '';
}

export class ProxySession {
  protocol: string = '';
  dnsMs: number = -1;
  connectMs: number = -1;
  waitMs: number = -1;
  receiveMs: number = -1;
  frames: FramePreview[] = [];
  id: string = `${Date.now()}-${Math.random()}`;
  time: number = Date.now();
  duration: number = 0;
  source: string = '';
  method: string = 'GET';
  url: string = '';
  host: string = '';
  status: number = 0;
  requestHeaders: string = '';
  responseHeaders: string = '';
  requestBody: string = '';
  responseBody: string = '';
  requestBase64: boolean = false;
  responseBase64: boolean = false;
  uploaded: number = 0;
  downloaded: number = 0;
  truncated: boolean = false;
  error: string = '';
  favorite: boolean = false;
}

export class ProxyConfig {
  port: number = 8888;
  debugEnabled: boolean = false;
  debugExclude: string = '';
  debugHost: string = '';
  // 默认同时监听本机回环与任意私网设备，减少开箱配置。
  lan: boolean = true;
  clientIp: string = '';
  include: string = '';
  exclude: string = '';
  block: string = '';
  mockUrl: string = '';
  mockBody: string = '';
  replaceFrom: string = '';
  replaceTo: string = '';
  upstreamHost: string = '';
  upstreamPort: number = 8080;
  persist: boolean = false;
}
