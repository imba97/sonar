import { BusinessError } from '@kit.BasicServicesKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { SavedAuth } from '../../auth/AuthStore';
import { ToastUtil } from '../../common/ToastUtil';
import { ServerConfigQrCodec } from '../../settings/ServerConfigQrCodec';
import { AppIconButton } from '../buttons/AppIconButton';

const SCAN_CANCELLED: number = 1000500002;

@Component
export struct ServerConfigScanButton {
  @Prop isEnabled: boolean = true;
  @State private scanning: boolean = false;
  private visible: boolean = false;
  onScanned: (auth: SavedAuth) => void = () => {};

  aboutToAppear(): void {
    this.visible = true;
  }

  aboutToDisappear(): void {
    this.visible = false;
  }

  private async scan(): Promise<void> {
    if (this.scanning || !this.isEnabled) {
      return;
    }
    if (!canIUse('SystemCapability.Multimedia.Scan.ScanBarcode')) {
      ToastUtil.show(this, '此设备不支持扫码，请手动填写服务器配置');
      return;
    }
    const context = this.getUIContext().getHostContext();
    if (context === undefined) {
      return;
    }
    this.scanning = true;
    let result: scanBarcode.ScanResult;
    try {
      result = await scanBarcode.startScanForResult(context, { scanTypes: [scanCore.ScanType.QR_CODE] });
    } catch (err) {
      if (this.visible && (err as BusinessError).code !== SCAN_CANCELLED) {
        ToastUtil.show(this, '无法打开扫码界面，请重试');
      }
      return;
    } finally {
      this.scanning = false;
    }
    if (!this.visible || !this.isEnabled) {
      return;
    }
    try {
      this.onScanned(ServerConfigQrCodec.decode(result.originalValue));
    } catch (err) {
      ToastUtil.show(this, (err as Error).message || '无法读取服务器二维码');
    }
  }

  build() {
    AppIconButton({
      icon: $r('app.media.ic_scan'),
      label: '扫描服务器二维码',
      isEnabled: this.isEnabled && !this.scanning,
      onPressed: (): void => { void this.scan(); }
    })
  }
}
