import { PreferencesUtil } from '@pura/harmony-utils';
import { SpKeys } from '../constant/SpKeys';

@ObservedV2
export class ReadingState {
  @Trace level: number = 1;
  @Trace hasWallpaper: boolean = false;
}

const readingState: ReadingState = new ReadingState();

// V1 壁纸层使用 AppStorage，V2 表面观察同一份档位与解码状态。
export class Readability {
  private static restored: boolean = false;

  static state(): ReadingState { return readingState; }

  private static normalize(value: number): number {
    return Number.isInteger(value) && value >= 0 && value <= 3 ? value : 1;
  }

  static level(): number {
    if (!Readability.restored) {
      try {
        readingState.level = Readability.normalize(PreferencesUtil.getNumberSync(SpKeys.READING_LEVEL, 1));
        Readability.restored = true;
        AppStorage.setOrCreate<number>('ReadingLevel', readingState.level);
      } catch { return 1; }
    }
    return readingState.level;
  }

  static setLevel(value: number): void {
    const level = Readability.normalize(value);
    PreferencesUtil.putSync(SpKeys.READING_LEVEL, level);
    Readability.restored = true;
    readingState.level = level;
    AppStorage.setOrCreate<number>('ReadingLevel', level);
  }

  static setSettings(active: boolean): void {
    AppStorage.setOrCreate<boolean>('ReadingSettings', active);
  }

  static setWallpaper(ready: boolean): void { readingState.hasWallpaper = ready; }

  private static neutral(alpha: number, dark: boolean): string {
    return dark ? `rgba(0, 0, 0, ${alpha})` : `rgba(255, 255, 255, ${alpha})`;
  }

  static tint(level: number, scene: string, dark: boolean): string {
    let stops: number[] = [0.24, 0.54, 0.72, 0.94];
    switch (scene) {
      case 'home': stops = [0.08, 0.20, 0.43, 0.84]; break;
      case 'settings': stops = [0.18, 0.42, 0.66, 0.92]; break;
      case 'data': stops = [0.38, 0.66, 0.80, 0.96]; break;
      case 'notes': stops = [0.50, 0.75, 0.86, 0.97]; break;
      case 'cpamc': stops = [0.48, 0.72, 0.84, 0.96]; break;
    }
    const alpha = stops[Readability.normalize(level)];
    return Readability.neutral(dark ? Math.min(0.98, alpha + 0.06) : alpha, dark);
  }

  static surface(level: number, ready: boolean, dark: boolean): string {
    if (!ready) return 'transparent';
    return Readability.neutral([0.12, 0.36, 0.54, 0.82][Readability.normalize(level)], dark);
  }

  static button(level: number, ready: boolean, dark: boolean): string {
    if (!ready) return 'transparent';
    return Readability.neutral([0.24, 0.54, 0.68, 0.90][Readability.normalize(level)], dark);
  }
}
