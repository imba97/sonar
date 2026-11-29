import { AuthPhase } from '../../auth/AuthSession';
import { SavedAuth } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { ServerReachability } from '../../network/routing/EndpointTypes';
import { ServerSettingsViewModel } from '../../viewmodel/ServerSettingsViewModel';
import { AppButton } from '../buttons/AppButton';
import { ServerAddressFields } from '../forms/ServerAddressFields';
import { CardContainer } from '../layout/CardContainer';
import { ServerConfigScanButton } from './ServerConfigScanButton';
import { ServerConfigShareButton } from './ServerConfigShareButton';

@Component
export struct ServerSettingsContent {
  @Consume('appPathStack') private appPathStack: NavPathStack;
  @StorageProp('authPhase') @Watch('onAuthChanged') private authPhase: AuthPhase = 'booting';
  @StorageProp('loggedInServer') private endpoint: string = '';
  @StorageProp('serverReachability') private reachability: ServerReachability = 'probing';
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
    if (this.reachability === 'probing') {
      return '正在检测服务器地址…';
    }
    return this.reachability === 'reachable' ? '已连接' : '服务器暂时不可达';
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
        if (this.authPhase === 'authenticated' && this.networkType !== 'none' && this.reachability === 'reachable') {
          Text(`当前地址 ${this.endpoint}`)
            .fontSize(14)
            .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
            .wordBreak(WordBreak.BREAK_ALL)
        }
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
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
            buttonSize: 'tool',
            isEnabled: !this.vm.signingOut,
            onPressed: (): void => this.vm.beginEditing()
          })
          ServerConfigShareButton({ isEnabled: !this.vm.signingOut })
        }
      }
      .width('100%')

      ServerAddressFields({
        addresses: this.vm.serverUrls,
        editing: this.vm.editing,
        isEnabled: !this.vm.saving && !this.vm.signingOut,
        onAddressesChange: (urls: string[]): void => {
          if (!this.vm.editing) {
            this.vm.beginEditing();
          }
          this.vm.serverUrls = urls;
        }
      })

      if (this.vm.editing) {
        Row({ space: 12 }) {
          AppButton({
            text: '取消',
            variant: 'text',
            buttonSize: 'content',
            isEnabled: !this.vm.saving,
            onPressed: (): void => this.vm.refresh()
          })
          Column() {
            AppButton({
              fullWidth: true,
              text: '保存',
              loading: this.vm.saving,
              isEnabled: this.vm.serverUrls.some((url: string): boolean => url.trim().length > 0),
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
          buttonSize: 'content',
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
