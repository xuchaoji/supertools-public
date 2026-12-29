import { ScrollHeader } from '../utils/ScrollHeader';
import { HMRouter, HMRouterMgr, HMLifecycleState, IHMLifecycleOwner } from '@hadss/hmrouter';
import { NotesFeature } from 'notes_hsp';
import { PageNames } from '../constant/PageNames';
import { WallpaperHost } from '../components/WallpaperHost';
import { GlassBackButton } from '../components/GlassBackButton';
import { SafeArea } from '../utils/SafeArea';
import { LightSense } from '../utils/LightSense';

/**
 * Markdown 笔记的宿主壳。
 *
 * 这里刻意只做三件事：注册 HMRouter 路由、保留壁纸背景、把底部安全区传给 HSP。
 * 列表/编辑器/预览/存储全部在 notes_hsp 中，后续替换 Markdown SDK 不需要改宿主。
 */
@HMRouter({ pageUrl: PageNames.MARKDOWN_NOTES_PAGE })
@ComponentV2
export struct MarkdownNotesPage {
  @Param standalone: boolean = false;
  @Event onExit: () => void = () => { HMRouterMgr.pop(); };
  @Event bindTask: (back: () => boolean, hide: () => void) => void = () => {};
  @Local safeBottom: string = '0px';
  @Local scrollHeader: ScrollHeader = new ScrollHeader();
  /** 宿主全局光感档位：HSP 不能 import HAP 的 LightSense，由壳显式传入。 */
  @Local lightSense: number = LightSense.LEVEL_EXQUISITE;

  private owner: IHMLifecycleOwner | null = null;
  private editorBack: () => boolean = () => false;
  private editorHide: () => void = () => {};
  private backObserver: () => boolean = () => this.editorBack();
  private hideObserver: () => void = () => this.editorHide();

  aboutToDisappear(): void {
    this.owner?.removeObserver(HMLifecycleState.onBackPressed, this.backObserver);
    this.owner?.removeObserver(HMLifecycleState.onHidden, this.hideObserver);
    this.owner = null;
  }

  aboutToAppear(): void {
    if (this.standalone) {
      this.bindTask(this.backObserver, this.hideObserver);
    } else {
      this.owner = HMRouterMgr.getCurrentLifecycleOwner(this);
    }
    this.owner?.addObserver(HMLifecycleState.onBackPressed, this.backObserver);
    this.owner?.addObserver(HMLifecycleState.onHidden, this.hideObserver);
    this.safeBottom = SafeArea.bottom();
    this.lightSense = LightSense.getLevel();
  }

  @Builder
  private notesBackSurface() {
    GlassBackButton({ diameter: 44 })
  }

  build() {
    WallpaperHost() {
      NotesFeature({
        backSurface: this.notesBackSurface,
        safeBottom: this.safeBottom,
        bindNavigation: (back: () => boolean, hide: () => void): void => {
          this.editorBack = back;
          this.editorHide = hide;
        },
        lightSense: this.lightSense,
        headerHidden: this.scrollHeader.hidden,
        onListScroll: (dy: number, state: ScrollState, position: number) => {
          this.scrollHeader.update(this.getUIContext(), dy, state, position);
        },
        onBack: (): void => {
          this.onExit();
        }
      })
    }
  }
}
