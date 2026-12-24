import { mediaquery } from '@kit.ArkUI';
import { ImmersiveStyles } from '../utils/ImmersiveStyles';
import { GlassButton } from './GlassButton';

// 仅约定管理页按钮尺寸与强调语义，材质和主题由全局 GlassButton 处理。
@ComponentV2
export struct CpaAction {
  @Param label: string = '';
  @Param primary: boolean = false;
  @Param selected: boolean = false;
  @Param active: boolean = true;
  @Param wide: boolean = false;
  @Param fontSize: number = 14;
  @Param tall: number = 36;
  @Param inset: number = 12;
  @Event onAction: () => void = () => {};

  build() {
    GlassButton({
      label: this.label, fontSize: this.fontSize, btnHeight: this.tall,
      padX: this.wide ? 0 : this.inset, fillWidth: this.wide, isEnabled: this.active,
      bgColor: this.primary || this.selected ? $r('sys.color.comp_background_emphasize') : '',
      textColor: this.primary || this.selected ? $r('sys.color.font_on_primary') : $r('sys.color.font_primary'),
      strokeWidth: this.primary || this.selected ? 0 : -1,
      fontWeight: FontWeight.Medium, onAction: () => this.onAction()
    })
  }
}

@ComponentV2
export struct CpaSearch {
  @Param hint: string = '';
  @Param value: string = '';
  @Param active: boolean = true;
  @Event onEdit: (value: string) => void = () => {};
  @Local private isDark: boolean = false;
  private mq: mediaquery.MediaQueryListener | null = null;

  aboutToAppear(): void {
    this.mq = this.getUIContext().getMediaQuery().matchMediaSync('(dark-mode: true)');
    this.isDark = this.mq.matches;
    this.mq.on('change', (event: mediaquery.MediaQueryResult) => { this.isDark = event.matches; });
  }

  aboutToDisappear(): void {
    this.mq?.off('change');
    this.mq = null;
  }

  build() {
    Search({ placeholder: this.hint, value: this.value })
      .width('100%').height(44).enabled(this.active)
      .backgroundColor(ImmersiveStyles.inputBg()).backdropBlur(ImmersiveStyles.inputBlur())
      .borderRadius(ImmersiveStyles.inputRadius())
      .border({ width: ImmersiveStyles.cardRimWidth(), color: ImmersiveStyles.inputRim(this.isDark) })
      .onChange((value: string) => this.onEdit(value))
  }
}
