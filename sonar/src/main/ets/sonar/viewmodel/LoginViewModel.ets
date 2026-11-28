import { SubsonicApiError } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicUrlUtil } from '../network/api/SubsonicUrlUtil';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { AuthStore, RememberedLoginInfo, SavedAuth } from '../auth/AuthStore';
import { AuthSession } from '../auth/AuthSession';
import { ConfigCodecError, SonarConfigCodec } from '../settings/SonarConfigCodec';

type LoginPhase = 'idle' | 'validating' | 'saving';

@Observed
export class LoginViewModel {
  serverUrl: string = '';
  localServerUrl: string = '';
  username: string = '';
  password: string = '';
  rememberPassword: boolean = false;
  importBase64: string = '';
  importPassword: string = '';
  phase: LoginPhase = 'idle';
  errorMessage: string = '';
  private importedInputs: RememberedLoginInfo | null = null;
  private scannedAuth: SavedAuth | null = null;
  private rememberedLoaded: boolean = false;
  private activeAttempt: CancelToken | null = null;

  get isLoading(): boolean {
    return this.phase !== 'idle';
  }

  get canEditImportedInputs(): boolean {
    return this.importedInputs !== null && !this.isLoading;
  }

  get hasScannedLogin(): boolean {
    return this.currentScannedAuth() !== null;
  }

  private currentScannedAuth(): SavedAuth | null {
    const auth: SavedAuth | null = this.scannedAuth;
    if (auth !== null && this.password.length === 0 && this.serverUrl === auth.remoteServerUrl &&
      this.localServerUrl === (auth.localServerUrl ?? '') && this.username === auth.username) {
      return auth;
    }
    return null;
  }

  applyScannedConfig(auth: SavedAuth): boolean {
    if (this.isLoading) {
      return false;
    }
    this.importedInputs = null;
    this.scannedAuth = auth;
    this.serverUrl = auth.remoteServerUrl;
    this.localServerUrl = auth.localServerUrl ?? '';
    this.username = auth.username;
    this.password = '';
    this.errorMessage = '';
    return true;
  }

  updateImportDraft(base64: string, password: string): void {
    if (this.isLoading || (base64 === this.importBase64 && password === this.importPassword)) {
      return;
    }
    this.importBase64 = base64;
    this.importPassword = password;
    this.importedInputs = null;
    this.errorMessage = '';
  }

  applyImportedInputs(): boolean {
    const inputs: RememberedLoginInfo | null = this.importedInputs;
    if (inputs === null || this.isLoading) {
      return false;
    }
    this.scannedAuth = null;
    this.serverUrl = inputs.remoteServerUrl;
    this.localServerUrl = inputs.localServerUrl;
    this.username = inputs.username;
    this.password = inputs.password;
    this.importedInputs = null;
    return true;
  }

  cancelAttempt(): void {
    const attempt: CancelToken | null = this.activeAttempt;
    this.activeAttempt = null;
    this.phase = 'idle';
    attempt?.cancel();
  }

  private static describeError(err: SubsonicApiError): string {
    switch (err.code) {
      case -2:
        return err.message;
      case 0:
        return '无法连接服务器，请检查地址与网络';
      case 10:
        return '请求参数不完整或格式错误 (code 10)';
      case 40:
        return '用户名或密码错误 (code 40)';
      case 41:
        return '该账户不支持 token 登录，请改用支持的账号 (code 41)';
      case 50:
        return '当前账户没有执行该操作的权限 (code 50)';
      default:
        return `服务器错误 (${err.code}): ${err.message}`;
    }
  }

  async restoreRememberedInputs(): Promise<void> {
    if (this.rememberedLoaded) {
      return;
    }
    this.rememberedLoaded = true;
    const info = await AuthStore.getInstance().getRememberedLoginInfo();
    if (this.isLoading || this.scannedAuth !== null) {
      return;
    }
    if (this.serverUrl.length === 0) {
      this.serverUrl = info.remoteServerUrl;
    }
    if (this.localServerUrl.length === 0) {
      this.localServerUrl = info.localServerUrl;
    }
    if (this.username.length === 0) {
      this.username = info.username;
    }
  }

  submit(onSuccess: () => void): Promise<void> {
    const scannedAuth: SavedAuth | null = this.currentScannedAuth();
    if (scannedAuth !== null) {
      return this.runAttempt((attempt: CancelToken): Promise<void> =>
        this.signInWithAuth(scannedAuth, '', attempt, onSuccess));
    }
    const inputs: RememberedLoginInfo = {
      remoteServerUrl: this.serverUrl, localServerUrl: this.localServerUrl,
      username: this.username, password: this.password
    };
    return this.runAttempt((attempt: CancelToken): Promise<void> => this.validateAndSignIn(inputs, attempt, onSuccess));
  }

  private async validateAndSignIn(inputs: RememberedLoginInfo, attempt: CancelToken,
    onSuccess: () => void): Promise<void> {
    const serverUrlInput: string = inputs.remoteServerUrl.trim();
    const localServerUrlInput: string = inputs.localServerUrl.trim();
    const username: string = inputs.username.trim();
    const password: string = inputs.password;

    if (serverUrlInput.length === 0) {
      this.errorMessage = '请输入服务器地址';
      return;
    }
    if (username.length === 0) {
      this.errorMessage = '请输入用户名';
      return;
    }
    if (password.length === 0) {
      this.errorMessage = '请输入密码';
      return;
    }

    const serverUrl: string = SubsonicUrlUtil.normalizeServerUrl(serverUrlInput);
    const localServerUrl: string | undefined = localServerUrlInput.length > 0 ?
      SubsonicUrlUtil.normalizeServerUrl(localServerUrlInput) : undefined;
    const loginAuth: SavedAuth = await SubsonicApi.buildLoginAuth(serverUrl, localServerUrl, username, password);
    await this.signInWithAuth(loginAuth, password, attempt, onSuccess);
  }

  private async signInWithAuth(auth: SavedAuth, password: string, attempt: CancelToken,
    onSuccess: () => void): Promise<void> {
    if (attempt.isCancelled) {
      return;
    }
    await EndpointRouter.validateRemoteReachable(auth, attempt);
    if (attempt.isCancelled) {
      return;
    }
    this.phase = 'saving';
    await AuthSession.signIn(auth, this.rememberPassword ? password : '', attempt);
    if (!attempt.isCancelled) {
      onSuccess();
    }
  }

  importAndLogin(onSuccess: () => void): Promise<void> {
    return this.runAttempt(async (attempt: CancelToken): Promise<void> => {
      this.importedInputs = null;
      const payload = await SonarConfigCodec.importConfig(this.importBase64, this.importPassword);
      if (attempt.isCancelled) {
        return;
      }
      this.importedInputs = payload;
      await this.validateAndSignIn(payload, attempt, onSuccess);
    });
  }

  private async runAttempt(work: (attempt: CancelToken) => Promise<void>): Promise<void> {
    if (this.isLoading) {
      return;
    }
    const attempt: CancelToken = new CancelToken();
    this.activeAttempt = attempt;
    this.phase = 'validating';
    this.errorMessage = '';
    try {
      await work(attempt);
    } catch (err) {
      if (attempt.isCancelled) {
        return;
      }
      if (err instanceof ConfigCodecError) {
        this.errorMessage = err.message;
      } else if (err instanceof SubsonicApiError) {
        this.errorMessage = LoginViewModel.describeError(err);
      } else {
        this.errorMessage = `登录失败: ${(err as Error).message}`;
      }
    } finally {
      if (this.activeAttempt === attempt) {
        this.activeAttempt = null;
        this.phase = 'idle';
      }
    }
  }
}
