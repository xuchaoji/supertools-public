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

  static setWallpaper(ready: boolean): void { readingState.hasWallpaper = ready; }

  private static neutral(alpha: number, dark: boolean): string {
    return dark ? `rgba(0, 0, 0, ${alpha})` : `rgba(255, 255, 255, ${alpha})`;
  }

  // 背景不随页面改变；文字密集区域通过卡片而非整页加深。
  static tint(level: number, dark: boolean): string {
    return Readability.neutral([0.12, 0.36, 0.60, 0.84][Readability.normalize(level)], dark);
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
