import { SubsonicApiError } from '../api/SubsonicTypes';
import { AuthSession } from '../auth/AuthSession';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { CancelToken } from '../network/transport/CancelToken';

@Observed
export class ServerSettingsViewModel {
  serverUrls: string[] = [''];
  username: string = '';
  editing: boolean = false;
  saving: boolean = false;
  signingOut: boolean = false;
  errorMessage: string = '';
  private owner: SavedAuth | null = null;
  private attempt: CancelToken | null = null;

  refresh(): void {
    this.owner = AuthStore.getInstance().getCredentials();
    this.serverUrls = this.owner?.serverUrls.slice() ?? [''];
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
    this.serverUrls = auth.serverUrls.slice();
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
      await AuthSession.updateServerAddresses(this.owner, this.serverUrls.slice(), attempt);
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
        return '所有服务器地址均无法连接，请检查地址与网络';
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
