import { window, display } from '@kit.ArkUI';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { preferences } from '@kit.ArkData';
import { TargetConstants } from 'main/ets/TargetConstants';

/** One non-touchable rendering surface and a small, independent body hit target.
 * Coordinates are physical pixels; saved (x,y) always points to the 260px stage. */
const PET_SIZE: number = 260;
const BUBBLE_BAND: number = 280;
const CANVAS_WIDTH: number = 440;
const HIT_LEFT: number = 42;
const HIT_TOP: number = 60;
const GEOM_VERSION: number = 4;
const PERMISSION: Permissions = 'ohos.permission.SYSTEM_FLOAT_WINDOW';
const PET_STORE: string = 'panel_pet';

export class FloatPetPresenter {
  readonly inline: boolean = !TargetConstants.HAS_FLOATING_PERM || !FloatPetPresenter.isSupported();
  private static shared: FloatPetPresenter | null = null;
  private context: common.UIAbilityContext;
  private controller: window.Window | null = null;
  private target: window.Window | null = null;
  private running: boolean = false;
  private renewAt: number = 0;
  private retryAfter: number = 0;
  private tapHandler: (() => void) | null = null;
  private displayDownAt: number = 0;
  private displayDownX: number = 0;
  private displayDownY: number = 0;
  private dragging: boolean = false;
  private pressed: boolean = false;
  private moving: boolean = false;
  private originX: number = 0;
  private originY: number = 0;
  private width: number = CANVAS_WIDTH;
  private band: number = BUBBLE_BAND;
  private offset: number = -1;
  private lastTouchX: number = 0;
  private lastTouchY: number = 0;
  private hintTimer: number = -1;
  private lastTapAt: number = 0;
  private lastTapX: number = 0;
  private lastTapY: number = 0;

  /** Called only for a double tap on the pet body; the bubble area is pass-through. */
  onDoubleTap(handler: () => void): void {
    this.tapHandler = handler;
  }

  // Only the body TYPE_FLOAT receives DOWN; the canvas is pass-through.
  async restorePanel(parameters: Record<string, Object> = {}): Promise<boolean> {
    if (this.target === null) return false;
    try {
      // Passing Want parameters is important: restoreMainWindow() alone raises the
      // main window but does not deliver onNewWant(), so the web intent is lost.
      await this.target.restoreMainWindow(parameters);
      return true;
    } catch (error) {
      console.warn(`[panel] pet restoreMainWindow failed: ${(error as BusinessError).code}`);
      return false;
    }
  }

  // Bridge URLs last ten minutes. Keep the existing window and position on renewal.
  setOverlay(url: string): void {
    const joiner: string = url.includes('?') ? '&' : '?';
    const src: string = url.length > 0 ? `${url}${joiner}panelCanvas=${this.width}` : '';
    AppStorage.setOrCreate<string>('petOverlayUrl', src);
    const revision: number = AppStorage.get<number>('petOverlayRevision') ?? 0;
    AppStorage.setOrCreate<number>('petOverlayRevision', revision + 1);
    this.renewAt = Date.now() + (url.length > 0 ? 480000 : 15000);
    this.retryAfter = Date.now() + 15000;
  }

  requestRefresh(): void {
    this.renewAt = 0;
  }

  needsRefresh(): boolean {
    return this.running && Date.now() >= Math.max(this.renewAt, this.retryAfter);
  }

  deferRefresh(): void {
    this.retryAfter = Date.now() + 30000;
  }
  private x: number = 96;
  private y: number = 460;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    FloatPetPresenter.shared = this;
  }

  /** The overlay page reaches the live presenter through this handle. */
  static instance(): FloatPetPresenter | null {
    return FloatPetPresenter.shared;
  }

  static async hasPermission(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const manager: abilityAccessCtrl.AtManager = abilityAccessCtrl.createAtManager();
      const status: abilityAccessCtrl.GrantStatus =
        await manager.checkAccessToken(context.applicationInfo.accessTokenId, PERMISSION);
      return status === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch {
      return false;
    }
  }

  static isSupported(): boolean {
    try {
      return canIUse('SystemCapability.Window.SessionManager');
    } catch {
      return false;
    }
  }

  isRunning(): boolean {
    return this.running;
  }

  private prefs: preferences.Preferences | null = null;
  private saveTimer: number = -1;

  private async ensurePrefs(): Promise<preferences.Preferences | null> {
    try {
      if (this.prefs === null) {
        this.prefs = await preferences.getPreferences(this.context, { name: PET_STORE });
      }
      return this.prefs;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      console.warn(`[panel] pet prefs unavailable: ${err.code}`);
      return null;
    }
  }

  /** Debounced position save: a drag emits dozens of moves, save the final one. */
  private scheduleSave(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.saveState(true);
    }, 400);
  }

  private screenWidth: number = 0;
  private screenHeight: number = 0;
  private ratioX: number = -1;
  private ratioY: number = -1;
  private layoutTimer: number = -1;
  private resizePending: boolean = false;
  private layoutRevision: number = 0;

  private clampPosition(): void {
    const dx: number = Math.max(0, this.screenWidth - PET_SIZE);
    const dy: number = Math.max(0, this.screenHeight - PET_SIZE - this.band);
    this.x = Math.max(0, Math.min(Math.round(this.x), dx));
    this.y = Math.max(this.band, Math.min(Math.round(this.y), this.band + dy));
  }

  // Only user movement changes the anchor. Repeated rotations must not accumulate rounding errors.
  private rememberPosition(): void {
    const dx: number = this.screenWidth - PET_SIZE;
    const dy: number = this.screenHeight - PET_SIZE - this.band;
    if (dx > 0) this.ratioX = this.x / dx;
    if (dy > 0) this.ratioY = (this.y - this.band) / dy;
  }

  private updateGeometry(): boolean {
    const info = display.getDefaultDisplaySync();
    if (info.width <= 0 || info.height <= 0) return false;
    if (this.running && info.width === this.screenWidth && info.height === this.screenHeight) return false;
    this.cancelTouch();
    this.screenWidth = info.width;
    this.screenHeight = info.height;
    this.width = Math.min(CANVAS_WIDTH, info.width);
    this.band = Math.min(BUBBLE_BAND, Math.max(0, info.height - PET_SIZE));
    this.offset = -1;
    if (this.ratioX >= 0) this.x = this.ratioX * (info.width - PET_SIZE);
    if (this.ratioY >= 0) this.y = this.band + this.ratioY * (info.height - PET_SIZE - this.band);
    this.clampPosition();
    if (this.ratioX < 0 || this.ratioY < 0) this.rememberPosition();
    return true;
  }

  private onDisplayChange: (id: number) => void = (_id: number): void => {
    if (!this.running) return;
    if (this.layoutTimer !== -1) clearTimeout(this.layoutTimer);
    this.layoutTimer = setTimeout(() => {
      this.layoutTimer = -1;
      try {
        const width: number = this.width;
        const band: number = this.band;
        if (!this.running || !this.updateGeometry()) return;
        if (width !== this.width || band !== this.band) this.resizePending = true;
        this.layoutRevision++;
        this.movePair();
        this.scheduleSave();
      } catch (error) {
        console.warn(`[panel] pet display update failed: ${(error as BusinessError).code}`);
      }
    }, 100);
  };

  /** Slide only the canvas inward at either edge. The pet stays under the finger. */
  private canvasLeft(): number {
    const left: number = Math.max(0, Math.min(this.x - Math.floor((this.width - PET_SIZE) / 2),
      this.screenWidth - this.width));
    const offset: number = this.x - left;
    if (offset !== this.offset) {
      this.offset = offset;
      AppStorage.setOrCreate<number>('petStagePercent', 100 * (offset + PET_SIZE / 2) / this.width);
    }
    return left;
  }

  /** Saved "pet was on" flag so a relaunch can restore the pet (docs/dsh-pet-adaptation.md M4). */
  static async wasEnabled(context: common.UIAbilityContext): Promise<boolean> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(context, { name: PET_STORE });
      return (await store.get('enabled', false)) === true;
    } catch {
      return false;
    }
  }

  private async loadSavedPosition(): Promise<void> {
    try {
      const store: preferences.Preferences = await preferences.getPreferences(this.context, { name: PET_STORE });
      const x: number = await store.get('x', this.x) as number;
      const y: number = await store.get('y', this.y) as number;
      const geom: number = await store.get('geom', 1) as number;
      if (Number.isFinite(x) && Number.isFinite(y) && x >= 0 && y >= 0) {
        this.x = x;
        const oldBand: number = geom === 3 ? 166 : (geom === 2 ? 72 : 0);
        this.y = y + oldBand;
      }
      const rx: number = await store.get('ratioX', -1) as number;
      const ry: number = await store.get('ratioY', -1) as number;
      this.ratioX = rx >= 0 && rx <= 1 ? rx : -1;
      this.ratioY = ry >= 0 && ry <= 1 ? ry : -1;
    } catch {
      // keep defaults
    }
  }

  private async saveState(enabled: boolean): Promise<void> {
    const store: preferences.Preferences | null = await this.ensurePrefs();
    if (store === null) {
      return;
    }
    try {
      await store.put('x', Math.round(this.x));
      await store.put('y', Math.round(this.y));
      await store.put('ratioX', this.ratioX);
      await store.put('ratioY', this.ratioY);
      await store.put('geom', GEOM_VERSION);
      await store.put('enabled', enabled);
      await store.flush();
      this.saveTimer = -1;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      console.warn(`[panel] pet prefs write failed: ${err.code}`);
    }
  }

  async show(overlayUrl: string = ''): Promise<boolean> {
    if (this.inline) {
      this.setOverlay(overlayUrl);
      this.running = true;
      await this.saveState(true);
      return true;
    }
    if (!FloatPetPresenter.isSupported() || !(await FloatPetPresenter.hasPermission(this.context))) {
      return false;
    }
    if (this.running) {
      this.setOverlay(overlayUrl);
      return true;
    }
    try {
      await this.loadSavedPosition();
      if (!this.updateGeometry()) return false;
      const left: number = this.canvasLeft();
      this.setOverlay(overlayUrl);
      const canvas = await window.createWindow({ name: 'dshpet-float',
        windowType: window.WindowType.TYPE_FLOAT, ctx: this.context } as window.Configuration);
      this.controller = canvas;
      await canvas.setUIContent('dsh/pages/PetOverlayLive');
      await canvas.resize(this.width, PET_SIZE + this.band);
      await canvas.moveWindowTo(left, this.y - this.band);
      await canvas.setWindowFocusable(false);
      // A component hitTest setting alone cannot route input to a different app.
      await canvas.setWindowTouchable(false);
      await canvas.showWindow();
      canvas.setWindowBackgroundColor('#00000000');
      canvas.setWindowDecorVisible(false);

      const target = await window.createWindow({ name: 'dshpet-body',
        windowType: window.WindowType.TYPE_FLOAT, ctx: this.context } as window.Configuration);
      this.target = target;
      await target.setUIContent('dsh/pages/PetBodyTouch');
      await target.resize(PET_SIZE - 2 * HIT_LEFT, PET_SIZE - HIT_TOP - 12);
      await target.moveWindowTo(this.x + HIT_LEFT, this.y + HIT_TOP);
      await target.setWindowFocusable(false);
      await target.showWindow();
      target.setWindowBackgroundColor('#00000000');
      target.setWindowDecorVisible(false);
      this.running = true;
      display.on('change', this.onDisplayChange);
      // Cover rotation during asynchronous creation of the two windows.
      this.onDisplayChange(0);
      await this.saveState(true);
      return true;
    } catch (error) {
      console.error(`[panel] pet window setup failed: ${(error as BusinessError).code}`);
      await this.hide();
      return false;
    }
  }

  dispose(): void {
    if (FloatPetPresenter.shared === this) FloatPetPresenter.shared = null;
    this.hide(true);
  }

  async hide(preservePreference: boolean = false): Promise<void> {
    if (this.running && !this.inline) {
      try {
        display.off('change', this.onDisplayChange);
      } catch (error) {
        console.warn(`[panel] pet display unsubscribe failed: ${(error as BusinessError).code}`);
      }
    }
    this.running = false;
    if (this.layoutTimer !== -1) clearTimeout(this.layoutTimer);
    this.layoutTimer = -1;
    this.resizePending = false;
    this.cancelTouch();
    if (this.hintTimer !== -1) clearTimeout(this.hintTimer);
    this.hintTimer = -1;
    AppStorage.setOrCreate<string>('petTapHint', '');
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
    const windows: Array<window.Window | null> = [this.target, this.controller];
    this.target = null;
    this.controller = null;
    this.offset = -1;
    for (const win of windows) {
      if (win !== null) {
        try {
          await win.destroyWindow();
        } catch (error) {
          console.warn(`[panel] pet window destroy failed: ${(error as BusinessError).code}`);
        }
      }
    }
    if (!preservePreference) await this.saveState(false);
  }

  beginDragDisplay(x: number, y: number): void {
    if (!this.running) return;
    this.pressed = true;
    this.dragging = false;
    this.displayDownAt = Date.now();
    this.lastTouchX = x;
    this.lastTouchY = y;
    this.displayDownX = x;
    this.displayDownY = y;
    this.originX = this.x;
    this.originY = this.y;
  }

  dragToDisplay(x: number, y: number): void {
    if (!this.pressed) return;
    this.lastTouchX = x;
    this.lastTouchY = y;
    const dx: number = x - this.displayDownX;
    const dy: number = y - this.displayDownY;
    if (!this.dragging && dx * dx + dy * dy < 100) return;
    this.dragging = true;
    this.lastTapAt = 0;
    this.x = this.originX + vp2px(dx);
    this.y = this.originY + vp2px(dy);
    this.clampPosition();
    this.rememberPosition();
    this.movePair();
  }

  cancelTouch(): void {
    this.lastTapAt = 0;
    this.pressed = false;
    this.dragging = false;
  }

  showHint(text: string, ms: number = 1500): void {
    if (this.hintTimer !== -1) clearTimeout(this.hintTimer);
    AppStorage.setOrCreate<string>('petTapHint', text);
    this.hintTimer = setTimeout(() => {
      this.hintTimer = -1;
      AppStorage.setOrCreate<string>('petTapHint', '');
    }, ms);
  }

  // Some Up events have no remaining touch points. Use the last screen position.
  endDragDisplay(x: number = this.lastTouchX, y: number = this.lastTouchY): void {
    if (!this.pressed) return;
    this.dragToDisplay(x, y);
    this.pressed = false;
    if (this.dragging) {
      this.dragging = false;
      this.scheduleSave();
      return;
    }
    const now: number = Date.now();
    if (now - this.displayDownAt > 350) {
      this.cancelTouch();
      return;
    }
    const dx: number = x - this.lastTapX;
    const dy: number = y - this.lastTapY;
    if (this.lastTapAt > 0 && this.displayDownAt - this.lastTapAt <= 420 && dx * dx + dy * dy <= 784) {
      this.lastTapAt = 0;
      this.showHint('正在打开网页…');
      console.info('[panel] pet double tap recognized');
      if (this.tapHandler !== null) this.tapHandler();
      return;
    }
    this.lastTapAt = now;
    this.lastTapX = x;
    this.lastTapY = y;
  }

  private asyncMoveWorks: boolean = true;
  private async place(win: window.Window, x: number, y: number): Promise<void> {
    if (this.asyncMoveWorks) {
      try {
        await win.moveWindowToAsync(x, y);
        return;
      } catch {
        this.asyncMoveWorks = false;
      }
    }
    await win.moveWindowTo(x, y);
  }

  /** Coalesce motion but drain the last position even after the finger lifts. */
  private async movePair(): Promise<void> {
    if (this.moving) return;
    this.moving = true;
    try {
      while (this.running && this.controller !== null && this.target !== null) {
        const revision: number = this.layoutRevision;
        if (this.resizePending) {
          this.resizePending = false;
          await this.controller.resize(this.width, PET_SIZE + this.band);
          if (revision !== this.layoutRevision || !this.running) continue;
        }
        const x: number = this.x;
        const y: number = this.y;
        await Promise.all([this.place(this.controller, this.canvasLeft(), y - this.band),
          this.place(this.target, x + HIT_LEFT, y + HIT_TOP)]);
        if (revision === this.layoutRevision && x === this.x && y === this.y) break;
      }
    } catch (error) {
      console.warn(`[panel] pet pair move failed: ${(error as BusinessError).code}`);
    } finally {
      this.moving = false;
    }
  }
}
