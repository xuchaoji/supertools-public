import { toolTitle } from '../model/ToolRegistry';
import { HMRouter, HMRouterMgr } from '@hadss/hmrouter';
import { SettingGroup } from '../components/SettingGroup';
import { SettingSwitchItem } from '../components/SettingSwitchItem';
import { SettingsPage } from '../components/SettingsLink';
import { PageNames } from '../constant/PageNames';
import { SafeArea } from '../utils/SafeArea';
import { ToolLaunch } from '../utils/ToolLaunch';

@HMRouter({ pageUrl: PageNames.TOOL_LAUNCH_SETTINGS })
@ComponentV2
export struct ToolLaunchSettingsPage {
  @Local ids: string[] = [];
  @Local independent: string[] = [];

  aboutToAppear(): void {
    // 只接受首页当前可见的工具，缺少参数时不回退到全部列表。
    const ids = HMRouterMgr.getCurrentParam() as string[];
    if (Array.isArray(ids)) {
      this.ids = ids.filter((id: string) => ToolLaunch.supports(id));
      this.refreshModes();
    }
  }

  private refreshModes(): void {
    this.independent = this.ids.filter((id: string) => ToolLaunch.isIndependent(id));
  }

  build() {
    SettingsPage({ title: '工具打开方式', bottom: SafeArea.bottom() }) {
      Scroll() {
        Column({ space: 12 }) {
          SettingGroup() {
            ListItem() {
              Text('开启后，工具会在多任务中单独显示。关闭后，在工具箱内打开。')
                .fontSize(14).fontColor($r('sys.color.font_primary')).width('100%').padding(16)
            }
            ForEach(this.ids, (id: string) => {
              SettingSwitchItem({
                title: toolTitle(id),
                isOn: this.independent.includes(id),
                onChange: (enabled: boolean) => {
                  if (enabled === this.independent.includes(id)) return;
                  ToolLaunch.setIndependent(id, enabled);
                  this.refreshModes();
                }
              })
            }, (id: string) => id)
            ListItem() {
              Text('点工具卡片上的「⋯」可临时选择，不会更改这里的设置。')
                .fontSize(13).fontColor($r('sys.color.font_primary')).width('100%').padding(16)
            }
          }
        }.width('100%').constraintSize({ maxWidth: 600 }).padding(16)
      }.layoutWeight(1).align(Alignment.Top).width('100%')
    }
  }
}
