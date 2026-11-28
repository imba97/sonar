import { SubsonicApiError } from '../api/SubsonicTypes';
import { AuthSession } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { CancelToken } from '../network/transport/CancelToken';

@Observed
export class ServerSettingsViewModel {
  remoteAddress: string = '';
  localAddress: string = '';
  username: string = '';
  editing: boolean = false;
  saving: boolean = false;
  signingOut: boolean = false;
  errorMessage: string = '';
  private owner: SavedAuth | null = null;
  private attempt: CancelToken | null = null;

  refresh(): void {
    this.owner = AuthStore.getInstance().getCredentials();
    this.remoteAddress = this.owner?.remoteServerUrl ?? '';
    this.localAddress = this.owner?.localServerUrl ?? '';
    this.username = this.owner?.username ?? '';
    this.editing = false;
    this.errorMessage = '';
  }

  beginEditing(): void {
    this.refresh();
    this.editing = this.owner !== null;
  }

  applyScannedAddresses(auth: SavedAuth): void {
    if (!this.editing || this.saving || this.owner !== AuthStore.getInstance().getCredentials()) {
      return;
    }
    this.remoteAddress = auth.remoteServerUrl;
    this.localAddress = auth.localServerUrl ?? '';
    this.errorMessage = '';
  }

  cancelPendingSave(): void {
    this.attempt?.cancel();
  }

  async save(): Promise<boolean> {
    if (this.owner === null || !this.editing || this.saving || this.signingOut) {
      return false;
    }
    const attempt: CancelToken = new CancelToken();
    this.attempt = attempt;
    this.saving = true;
    this.errorMessage = '';
    try {
      await AuthSession.updateServerAddresses(this.owner, this.remoteAddress, this.localAddress, attempt);
      if (attempt.isCancelled) {
        return false;
      }
      this.refresh();
      return true;
    } catch (err) {
      if (!attempt.isCancelled) {
        this.errorMessage = this.describeSaveError(err as Error);
      }
      return false;
    } finally {
      this.attempt = null;
      this.saving = false;
    }
  }

  private describeSaveError(error: Error): string {
    if (error instanceof SubsonicApiError) {
      if (error.code === 0) {
        return '无法连接远程服务器，请检查地址与网络';
      }
      if (error.code === 40 || error.code === 41) {
        return '新服务器无法使用当前账号登录';
      }
    }
    return error.message || '保存失败，请重试';
  }

  async signOut(): Promise<void> {
    if (this.saving || this.signingOut) {
      return;
    }
    this.signingOut = true;
    this.errorMessage = '';
    try {
      await AuthSession.signOut();
      this.refresh();
    } catch (_err) {
      this.errorMessage = '退出登录失败，请重试';
    } finally {
      this.signingOut = false;
    }
  }
}
