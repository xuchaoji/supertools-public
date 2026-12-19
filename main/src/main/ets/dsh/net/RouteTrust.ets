import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { PairResponse } from '../model/PanelTypes';

/** Routes are learned exclusively from the HTTPS pair response, never the deep link. */
export class RouteTrust {
  static valid(origin: string): boolean {
    if (typeof origin !== 'string' || origin.length > 270 || origin !== origin.toLowerCase()) return false;
    const match = origin.match(/^https:\/\/([a-z0-9.-]+|\[[a-f0-9:]+\])(?::([1-9][0-9]{0,4}))?$/);
    if (match === null || (match[2] !== undefined && Number(match[2]) > 65535)) return false;
    return !/^(localhost|.*\.localhost|127\..*|0\.0\.0\.0|\[::1?\])$/.test(match[1]);
  }

  static backup(primary: string, pair: PairResponse): string {
    const routes = pair.routes;
    if (!pair.ok || !Array.isArray(routes) || routes.length !== 2 || !RouteTrust.valid(primary) ||
      !/^dev_[a-f0-9]{16}$/.test(pair.device?.id ?? '')) return '';
    const other = routes[0] === primary ? routes[1] : (routes[1] === primary ? routes[0] : '');
    return other !== primary && RouteTrust.valid(other) ? other : '';
  }

  private static hex(bytes: Uint8Array): string {
    let text = '';
    for (let i = 0; i < bytes.length; i++) text += bytes[i].toString(16).padStart(2, '0');
    return text;
  }

  static nonce(): string {
    return RouteTrust.hex(cryptoFramework.createRandom().generateRandomSync(32).data);
  }

  static verify(origin: string, deviceId: string, nonce: string, token: string, proof: string): boolean {
    if (typeof proof !== 'string' || !/^[0-9a-f]{64}$/.test(proof)) return false;
    const encoder = new util.TextEncoder();
    const digest = cryptoFramework.createMd('SHA256');
    digest.updateSync({ data: encoder.encodeInto(token) });
    const key = cryptoFramework.createSymKeyGenerator('HMAC').convertKeySync(digest.digestSync());
    const mac = cryptoFramework.createMac('SHA256');
    mac.initSync(key);
    mac.updateSync({ data: encoder.encodeInto(`panel-route-v1\n${origin}\n${deviceId}\n${nonce}`) });
    const expected = RouteTrust.hex(mac.doFinalSync().data);
    let diff = 0;
    for (let i = 0; i < expected.length; i++) diff |= expected.charCodeAt(i) ^ proof.charCodeAt(i);
    return diff === 0;
  }
}
