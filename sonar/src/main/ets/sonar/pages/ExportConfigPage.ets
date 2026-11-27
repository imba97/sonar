import { pasteboard } from '@kit.BasicServicesKit';
import { AuthPhase } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { AppTextArea } from '../components/forms/AppTextArea';
import { AppTextInput } from '../components/forms/AppTextInput';
import { PrimaryButton } from '../components/buttons/PrimaryButton';
import { SecondaryButton } from '../components/buttons/SecondaryButton';
import { LoadingState } from '../components/feedback/LoadingState';
import { CardContainer } from '../components/layout/CardContainer';
import { ToastUtil } from '../common/ToastUtil';
import { ConfigCodecError, SonarConfigCodec } from '../settings/SonarConfigCodec';
import { UiTokens } from '../ui/tokens/UiTokens';

@Component
export struct ExportConfigPage {
  @StorageProp('authPhase') @Watch('resetDraft') private authPhase: AuthPhase = 'booting';
  @State private exportPassword: string = '';
  @State private exportedBase64: string = '';
  @State private isGenerating: boolean = false;
  @State private errorMessage: string = '';
  private generation: number = 0;
  private resultOwner: SavedAuth | null = null;
  private isCopying: boolean = false;

  aboutToDisappear(): void {
    this.resetDraft();
  }

  private resetDraft(): void {
    this.exportPassword = '';
    this.invalidateOutput();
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
    if (owner === null || this.isGenerating || password.trim().length === 0) {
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
      if (info.remoteServerUrl !== owner.remoteServerUrl || info.username !== owner.username) {
        throw new ConfigCodecError('无法读取当前账号的登录配置，请重新登录');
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
      Text('用配置密码加密登录信息，可在登录页的「导入」恢复。')
        .fontSize(13)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)

      AppTextInput({
        text: this.exportPassword,
        placeholder: '设置配置密码',
        isPassword: true,
        onValueChange: (value: string): void => this.updatePassword(value)
      })

      PrimaryButton({
        text: '生成配置',
        loading: this.isGenerating,
        isEnabled: this.exportPassword.trim().length > 0,
        onPressed: (): void => { void this.generateConfig(); }
      })

      if (this.exportedBase64.length > 0) {
        AppTextArea({ text: this.exportedBase64, areaHeight: 140, readOnly: true })

        SecondaryButton({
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
