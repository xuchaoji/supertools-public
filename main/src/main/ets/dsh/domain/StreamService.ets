import { http } from '@kit.NetworkKit';
import { connection } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { PanelApi } from '../net/PanelApi';
import { SseParser } from '../net/SseParser';

/**
 * Process-level SSE manager (replaces the page-owned stream).
 *
 * Goal: the stream must outlive the page. The stream previously lived in the
 * page component, so a destroyed window killed it; here the connection, the
 * Last-Event-ID cursor and the reconnect policy live in a singleton owned by the
 * app process, and pages merely subscribe/unsubscribe.
 *
 * A dedicated Worker was attempted first and rejected: this toolchain
 * (useNormalizedOHMUrl) rejects every worker path form tried with error
 * 10200007. The singleton keeps the same durability guarantee for the page
 * lifecycle, which is what the scenario actually needs.
 */
export class StreamService {
  private static instance: StreamService | null = null;

  private api: PanelApi | null = null;
  private probing: boolean = false;
  private streamEpoch: string = '';
  private baseUrl: string = '';
  private token: string = '';
  private sessionId: string = '';
  private lastEventId: string = '';
  private resumeSince: number = 0;
  private generation: number = 0;
  private lastReconnectReason: string = '';
  private lastReconnectAt: number = 0;
  private request: http.HttpRequest | null = null;
  private backoffMs: number = 1000;
  private active: boolean = false;
  private networkWatched: boolean = false;
  private netHandle: connection.NetConnection | null = null;
  private reconnectTimer: number = -1;
  private silentTimer: number = -1;
  private onEvent: (type: string, data: string) => void = () => {};
  private onStatus: (state: string, detail: string) => void = () => {};

  static get(): StreamService {
    if (StreamService.instance === null) {
      StreamService.instance = new StreamService();
    }
    return StreamService.instance;
  }

  listen(onEvent: (type: string, data: string) => void, onStatus: (state: string, detail: string) => void): void {
    this.onEvent = onEvent;
    this.onStatus = onStatus;
  }

  isRunning(): boolean {
    return this.active;
  }

  epoch(): string {
    return this.streamEpoch;
  }

  startApi(api: PanelApi, sessionId: string, resumeFrom: string = '', resumeEpoch: string = ''): void {
    this.start(api.getBaseUrl(), api.getDeviceToken(), sessionId, resumeFrom, api, resumeEpoch);
  }

  /** (Re)configure credentials and open the stream for one scope. */
  start(baseUrl: string, token: string, sessionId: string, resumeFrom: string = '', api: PanelApi | null = null,
    resumeEpoch: string = ''): void {
    let epoch: string = this.token === token && this.api === api ? this.streamEpoch : '';
    if (!epoch && /^[a-f0-9]{32}$/.test(resumeEpoch)) epoch = resumeEpoch;
    this.stop();
    this.api = api;
    this.streamEpoch = epoch;
    this.lastReconnectReason = '';
    this.resumeSince = 0;
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    this.token = token;
    this.sessionId = sessionId;
    // Cold-start resume: the journal carries the cursor, so a restarted process
    // replays only what it missed instead of re-reading the whole ring.
    this.lastEventId = /^[0-9]+$/.test(resumeFrom) ? resumeFrom : '';
    this.backoffMs = 1000;
    this.active = true;
    this.watchNetwork();
    this.connect();
  }

  /** Current cursor, persisted by the page journal. */
  cursor(): string {
    return this.lastEventId;
  }

  /**
   * Foreground compensation: while backgrounded the OS may retire the socket
   * without any callback. Resume from the page's last committed sequence; the
   * host resets it if its event bus has restarted.
   */
  restart(): void {
    if (!this.active || this.baseUrl.length === 0) {
      return;
    }
    this.clearTimers();
    this.destroy();
    this.backoffMs = 1000;
    this.connect();
  }

  /** Catch-up cursor used on resume (host accepts `sinceSeq` as a query param). */
  setResumeSince(seq: number): void {
    this.resumeSince = seq > 0 ? seq : 0;
  }

  /** Connectivity awareness: an offline gap must not burn the retry budget. */
  private watchNetwork(): void {
    if (this.networkWatched) {
      return;
    }
    this.networkWatched = true;
    try {
      const net: connection.NetConnection = connection.createNetConnection();
      this.netHandle = net;
      net.on('netAvailable', () => {
        // Only react when there is no live stream: tearing down a healthy request
        // mid-frame is what produced the 2300023 write errors.
        if (this.active && this.request === null && !this.probing) {
          this.backoffMs = 1000;
          this.onStatus('network-restored', '');
          this.connect();
        }
      });
      net.on('netLost', () => {
        if (this.active) {
          this.scheduleReconnect('网络断开');
          this.onStatus('offline', '网络已断开');
        }
      });
      net.register(() => {});
    } catch {
      // Older devices may not expose link events; the retry loop still works.
    }
  }

  stop(): void {
    this.active = false;
    this.api = null;
    this.token = '';
    this.streamEpoch = '';
    this.clearTimers();
    this.destroy();
  }

  private clearTimers(): void {
    if (this.reconnectTimer >= 0) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
    if (this.silentTimer >= 0) {
      clearTimeout(this.silentTimer);
      this.silentTimer = -1;
    }
  }

  private destroy(): void {
    this.generation++;
    this.probing = false;
    if (this.request !== null) {
      try {
        this.request.destroy();
      } catch {
        // Already closed.
      }
      this.request = null;
    }
  }

  private authFailed(detail: string): void {
    this.stop();
    this.onStatus('auth-failed', detail);
  }

  private scheduleReconnect(reason: string, transportFailure: boolean = false): void {
    this.clearTimers();
    this.destroy();
    if (!this.active) {
      return;
    }
    // Keep the UI honest but not chatty: report a reason once, not every cycle.
    const now: number = Date.now();
    if (reason !== this.lastReconnectReason || now - this.lastReconnectAt > 5000) {
      this.lastReconnectReason = reason;
      this.lastReconnectAt = now;
      this.onStatus('reconnecting', reason);
    }
    const delay: number = this.backoffMs;
    this.backoffMs = Math.min(this.backoffMs * 2, 15000);
    const generation = this.generation;
    this.reconnectTimer = setTimeout(() => {
      if (generation !== this.generation || !this.active) return;
      const api = this.api;
      if (api !== null && api.authFailed()) {
        this.authFailed('设备授权失效');
        return;
      }
      if (transportFailure && api !== null && api.hasAlternate()) {
        this.probing = true;
        const current = (): boolean => generation === this.generation && this.active && api === this.api;
        api.tryAlternate(current).then((changed: boolean) => {
          if (!current()) return;
          this.probing = false;
          if (changed) {
            this.baseUrl = api.getBaseUrl();
            this.onStatus('route-changed', this.baseUrl);
          }
          if (current()) this.connect();
        });
        return;
      }
      this.connect();
    }, delay);
  }

  private connect(): void {
    if (!this.active || this.baseUrl.length === 0) {
      return;
    }
    if (this.request !== null) {
      // Already streaming: a second connect would destroy the live request.
      return;
    }
    this.clearTimers();
    this.destroy();

    const request: http.HttpRequest = http.createHttp();
    this.request = request;
    const header: Record<string, string> = {
      'Accept': 'text/event-stream',
      'Cache-Control': 'no-store',
      'Authorization': `Bearer ${this.token}`
    };
    if (this.resumeSince === 0 && this.lastEventId.length > 0) {
      header['Last-Event-ID'] = this.lastEventId;
    }
    let query: string = '';
    if (this.sessionId.length > 0) {
      query = `?sessionId=${encodeURIComponent(this.sessionId)}`;
    }
    if (this.resumeSince > 0) {
      query = `${query.length > 0 ? query : '?'}${query.length > 0 ? '&' : ''}sinceSeq=${this.resumeSince}`;
    }
    if (this.streamEpoch) {
      query += `${query ? '&' : '?'}epoch=${this.streamEpoch}`;
    }

    // Every connect gets a generation. A destroyed request still reports its
    // 2300023 rejection later; without this guard that late callback kills the
    // NEW request and the service reconnects forever.
    const generation: number = ++this.generation;
    const isCurrent = (): boolean => generation === this.generation;

    let received: boolean = false;
    let hadResponse: boolean = false;
    let pendingEpoch: string = '';
    request.on('headersReceive', () => { hadResponse = true; });
    const ready = (epoch: string): void => {
      if (!isCurrent() || received) return;
      received = true;
      // Do not pair an old cursor with a new host epoch before the reset
      // frame has arrived: the connection may die between the two frames.
      if (epoch && this.streamEpoch && epoch !== this.streamEpoch) pendingEpoch = epoch;
      else if (epoch) this.streamEpoch = epoch;
      if (this.resumeSince > 0) this.lastEventId = `${this.resumeSince}`;
      this.resumeSince = 0;
      this.backoffMs = 1000;
      this.onStatus('connected', '');
    };
    const parser = new SseParser((type: string, data: string, id: string) => {
      if (!isCurrent() || !/^[0-9]+$/.test(id)) return;
      ready('');
      if (!isCurrent()) return;
      if (type === 'panel/reset' && pendingEpoch) {
        this.streamEpoch = pendingEpoch;
        pendingEpoch = '';
      }
      this.onEvent(type, data);
      if (isCurrent()) this.lastEventId = id;
    }, ready);

    // The bridge sends comment frames every 15s, even with no business events.
    const armTimeout = (): void => {
      if (this.silentTimer >= 0) {
        clearTimeout(this.silentTimer);
      }
      this.silentTimer = setTimeout(() => {
        if (isCurrent()) {
          this.scheduleReconnect('静默 35s', received || !hadResponse);
        }
      }, 35000);
    };
    armTimeout();
    request.on('dataReceive', (chunk: ArrayBuffer) => {
      if (!isCurrent()) {
        return;
      }
      hadResponse = true;
      armTimeout();
      parser.push(chunk);
    });
    request.on('dataEnd', () => {
      if (this.active && isCurrent()) {
        parser.end();
        // dataEnd commonly precedes requestInStream's HTTP status. Keep the
        // generation alive for that result, otherwise a 401 looks like EOF.
        this.clearTimers();
        this.silentTimer = setTimeout(() => {
          if (isCurrent()) this.scheduleReconnect('流已结束');
        }, 1500);
      }
    });

    request.requestInStream(`${this.baseUrl}/api/panel/events${query}`, {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 10000,
      readTimeout: 600000,
      maxRedirects: 0,
      usingCache: false
    }).then((status: number) => {
      if (!this.active || !isCurrent()) return;
      if (status === 401 || status === 403) {
        this.authFailed(`HTTP ${status}`);
        return;
      }
      this.scheduleReconnect(`HTTP ${status}`, status === 502 || status === 503 || status === 504);
    }).catch((error: BusinessError) => {
      if (this.active && isCurrent()) {
        // DNS/connect/timeout, empty response, send and receive failures only.
        // Never switch on a TLS, redirect, authorization or application error.
        const transport = [2300006, 2300007, 2300028, 2300052, 2300055, 2300056].includes(error.code);
        this.scheduleReconnect(`${error.code}`, transport && (received || !hadResponse));
      }
    });
  }
}
