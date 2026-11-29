import { pasteboard } from '@kit.BasicServicesKit';
import { AuthPhase } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { AppTextArea } from '../components/forms/AppTextArea';
import { AppTextInput } from '../components/forms/AppTextInput';
import { AppButton } from '../components/buttons/AppButton';
import { LoadingState } from '../components/feedback/LoadingState';
import { CardContainer } from '../components/layout/CardContainer';
import { ToastUtil } from '../common/ToastUtil';
import { AuthContext } from '../network/auth/AuthContext';
import { sameServerAddresses } from '../network/api/ServerAddresses';
import { ConfigCodecError, SonarConfigCodec } from '../settings/SonarConfigCodec';
import { UiTokens } from '../ui/tokens/UiTokens';

@Component
export struct ExportConfigPage {
  @StorageProp('authPhase') @Watch('onOwnerChanged') private authPhase: AuthPhase = 'booting';
  @State private exportPassword: string = '';
  @State private serverPassword: string = '';
  @State private hasSavedPassword: boolean = false;
  @State private exportedBase64: string = '';
  @State private isGenerating: boolean = false;
  @State private errorMessage: string = '';
  private generation: number = 0;
  private resultOwner: SavedAuth | null = null;
  private isCopying: boolean = false;
  private visible: boolean = false;
  private passwordLookup: number = 0;

  aboutToAppear(): void {
    this.visible = true;
    this.onOwnerChanged();
  }

  aboutToDisappear(): void {
    this.visible = false;
    this.onOwnerChanged();
  }

  private onOwnerChanged(): void {
    const lookup: number = ++this.passwordLookup;
    this.exportPassword = '';
    this.serverPassword = '';
    this.hasSavedPassword = false;
    this.invalidateOutput();
    const owner: SavedAuth | null = this.currentOwner();
    if (this.visible && owner !== null) {
      void this.loadPasswordStatus(owner, lookup);
    }
  }

  private async loadPasswordStatus(owner: SavedAuth, lookup: number): Promise<void> {
    const info = await AuthStore.getInstance().getRememberedLoginInfo();
    if (lookup === this.passwordLookup && owner === this.currentOwner()) {
      this.hasSavedPassword = sameServerAddresses(info.serverUrls, owner.serverUrls) &&
        info.username === owner.username && info.password.length > 0;
    }
  }

  private invalidateOutput(): void {
    this.generation++;
    this.resultOwner = null;
    this.exportedBase64 = '';
    this.errorMessage = '';
    this.isGenerating = false;
  }

  private updatePassword(value: string): void {
    if (value !== this.exportPassword) {
      this.exportPassword = value;
      this.invalidateOutput();
    }
  }

  private currentOwner(): SavedAuth | null {
    return this.authPhase === 'authenticated' ? AuthStore.getInstance().getCredentials() : null;
  }

  private isCurrent(owner: SavedAuth, generation: number): boolean {
    return generation === this.generation && owner === this.currentOwner();
  }

  private async generateConfig(): Promise<void> {
    const owner: SavedAuth | null = this.currentOwner();
    const password: string = this.exportPassword;
    const enteredServerPassword: string = this.serverPassword;
    if (owner === null || this.isGenerating || !this.canGenerate()) {
      return;
    }
    this.invalidateOutput();
    const generation: number = this.generation;
    this.isGenerating = true;
    try {
      const info = await AuthStore.getInstance().getRememberedLoginInfo();
      if (!this.isCurrent(owner, generation)) {
        return;
      }
      if (!sameServerAddresses(info.serverUrls, owner.serverUrls) || info.username !== owner.username) {
        throw new ConfigCodecError('无法读取当前账号的登录配置，请重新登录');
      }
      info.password = enteredServerPassword.length > 0 ? enteredServerPassword : info.password;
      if (info.password.length === 0 || await AuthContext.tokenForPassword(info.password, owner.salt) !== owner.token) {
        throw new ConfigCodecError('服务器密码与当前登录不匹配');
      }
      if (!this.isCurrent(owner, generation)) {
        return;
      }
      const config: string = await SonarConfigCodec.exportConfig(info, password);
      if (this.isCurrent(owner, generation)) {
        this.resultOwner = owner;
        this.exportedBase64 = config;
      }
    } catch (err) {
      if (this.isCurrent(owner, generation)) {
        this.errorMessage = err instanceof ConfigCodecError ? err.message : '导出失败，请重试';
      }
    } finally {
      if (generation === this.generation) {
        this.isGenerating = false;
      }
    }
  }

  private canGenerate(): boolean {
    return this.exportPassword.trim().length > 0 && (this.hasSavedPassword || this.serverPassword.length > 0);
  }

  private async copyToClipboard(): Promise<void> {
    const owner: SavedAuth | null = this.resultOwner;
    const generation: number = this.generation;
    const config: string = this.exportedBase64;
    if (this.isCopying || config.length === 0 || owner === null || !this.isCurrent(owner, generation)) {
      return;
    }
    this.isCopying = true;
    try {
      const pasteData = pasteboard.createPlainTextData(config);
      await pasteboard.getSystemPasteboard().setData(pasteData);
      if (this.isCurrent(owner, generation)) {
        ToastUtil.show(this, '已复制到剪贴板，请妥善保管');
      }
    } catch (_err) {
      if (this.isCurrent(owner, generation)) {
        ToastUtil.show(this, '复制失败');
      }
    } finally {
      this.isCopying = false;
    }
  }

  @LocalBuilder
  buildExportForm() {
    Column({ space: 10 }) {
      Text('用配置密码加密登录信息，可在登录页的「导入配置」恢复。')
        .fontSize(13)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)

      if (!this.hasSavedPassword) {
        AppTextInput({
          text: this.serverPassword,
          label: '服务器密码',
          placeholder: '输入服务器密码',
          isPassword: true,
          onValueChange: (value: string): void => {
            this.serverPassword = value;
            this.invalidateOutput();
          }
        })
      }

      AppTextInput({
        text: this.exportPassword,
        label: '配置密码',
        placeholder: '设置配置密码',
        isPassword: true,
        onValueChange: (value: string): void => this.updatePassword(value)
      })

      AppButton({
        fullWidth: true,
        text: '生成配置',
        loading: this.isGenerating,
        isEnabled: this.canGenerate(),
        onPressed: (): void => { void this.generateConfig(); }
      })

      if (this.exportedBase64.length > 0) {
        AppTextArea({ text: this.exportedBase64, areaHeight: 140, readOnly: true })

        AppButton({
          variant: 'text',
          buttonSize: 'tool',
          text: '复制到剪贴板',
          onPressed: (): void => { void this.copyToClipboard(); }
        })

        Text('请妥善保管导出内容和配置密码。')
          .fontSize(12)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      }

      if (this.errorMessage.length > 0) {
        Text(this.errorMessage)
          .fontSize(13)
          .fontColor(UiTokens.COLOR_ERROR)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    CardContainer() {
      if (this.authPhase === 'authenticated') {
        this.buildExportForm()
      } else if (this.authPhase === 'booting') {
        LoadingState({ message: '正在恢复登录状态…' })
      } else {
        Text('请在「我的」→「服务器」登录后导出配置。')
          .fontSize(13)
          .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
      }
    }
  }
}
