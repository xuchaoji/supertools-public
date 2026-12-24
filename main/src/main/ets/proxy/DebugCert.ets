import { debugCa, debugReset } from 'libhdc_z.so';
import { validHost, ipv4 } from './EngineHttp';

export function checkDebugHost(host: string): boolean {
  return host === host.toLowerCase() && validHost(host) && !ipv4(host);
}

export function prepareCert(host: string): ArrayBuffer {
  if (!checkDebugHost(host)) throw new Error('请输入单个完整测试域名');
  return debugCa(host);
}

export function resetCert(): void {
  debugReset();
}
