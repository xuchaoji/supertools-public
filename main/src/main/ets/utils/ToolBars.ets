import { ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export function applyToolBars(win: window.Window, mode: ConfigurationConstant.ColorMode | undefined): Promise<void> {
  const ink = mode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK ? '#FFFFFF' : '#000000';
  return win.setWindowSystemBarProperties({
    statusBarColor: '#00000000', statusBarContentColor: ink,
    navigationBarColor: '#00000000', navigationBarContentColor: ink
  });
}
