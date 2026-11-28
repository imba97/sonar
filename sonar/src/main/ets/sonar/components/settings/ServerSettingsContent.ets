import { AuthPhase } from '../../auth/AuthSession';
import { SavedAuth } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { ServerSettingsViewModel } from '../../viewmodel/ServerSettingsViewModel';
import { AppButton } from '../buttons/AppButton';
import { CardContainer } from '../layout/CardContainer';
import { ServerConfigScanButton } from './ServerConfigScanButton';
import { ServerConfigShareButton } from './ServerConfigShareButton';

@Component
export struct ServerSettingsContent {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @StorageProp('authPhase') @Watch('onAuthChanged') private authPhase: AuthPhase = 'booting';
  @StorageProp('loggedInEndpoint') private endpoint: string = 'remote';
  @StorageProp('networkType') private networkType: string = 'none';
  @State private vm: ServerSettingsViewModel = new ServerSettingsViewModel();

  aboutToAppear(): void {
    this.vm.refresh();
  }

  aboutToDisappear(): void {
    this.vm.cancelPendingSave();
  }

  private onAuthChanged(): void {
    if (!this.vm.saving && !this.vm.signingOut) {
      this.vm.refresh();
    }
  }

  private connectionStatus(): string {
    if (this.authPhase === 'booting') {
      return '正在读取配置…';
    }
    if (this.authPhase === 'anonymous') {
      return '未登录';
    }
    if (this.networkType === 'none') {
      return '已登录 · 当前无网络';
    }
    return this.endpoint === 'local' ? '已登录 · 本地线路' : '已登录 · 远程线路';
  }

  private async save(): Promise<void> {
    if (await this.vm.save()) {
      ToastUtil.show(this, '服务器配置已保存');
    }
  }

  @LocalBuilder
  private buildStatusCard() {
    CardContainer() {
      Column({ space: 6 }) {
        Text('连接状态')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
        Text(this.connectionStatus())
          .fontSize(14)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }

  @LocalBuilder
  private buildAddress(local: boolean) {
    Column({ space: 8 }) {
      Text(local ? '本地地址（可选）' : '远程地址')
        .fontSize(13)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      if (this.vm.editing) {
        TextInput({
          text: local ? this.vm.localAddress : this.vm.remoteAddress,
          placeholder: local ? 'http://192.168.1.10:4533' : 'https://example.com'
        })
          .width('100%')
          .height(46)
          .borderRadius(12)
          .backgroundColor(UiTokens.COLOR_INPUT_BG)
          .padding({ left: 12, right: 12 })
          .fontSize(16)
          .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
          .placeholderColor(UiTokens.COLOR_TEXT_TERTIARY)
          .enabled(!this.vm.saving)
          .onChange((value: string): void => {
            if (local) {
              this.vm.localAddress = value;
            } else {
              this.vm.remoteAddress = value;
            }
          })
      } else {
        Text(local ? (this.vm.localAddress || '未填写') : this.vm.remoteAddress)
          .fontSize(16)
          .fontColor(local && this.vm.localAddress.length === 0 ? UiTokens.COLOR_TEXT_TERTIARY :
            UiTokens.COLOR_TEXT_PRIMARY)
          .wordBreak(WordBreak.BREAK_ALL)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @LocalBuilder
  private buildForm() {
    Column({ space: 20 }) {
      Row({ space: 12 }) {
        Column({ space: 8 }) {
          Text('账号')
            .fontSize(13)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
          Text(this.vm.username)
            .fontSize(16)
            .fontColor(UiTokens.COLOR_TEXT_PRIMARY)
            .wordBreak(WordBreak.BREAK_ALL)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.vm.editing) {
          ServerConfigScanButton({
            isEnabled: !this.vm.saving,
            onScanned: (auth: SavedAuth): void => this.vm.applyScannedAddresses(auth)
          })
        } else {
          AppButton({
            text: '编辑',
            variant: 'text',
            compact: true,
            isEnabled: !this.vm.signingOut,
            onPressed: (): void => this.vm.beginEditing()
          })
          ServerConfigShareButton({ isEnabled: !this.vm.signingOut })
        }
      }
      .width('100%')

      this.buildAddress(false)
      this.buildAddress(true)

      if (this.vm.editing) {
        Row({ space: 12 }) {
          AppButton({
            text: '取消',
            variant: 'secondary',
            isEnabled: !this.vm.saving,
            onPressed: (): void => this.vm.refresh()
          })
          Column() {
            AppButton({
              fullWidth: true,
              text: '保存',
              loading: this.vm.saving,
              isEnabled: this.vm.remoteAddress.trim().length > 0,
              onPressed: (): void => { void this.save(); }
            })
          }
          .layoutWeight(1)
        }
        .width('100%')
      } else {
        Divider().color(UiTokens.COLOR_CARD_BORDER)
        AppButton({
          text: '退出登录',
          variant: 'dangerText',
          fullWidth: true,
          loading: this.vm.signingOut,
          loadingText: '正在退出…',
          onPressed: (): void => { void this.vm.signOut(); }
        })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: UiTokens.SECTION_GAP }) {
      this.buildStatusCard()
      if (this.authPhase === 'authenticated' || this.vm.saving) {
        this.buildForm()
      } else if (this.authPhase === 'anonymous') {
        AppButton({
          fullWidth: true,
          text: '登录服务器',
          onPressed: (): void => this.appPathStack.pushPathByName('LoginPage', null)
        })
      }
      if (this.vm.errorMessage.length > 0) {
        Text(this.vm.errorMessage)
          .fontSize(13)
          .fontColor(UiTokens.COLOR_ERROR)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
