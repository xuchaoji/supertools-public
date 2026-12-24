import { HMDefaultGlobalAnimator, HMNavigation, HMRouterMgr } from '@hadss/hmrouter';
import { AttributeUpdater, display } from '@kit.ArkUI';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AppUtil } from '@pura/harmony-utils';
import { PageNames } from '../constant/PageNames';
import { Readability } from '../utils/Readability';
import { ReadingBackdrop } from '../components/WallpaperHost';
import { WallpaperUtil } from '../utils/WallpaperUtil';
import { getQuickRoute } from '../widget/QuickData';
import { ToolLaunch } from '../utils/ToolLaunch';
import { GlobalContextHolder } from '../utils/GlobalContextHolder';

interface QuickEditParams {
  id: string;
  size: number;
}

@Entry
@Component
struct Index {
  @StorageLink('PendingQuickAction') @Watch('scheduleQuickAction') pendingAction: string = '';
  @StorageProp('QuickHomeReady') @Watch('scheduleQuickAction') homeReady: boolean = false;
  private quickTimer: number = -1;

  onPageShow(): void {
    this.scheduleQuickAction();
  }

  aboutToDisappear(): void {
    clearTimeout(this.quickTimer);
  }

  private scheduleQuickAction(): void {
    if (!this.pendingAction || !this.homeReady || this.quickTimer !== -1) return;
    // 等 HomePage 初次构建完成，也避免在 @Watch 回调中同步改写被观察的键。
    this.quickTimer = setTimeout(() => {
      this.quickTimer = -1;
      this.consumeQuickAction();
    }, 0);
  }

  private consumeQuickAction(): void {
    if (!this.pendingAction || !this.homeReady) return;
    const router = this.getUIContext().getRouter();
    if (Number(router.getLength()) > 1) {
      // 系统 router 演示页覆盖 Index 时，先出栈，再由 onPageShow 处理。
      router.back({ url: 'pages/Index' });
      return;
    }
    const paths = HMRouterMgr.getPathStack('MainNavigation')?.getAllPathName();
    if (!paths || !paths.includes(PageNames.HOME_PAGE)) return;
    const parts = this.pendingAction.split(':');
    this.pendingAction = '';
    const pageUrl = getQuickRoute(parts[0]);
    if (!pageUrl) return;
    const tool = ToolLaunch.independentName(pageUrl);
    if (tool) {
      ToolLaunch.open(this.getUIContext(), tool, true).catch(() => {
        HMRouterMgr.push({ navigationId: 'MainNavigation', pageUrl: pageUrl });
      });
      return;
    }
    if (pageUrl === PageNames.HOME_PAGE) {
      GlobalContextHolder.getInstance().uiAbilityContext?.eventHub.emit('quickShowTools');
    }
    // 已打开的工具直接回到原实例；编辑页则始终使用本次点击的卡片参数。
    const editing = parts[0] === 'edit' || parts[0] === 'webEdit';
    if (!editing && paths.includes(pageUrl)) {
      if (paths[paths.length - 1] !== pageUrl) {
        HMRouterMgr.pop({ navigationId: 'MainNavigation', pageUrl: pageUrl });
      }
      return;
    }
    if (editing) {
      const param: QuickEditParams = { id: parts[1], size: Number(parts[2]) };
      HMRouterMgr.push({ navigationId: 'MainNavigation', pageUrl: pageUrl, param: param });
    } else {
      HMRouterMgr.push({ navigationId: 'MainNavigation', pageUrl: pageUrl });
    }
  }
  // 主页壁纸（沉浸光感背景）：通过 AppStorage 与设置页同步。
  // 壁纸解码为 PixelMap 后在根级全屏渲染，天然覆盖状态栏区域，
  // 冷启动也稳定生效（不依赖 Image 的沙箱路径解析，也不依赖安全区延伸）。
  @StorageProp('WallpaperPath') @Watch('reloadWallpaper') wallpaperPath: string = '';
  // 壁纸模糊度（0~100）：与 HomePage 设置页通过 AppStorage 同步，根级壁纸层应用相同模糊
  @StorageProp('WallpaperBlur') wallpaperBlur: number = 0;
  @State wallpaperPm: image.PixelMap | undefined = undefined;

  @StorageProp('ReadingSettings') readingSettings: boolean = false;
  modifier: MyNavModifier = new MyNavModifier();

  aboutToAppear(): void {
    Readability.level();
    // 直接用持久化路径初始化 AppStorage：
    // 注意不能用 AppStorage.get() === undefined 判断——@StorageProp 创建时
    // 已把该键注册为默认值 ''，undefined 判断永远不成立，导致壁纸路径丢失
    AppStorage.setOrCreate<string>('WallpaperPath', WallpaperUtil.getPath());
    AppStorage.setOrCreate<number>('WallpaperBlur', WallpaperUtil.getBlur());
    this.reloadWallpaper();
  }

  /** 壁纸路径变化时重新解码 PixelMap（直接读持久化路径，避免 @StorageProp 异步时序） */
  reloadWallpaper(): void {
    const path: string = WallpaperUtil.getPath();
    hilog.info(0x0000, 'IndexWallpaper', 'reloadWallpaper path=%{public}s pm=%{public}s',
      path, this.wallpaperPm ? 'set' : 'none');
    if (path === '') {
      Readability.setWallpaper(false);
      this.wallpaperPm = undefined;
      return;
    }
    let w = 1308;
    let h = 2880;
    try {
      const d = display.getDefaultDisplaySync();
      w = d.width;
      h = d.height;
    } catch (e) {
      // 使用默认尺寸
    }
    WallpaperUtil.loadPixelMap(path, w, h).then((pm: image.PixelMap | undefined) => {
      hilog.info(0x0000, 'IndexWallpaper', 'loadPixelMap done pm=%{public}s', pm ? 'set' : 'undefined');
      if (path !== WallpaperUtil.getPath()) return;
      Readability.setWallpaper(pm !== undefined);
      this.wallpaperPm = pm;
    });
  }

  build() {
    Stack() {
      // 壁纸层：全屏铺满（含状态栏区域），模糊半径与 HomePage 内容层一致
      if (this.wallpaperPm) {
        Image(this.wallpaperPm)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .blur(WallpaperUtil.blurRadius(this.wallpaperBlur))
        ReadingBackdrop({ scene: this.readingSettings ? 'settings' : 'home' })
      }

      // 内容层：从状态栏下方开始；有壁纸时透明让壁纸透出，无壁纸时保持原灰底
      Column() {
        // 使用HMNavigation容器
        HMNavigation({
          navigationId: 'MainNavigation', homePageUrl: PageNames.GUIDE_PAGE,
          options: {
            standardAnimator: HMDefaultGlobalAnimator.STANDARD_ANIMATOR,
            dialogAnimator: HMDefaultGlobalAnimator.DIALOG_ANIMATOR,
            modifier: this.modifier
          }
        })
      }
      .height('100%')
      .width('100%')
      .padding({
        top: `${AppUtil.getStatusBarHeight()}px`
      })
      .backgroundColor(this.wallpaperPm ? Color.Transparent : $r('sys.color.comp_background_gray'))
    }
    .width('100%')
    .height('100%')
  }
}

class MyNavModifier extends AttributeUpdater<NavigationAttribute> {
  initializeModifier(instance: NavigationAttribute): void {
    instance.hideNavBar(true);
    // 导航容器透明，避免 NavDestination 的白底遮挡 Index 根级的沉浸光感壁纸
    instance.backgroundColor(Color.Transparent);
  }
}
