import { AuthStore, SavedAuth } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { ServerConfigQrCodec } from '../../settings/ServerConfigQrCodec';
import { UiTokens } from '../../ui/tokens/UiTokens';
import { AppIconButton } from '../buttons/AppIconButton';

@Component
export struct ServerConfigShareButton {
  @Prop isEnabled: boolean = true;
  @State private showSheet: boolean = false;
  @State private qrValue: string = '';

  private share(): void {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    if (auth === null || this.showSheet || !this.isEnabled) {
      return;
    }
    try {
      this.qrValue = ServerConfigQrCodec.encode(auth);
      this.showSheet = true;
    } catch (err) {
      ToastUtil.show(this, (err as Error).message || '无法生成服务器二维码');
    }
  }

  @Builder
  private buildShareSheet() {
    Column({ space: 16 }) {
      Column() {
        QRCode(this.qrValue)
          .width('100%')
          .aspectRatio(1)
          .color(Color.Black)
          .backgroundColor(Color.White)
      }
      .width('100%')
      .constraintSize({ maxWidth: 272 })
      .padding(16)
      .borderRadius(12)
      .backgroundColor(Color.White)

      Text('在新设备的登录页扫码即可登录。此二维码含登录凭据，请仅分享给信任的设备。')
        .fontSize(14)
        .fontColor(UiTokens.COLOR_TEXT_SECONDARY)
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .padding({ top: 16, bottom: 24, left: 24, right: 24 })
  }

  build() {
    Row() {
      AppIconButton({
        icon: $r('app.media.ic_qrcode'),
        label: '分享服务器二维码',
        isEnabled: this.isEnabled,
        onPressed: (): void => this.share()
      })
    }
    .bindSheet($$this.showSheet, this.buildShareSheet(), {
      title: { title: '分享服务器' },
      height: SheetSize.FIT_CONTENT,
      showClose: true,
      onDisappear: (): void => { this.qrValue = ''; }
    })
  }
}
