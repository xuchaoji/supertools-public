import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AbortRequest, SnapshotResponse, BootstrapResponse, ConfirmRequest, ConfirmResponse, PairRequest, PairResponse, PetStatusInfo } from '../model/PanelTypes';
import { SseParser } from './SseParser';
import { RouteTrust } from './RouteTrust';

interface PetDriveRequest {
  state: string;
  text: string;
}

interface ProofRequest {
  deviceId: string;
  nonce: string;
}

interface ProofResponse {
  ok: boolean;
  proof?: string;
}

const DEFAULT_TIMEOUT_MS: number = 12_000;

/** Thin client for the `dsh-panel-bridge` companion API (docs/design.md §8.3). */
export class PanelApi {
  private baseUrl: string;
  private deviceToken: string = '';
  private alternate: string = '';
  private deviceId: string = '';
  private unauthorized: boolean = false;

  constructor(baseUrl: string, backupUrl: string = '', deviceId: string = '') {
    this.baseUrl = baseUrl.replace(/\/+$/, '');
    if (backupUrl !== this.baseUrl && RouteTrust.valid(this.baseUrl) && RouteTrust.valid(backupUrl) &&
        /^dev_[a-f0-9]{16}$/.test(deviceId)) {
      this.alternate = backupUrl;
      this.deviceId = deviceId;
    }
  }

  authFailed(): boolean {
    return this.unauthorized;
  }

  hasAlternate(): boolean {
    return this.alternate.length > 0 && !this.unauthorized;
  }

  /** Only the SSE controller can request a change. Never retry a mutation. */
  async tryAlternate(current: () => boolean): Promise<boolean> {
    if (!this.hasAlternate() || !current() || !this.deviceToken) return false;
    const alternate = this.alternate;
    const token = this.deviceToken;
    try {
      const challenge: ProofRequest = { deviceId: this.deviceId, nonce: RouteTrust.nonce() };
      const response = await this.request('POST', '/api/panel/route-proof', JSON.stringify(challenge), false, alternate);
      if (response.responseCode !== 200 || !current() || this.unauthorized || this.deviceToken !== token ||
          this.alternate !== alternate) return false;
      const body = this.parseJson<ProofResponse>(response);
      if (body.ok !== true || !RouteTrust.verify(alternate, this.deviceId, challenge.nonce, token, body.proof ?? '')) return false;
      this.alternate = this.baseUrl;
      this.baseUrl = alternate;
      return true;
    } catch {
      return false;
    }
  }

  setDeviceToken(token: string): void {
    this.deviceToken = token;
    this.unauthorized = false;
  }

  getDeviceToken(): string {
    return this.deviceToken;
  }

  getBaseUrl(): string {
    return this.baseUrl;
  }

  /** First run: exchange the launch token for a long-lived device token. */
  async pairWithToken(startupToken: string, deviceName: string): Promise<PairResponse> {
    const request: PairRequest = { startupToken: startupToken, deviceName: deviceName };
    const body: string = JSON.stringify(request);
    const response: http.HttpResponse = await this.request('POST', '/api/panel/pair-with-token', body, false);
    return this.parseJson<PairResponse>(response);
  }

  async bootstrap(): Promise<BootstrapResponse> {
    const response: http.HttpResponse = await this.request('GET', '/api/panel/bootstrap', '', true);
    return this.parseJson<BootstrapResponse>(response);
  }

  /** Small poll payload for the background catch-up loop. */
  async snapshot(): Promise<SnapshotResponse> {
    const response: http.HttpResponse = await this.request('GET', '/api/panel/snapshot', '', true);
    return this.parseJson<SnapshotResponse>(response);
  }

  async confirm(approvalId: string, decision: string, rememberRule: boolean): Promise<ConfirmResponse> {
    const request: ConfirmRequest = { approvalId: approvalId, decision: decision, rememberRule: rememberRule };
    const body: string = JSON.stringify(request);
    const response: http.HttpResponse = await this.request('POST', '/api/panel/confirm', body, true);
    return this.parseJson<ConfirmResponse>(response);
  }

  async abort(sessionId: string): Promise<ConfirmResponse> {
    const request: AbortRequest = { sessionId: sessionId };
    const body: string = JSON.stringify(request);
    const response: http.HttpResponse = await this.request('POST', '/api/panel/abort', body, true);
    return this.parseJson<ConfirmResponse>(response);
  }

  /**
   * Host-side desktop-pet capability (docs/dsh-pet-adaptation.md M1/M2).
   * `available:false` means this bridge has no dsh-pet upstream (or it is down);
   * the caller must fall back to the bundled rawfile animation.
   */
  /**
   * Fresh browser launch token for the web tab. DSH's launch token is process-scoped,
   * so after every DSH restart the stored one is dead; the bridge hands a paired
   * device a current one so the WebView can re-mint its cookie without re-pairing.
   */
  async webToken(): Promise<string> {
    try {
      const response: http.HttpResponse = await this.request('GET', '/api/panel/web-token', '', true);
      if (response.responseCode !== 200) {
        return '';
      }
      const body: Record<string, Object> = this.parseJson<Record<string, Object>>(response);
      if (body.ok !== true) {
        return '';
      }
      const token: Object | undefined = body.token;
      return typeof token === 'string' ? token : '';
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      console.info(`[panel] webToken failed: ${businessError.code} ${businessError.message}`);
      return '';
    }
  }

  async petStatus(): Promise<PetStatusInfo> {
    try {
      const response: http.HttpResponse = await this.request('GET', '/api/panel/pet/status', '', true);
      if (response.responseCode !== 200) {
        return { ok: false, available: false, error: `http_${response.responseCode}` };
      }
      const status: PetStatusInfo = this.parseJson<PetStatusInfo>(response);
      // Bridge returns `overlay: null` when dsh-pet is not available — guard before .length.
      if (typeof status.overlay === 'string' && status.overlay.length > 0 && status.overlay.startsWith('/')) {
        status.overlay = `${this.baseUrl}${status.overlay}`;
      }
      return status;
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      console.warn(`[panel] petStatus failed: ${businessError.code} ${businessError.message}`);
      return { ok: false, available: false, error: `${businessError.code}: ${businessError.message}` };
    }
  }

  /**
   * Push the *followed* session's phase so the desktop pet mirrors what the user is
   * watching instead of dsh-pet's global workStatus (bridge `/api/panel/pet/drive`).
   */
  async petDrive(state: string, text: string = ''): Promise<boolean> {
    try {
      const data: PetDriveRequest = { state: state, text: text };
      const body: string = JSON.stringify(data);
      const response: http.HttpResponse = await this.request('POST', '/api/panel/pet/drive', body, true);
      if (response.responseCode !== 200) {
        const raw: string = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
        console.info(`[panel] petDrive http_${response.responseCode}: ${raw.substring(0, 160)}`);
      }
      return response.responseCode === 200;
    } catch (error) {
      const businessError: BusinessError = error as BusinessError;
      console.info(`[panel] petDrive failed: ${businessError.code} ${businessError.message}`);
      return false;
    }
  }

  /**
   * Callbacks fire on the http callback thread — marshal to the UI thread in the caller.
   */
  openEvents(
    sessionId: string,
    onEvent: (type: string, data: string) => void,
    onError: (message: string) => void,
    onClose: () => void,
    lastEventId: string = ''
  ): () => void {
    const request: http.HttpRequest = http.createHttp();
    const header: Record<string, string> = {
      'Accept': 'text/event-stream',
      'Cache-Control': 'no-store',
      'Authorization': `Bearer ${this.deviceToken}`
    };
    if (lastEventId.length > 0) {
      header['Last-Event-ID'] = lastEventId;
    }
    let query: string = '';
    if (sessionId.length > 0) {
      query = `?sessionId=${encodeURIComponent(sessionId)}`;
    }
    const parser: SseParser = new SseParser((type: string, data: string, id: string) => {
      onEvent(type, data);
    });

    request.on('dataReceive', (chunk: ArrayBuffer) => {
      parser.push(chunk);
    });
    request.on('dataEnd', () => {
      parser.end();
    });

    const options: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: header,
      connectTimeout: 10_000,
      readTimeout: 600_000,
      maxRedirects: 0,
      usingCache: false
    };
    request.requestInStream(`${this.baseUrl}/api/panel/events${query}`, options).then(() => {
      onClose();
    }).catch((error: BusinessError) => {
      onError(`${error.code}: ${error.message}`);
      onClose();
    });

    return () => {
      request.destroy();
    };
  }

  private async request(method: string, path: string, body: string, authorized: boolean,
    probeUrl: string = ''): Promise<http.HttpResponse> {
    const origin: string = authorized || !probeUrl ? this.baseUrl : probeUrl;
    const timeout: number = probeUrl ? 4500 : DEFAULT_TIMEOUT_MS;
    const request: http.HttpRequest = http.createHttp();
    const header: Record<string, string> = { 'Content-Type': 'application/json' };
    if (authorized) {
      header['Authorization'] = `Bearer ${this.deviceToken}`;
    }
    const options: http.HttpRequestOptions = {
      method: method === 'POST' ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: header,
      connectTimeout: timeout,
      readTimeout: timeout,
      maxRedirects: 0,
      usingCache: false
    };
    if (body.length > 0) {
      options.extraData = body;
    }
    try {
      const response = await request.request(`${origin}${path}`, options);
      if (authorized && method === 'GET' && origin === this.baseUrl &&
          (path === '/api/panel/bootstrap' || path === '/api/panel/snapshot')) {
        if (response.responseCode === 401 || response.responseCode === 403) this.unauthorized = true;
        if (response.responseCode === 200) this.unauthorized = false;
      }
      return response;
    } finally {
      request.destroy();
    }
  }

  private parseJson<T>(response: http.HttpResponse): T {
    const raw: string = typeof response.result === 'string' ? response.result : JSON.stringify(response.result);
    return JSON.parse(raw) as T;
  }
}
