export function hexColor(r: number, g: number, b: number): string {
  return '#' + [r, g, b].map((v: number) => Math.round(v).toString(16).padStart(2, '0')).join('').toUpperCase();
}

export function normalizeHex(text: string): string {
  const digits = text.trim().replace(/^(#|0x)/i, '').toUpperCase();
  if (/^[0-9A-F]{3}$/.test(digits)) {
    return '#' + digits.split('').map((c: string) => c + c).join('');
  }
  return /^[0-9A-F]{6}$/.test(digits) ? '#' + digits : '';
}

export function hsvHex(h: number, s: number, v: number): string {
  const channel = (n: number): number => {
    const k = (n + h / 60) % 6;
    return 255 * v * (1 - s * Math.max(0, Math.min(k, 4 - k, 1)));
  };
  return hexColor(channel(5), channel(3), channel(1));
}

export function hexHsv(hex: string, fallbackHue: number): number[] {
  const rgb = parseInt(hex.substring(1), 16);
  const r = rgb >> 16;
  const g = (rgb >> 8) & 255;
  const b = rgb & 255;
  const max = Math.max(r, g, b);
  const d = max - Math.min(r, g, b);
  if (!d) return [fallbackHue, 0, max / 255];
  const sector = max === r ? (g - b) / d : max === g ? 2 + (b - r) / d : 4 + (r - g) / d;
  return [(sector * 60 + 360) % 360, d / max, max / 255];
}
