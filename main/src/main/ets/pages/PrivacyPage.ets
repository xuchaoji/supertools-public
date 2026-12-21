import web_webview from '@ohos.web.webview';
import { CommonViewModel } from '../viewmodel/CommonViewModel';
import { HMRouter, HMRouterMgr } from '@hadss/hmrouter';
import { PageNames } from '../constant/PageNames';
import { PreferencesUtil } from '@pura/harmony-utils';
import { SpKeys } from '../constant/SpKeys';
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { SafeArea } from '../utils/SafeArea';
import { GlassButton } from '../components/GlassButton';
import { SettingsPage } from '../components/SettingsLink';

const TAG: string = 'PrivacyPage';

@HMRouter({pageUrl: PageNames.PRIVACY_PAGE})
@ComponentV2
export struct PrivacyPage {
  private webController: web_webview.WebviewController = new web_webview.WebviewController();

  @Local viewModel: CommonViewModel = CommonViewModel.getInstance();
  // 状态管理
  @Local isLoading: boolean = true;
  @Local safeBottom: string = '0px';
  @Local readOnlyMode: boolean = false;

  aboutToAppear() {
    this.safeBottom = SafeArea.bottom();
    this.readOnlyMode = PreferencesUtil.getBooleanSync(SpKeys.PRIVACY_AGREE, false);
  }

  // 保存用户选择
  private saveUserAgreement(agreed: boolean) {
    try {
      PreferencesUtil.put(SpKeys.PRIVACY_AGREE, agreed)
    } catch (err) {
      console.error('保存用户选择失败:', JSON.stringify(err));
    }
  }

  build() {
    if (this.readOnlyMode) {
      SettingsPage({ title: '隐私声明', bottom: this.safeBottom }) {
        this.policyBody()
      }
    } else {
      this.firstLaunch()
    }
  }

  @Builder
  firstLaunch() {
    Column() {
      Row() {
        Text('隐私政策')
          .fontSize(20)
          .fontColor(Color.White)
          .fontWeight(FontWeight.Bold)
      }
      .width('100%')
      .height(60)
      .padding(10)
      .backgroundColor('#007DFF')
      .justifyContent(FlexAlign.Center)
      this.policyBody()
      this.agreementActions()
    }
    .width('100%').height('100%').backgroundColor(Color.White)
    .padding({ bottom: this.safeBottom })
  }

  @Builder
  policyBody() {
      // WebView内容区域
      Stack() {
        Web({
          src: $rawfile('supertools-privacy.html'),
          controller: this.webController
        })
          .blockNetwork(true)
          .javaScriptAccess(false)
          .onProgressChange((event) => {
            CommonViewModel.getInstance().privacyLoadingProgress = event.newProgress;
          })
          .onPageEnd((event) => {
            this.isLoading = false;
          })
          .onLoadIntercept((event) => {
            console.log(TAG, 'url:' + event.data.getRequestUrl());
            console.log(TAG, 'isMainFrame:' + event.data.isMainFrame());
            console.log(TAG, 'isRedirect:' + event.data.isRedirect());
            console.log(TAG, 'isRequestGesture:' + event.data.isRequestGesture());
            if (event.data.getRequestUrl().startsWith('mailto:')) {
              console.log(TAG, `main to, skip loading`)
              this.handleMailto(event.data.getRequestUrl())
              return true;
            }
            return false;
          })
          .onErrorReceive((event) => {
            this.isLoading = false;
            console.error('WebView加载错误:', event);
          })
          .width('100%')
          .height('100%')

        // 加载指示器
        if (this.isLoading) {
          Progress({
            value: this.viewModel.privacyLoadingProgress,
            style: ProgressStyle.Ring
          })
            .width(60)
            .height(60)
            .color(Color.Blue)
            .position({ x: '50%', y: '50%' })
            .align(Alignment.Center)
        }
      }
      .width(this.readOnlyMode ? '92%' : '100%')
      .borderRadius(this.readOnlyMode ? 18 : 0).clip(true)
      .backgroundColor(Color.White).margin({ bottom: 12 })
      .layoutWeight(1) // 占据剩余空间
  }

  @Builder
  agreementActions() {
      Row() {
        GlassButton({
          label: '拒绝',
          fillWidth: true,
          bgColor: '#F0F0F0',
          textColor: '#333333',
          strokeWidth: 0,
          blurRadius: 0,
          btnHeight: 50,
          radius: 25,
          fontSize: 16,
          onAction: () => {
            this.saveUserAgreement(false);
            // 关闭当前页面（退出应用）
            HMRouterMgr.pop()
          }
        })
          .width('40%')

        GlassButton({
          label: '同意',
          fillWidth: true,
          bgColor: '#007DFF',
          textColor: Color.White,
          strokeWidth: 0,
          blurRadius: 0,
          btnHeight: 50,
          radius: 25,
          fontSize: 16,
          fontWeight: FontWeight.Medium,
          onAction: () => {
            this.saveUserAgreement(true);
            // 跳转到主页面
            HMRouterMgr.replace({
              pageUrl: PageNames.HOME_PAGE
            })
          }
        })
          .width('40%')
          .margin({ left: 20 })
      }
      .width('100%')
      .padding(20)
      .justifyContent(FlexAlign.Center)
  }

  private handleMailto(url: string) {
    const context = getContext(this) as common.UIAbilityContext;
    try {
      context.startAbility({
        action: 'ohos.want.action.sendToData', // 鸿蒙邮件协议专属 Action
        uri: url // 示例：mailto:admin@xuchaoji.com?subject=咨询
      });
    } catch (error) {
      console.error("拉起邮件应用失败", error);
      promptAction.showToast({ message: "未找到邮件应用，请安装后重试" });
    }
  }
}
