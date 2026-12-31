// Share targets supply data, never a destination, command or credential. No file is opened here.
export function sharedFiles(uris: string[], ownBundle: string): string[] {
  if (!ownBundle || !uris.length || uris.length > 50) return [];
  const result: string[] = [];
  const names = new Set<string>();
  for (const uri of uris) {
    if (typeof uri !== 'string' || uri.length > 4096 || !/^file:\/\/[a-zA-Z0-9_.-]+\//.test(uri) || /[?#\\]/.test(uri)) return [];
    const parts = uri.substring(7).split('/');
    const authority = parts.shift();
    if (!authority || authority === '.' || authority === '..' || authority.toLowerCase() === ownBundle.toLowerCase()) return [];
    let name = '';
    try {
      for (const part of parts) {
        name = decodeURIComponent(part);
        if (!name || name.length > 255 || name.trim() !== name || name === '.' || name === '..' ||
          /[\/\\\x00-\x1f\x7f-\x9f\u061c\u200b-\u200f\u2028-\u202e\u2066-\u2069\ufeff\ufffd]/.test(name)) return [];
      }
    } catch (_) { return []; }
    if (names.has(name)) return [];
    names.add(name);
    result.push(uri);
  }
  return result;
}

export class SftpInbox {
  private static pending: string[] = [];
  private static expires: number = 0;
  private static serial: number = 0;
  private static timer: number = -1;

  static clear(): number {
    SftpInbox.serial++;
    if (SftpInbox.timer !== -1) clearTimeout(SftpInbox.timer);
    SftpInbox.timer = -1;
    SftpInbox.pending = [];
    SftpInbox.expires = 0;
    return SftpInbox.serial;
  }

  static put(token: number, uris: string[], own: string): boolean {
    if (token !== SftpInbox.serial) return false;
    const safe = sharedFiles(uris, own);
    if (!safe.length) return false;
    SftpInbox.pending = safe;
    SftpInbox.expires = Date.now() + 600000;
    SftpInbox.timer = setTimeout(() => { if (token === SftpInbox.serial) SftpInbox.clear(); }, 600000);
    return true;
  }

  static take(): string[] {
    const result = Date.now() < SftpInbox.expires ? SftpInbox.pending : [];
    SftpInbox.clear();
    return result;
  }
}
