import { SavedAuth } from '../auth/AuthStore';
import { LoginViewModel } from '../viewmodel/LoginViewModel';
import { AppTextInput } from '../components/forms/AppTextInput';
import { AppTextArea } from '../components/forms/AppTextArea';
import { LoginModeSegment } from '../components/forms/LoginModeSegment';
import { ServerAddressFields } from '../components/forms/ServerAddressFields';
import { AppButton } from '../components/buttons/AppButton';
import { CardContainer } from '../components/layout/CardContainer';
import { SonarPageLayout } from '../components/layout/SonarPageLayout';
import { ServerConfigScanButton } from '../components/settings/ServerConfigScanButton';
import { ImmersiveMaterialHelper } from '../ui/material/ImmersiveMaterialHelper';
import {
  SonarPageLayoutOptions,
  SonarPageRole,
  SonarScrollMode
} from '../ui/layout/SonarPageLayoutOptions';
import { UiTokens } from '../ui/tokens/UiTokens';

/** 两个 Tab 共用槽位，两种登录方式共用密码保存选项。 */
const LOGIN_FORM_BODY_MIN_HEIGHT: number = 336;

@Component
export struct LoginPage {
  @Consume('appPathStack') appPathStack: NavPathStack;
  @State vm: LoginViewModel = new LoginViewModel();
  @State loginTabIndex: number = 0;

  private layoutOptions(): SonarPageLayoutOptions {
    return {
      role: SonarPageRole.STANDALONE,
      contentVariant: 'login',
      scrollMode: SonarScrollMode.SCROLL
    };
  }

  aboutToAppear(): void {
    ImmersiveMaterialHelper.probeAndCache();
    void this.vm.restoreRememberedInputs();
  }

  aboutToDisappear(): void {
    this.vm.cancelAttempt();
  }

  private selectLoginTab(index: number): void {
    if (this.loginTabIndex === index || this.vm.phase === 'saving') {
      return;
    }
    this.vm.cancelAttempt();
    this.loginTabIndex = index;
    this.vm.errorMessage = '';
  }

  private finishLogin(): void {
    AppStorage.setOrCreate<number>('rootTabIndex', 1);
    this.appPathStack.clear();
  }

  private handleBack(): boolean {
    if (this.vm.phase === 'saving') {
      return true;
    }
    this.vm.cancelAttempt();
    return false;
  }

  @LocalBuilder
  serverTabContent() {
    ServerAddressFields({
      addresses: this.vm.serverUrls,
      isEnabled: !this.vm.isLoading,
      onAddressesChange: (urls: string[]): void => { this.vm.serverUrls = urls; }
    })
      .margin({ bottom: 10 })

    AppTextInput({
      text: this.vm.username,
      isEnabled: !this.vm.isLoading,
      label: '用户名',
      placeholder: '输入服务器用户名',
      onValueChange: (v: string) => {
        this.vm.username = v;
      }
    })
      .margin({ bottom: 10 })

    AppTextInput({
      text: this.vm.password,
      isEnabled: !this.vm.isLoading,
      label: '密码',
      placeholder: this.vm.hasScannedLogin ? '已读取二维码，可直接登录' : '输入服务器密码',
      isPassword: true,
      onValueChange: (v: string) => {
        this.vm.password = v;
      }
    })
      .margin({ bottom: 10 })

    if (!this.vm.hasScannedLogin) {
      this.buildRememberPassword()
    }

    AppButton({
      fullWidth: true,
      text: '登录',
      loading: this.vm.isLoading,
      isEnabled: !this.vm.isLoading,
      onPressed: () => {
        void this.vm.submit(() => this.finishLogin());
      }
    })
  }

  @LocalBuilder
  importTabContent() {
    Text('粘贴导出的 Base64 配置')
      .fontSize(13)
      .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      .alignSelf(ItemAlign.Start)
      .margin({ bottom: 10 })

    AppTextArea({
      text: this.vm.importBase64,
      isEnabled: !this.vm.isLoading,
      placeholder: 'Base64 配置内容',
      areaHeight: 120,
      onValueChange: (v: string) => {
        this.vm.updateImportDraft(v, this.vm.importPassword);
      }
    })
      .margin({ bottom: 10 })

    AppTextInput({
      text: this.vm.importPassword,
      isEnabled: !this.vm.isLoading,
      label: '配置密码',
      placeholder: '输入配置密码',
      isPassword: true,
      onValueChange: (v: string) => {
        this.vm.updateImportDraft(this.vm.importBase64, v);
      }
    })
      .margin({ bottom: 10 })

    this.buildRememberPassword()

    AppButton({
      fullWidth: true,
      text: '导入并登录',
      loading: this.vm.isLoading,
      isEnabled: this.vm.importBase64.trim().length > 0 && this.vm.importPassword.trim().length > 0 &&
        !this.vm.isLoading,
      onPressed: () => {
        void this.vm.importAndLogin(() => this.finishLogin());
      }
    })
  }

  @LocalBuilder
  buildRememberPassword() {
    Row({ space: 8 }) {
      Checkbox()
        .select(this.vm.rememberPassword)
        .enabled(!this.vm.isLoading)
        .accessibilityText('保存密码用于导出')
        .onChange((selected: boolean): void => { this.vm.rememberPassword = selected; })
      Text('保存密码用于导出')
        .fontSize(14)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        .enabled(!this.vm.isLoading)
        .onClick((): void => { this.vm.rememberPassword = !this.vm.rememberPassword; })
    }
    .height(32)
    .margin({ bottom: 12 })
  }

  @LocalBuilder
  buildLoginFormCard() {
    Row({ space: 8 }) {
      Column() {
        LoginModeSegment({
          selectedIndex: this.loginTabIndex,
          isEnabled: this.vm.phase !== 'saving',
          onSelect: (index: number) => {
            this.selectLoginTab(index);
          }
        })
      }
      .layoutWeight(1)

      ServerConfigScanButton({
        isEnabled: !this.vm.isLoading,
        onScanned: (auth: SavedAuth): void => {
          if (this.vm.applyScannedConfig(auth)) {
            this.selectLoginTab(0);
          }
        }
      })
    }
    .width('100%')
    .margin({ bottom: 16 })

    Column() {
      if (this.loginTabIndex === 0) {
        this.serverTabContent()
      } else {
        this.importTabContent()
      }
      this.buildLoginFeedback()
    }
    .width('100%')
    .constraintSize({ minHeight: LOGIN_FORM_BODY_MIN_HEIGHT })
    .alignItems(HorizontalAlign.Start)
    .justifyContent(FlexAlign.Start)
  }

  @LocalBuilder
  buildLoginFeedback() {
    if (this.vm.phase === 'validating') {
      AppButton({
        variant: 'text',
        buttonSize: 'tool',
        text: this.loginTabIndex === 0 ? '取消登录' : '取消导入',
        onPressed: () => this.vm.cancelAttempt()
      })
        .margin({ top: 14 })
    } else if (this.vm.errorMessage.length > 0) {
      Text(this.vm.errorMessage)
        .fontSize(13)
        .fontColor(UiTokens.COLOR_ERROR)
        .margin({ top: 14 })
        .alignSelf(ItemAlign.Start)
    }

    if (this.loginTabIndex === 1 && this.vm.canEditImportedInputs) {
      AppButton({
        variant: 'text',
        buttonSize: 'tool',
        text: '编辑导入的服务器',
        onPressed: (): void => {
          if (this.vm.applyImportedInputs()) {
            this.selectLoginTab(0);
          }
        }
      })
        .margin({ top: 10 })
    }
  }

  @LocalBuilder
  buildLoginBody() {
    Column() {
      Blank().height(48)
      Column() {
        Text('Sonar')
          .fontSize(48)
          .fontWeight(FontWeight.Bold)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .letterSpacing(2)
        Text('连接你的音乐服务器')
          .fontSize(14)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          .margin({ top: 8 })
      }
      .margin({ bottom: 24 })
      .alignItems(HorizontalAlign.Center)

      CardContainer() {
        this.buildLoginFormCard()
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }

  build() {
    NavDestination() {
      SonarPageLayout({
        options: this.layoutOptions(),
        content: this.buildLoginBody
      })
    }
    .hideTitleBar(true)
    .onBackPressed((): boolean => this.handleBack())
  }
}
