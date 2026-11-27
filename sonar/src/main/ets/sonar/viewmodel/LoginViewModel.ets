import { SubsonicApiError } from '../api/SubsonicTypes';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicUrlUtil } from '../network/api/SubsonicUrlUtil';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { AuthStore, SavedAuth } from '../auth/AuthStore';
import { AuthSession } from '../auth/AuthSession';
import { ConfigCodecError, SonarConfigCodec } from '../settings/SonarConfigCodec';

type LoginPhase = 'idle' | 'validating' | 'saving';

@Observed
export class LoginViewModel {
  serverUrl: string = '';
  localServerUrl: string = '';
  username: string = '';
  password: string = '';
  importBase64: string = '';
  importPassword: string = '';
  phase: LoginPhase = 'idle';
  errorMessage: string = '';
  private rememberedLoaded: boolean = false;
  private activeAttempt: CancelToken | null = null;

  get isLoading(): boolean {
    return this.phase !== 'idle';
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
    if (this.isLoading) {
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
    if (this.password.length === 0) {
      this.password = info.password;
    }
  }

  submit(onSuccess: () => void): Promise<void> {
    return this.runAttempt((attempt: CancelToken): Promise<void> => this.validateAndSignIn(attempt, onSuccess));
  }

  private async validateAndSignIn(attempt: CancelToken, onSuccess: () => void): Promise<void> {
    const serverUrlInput: string = this.serverUrl.trim();
    const localServerUrlInput: string = this.localServerUrl.trim();
    const username: string = this.username.trim();
    const password: string = this.password;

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
    if (attempt.isCancelled) {
      return;
    }
    await EndpointRouter.validateRemoteReachable(loginAuth, attempt);
    if (attempt.isCancelled) {
      return;
    }
    this.phase = 'saving';
    await AuthSession.signIn(loginAuth, password, attempt);
    if (!attempt.isCancelled) {
      onSuccess();
    }
  }

  importAndLogin(onDecoded: () => void, onSuccess: () => void): Promise<void> {
    return this.runAttempt(async (attempt: CancelToken): Promise<void> => {
      const payload = await SonarConfigCodec.importConfig(this.importBase64, this.importPassword);
      if (attempt.isCancelled) {
        return;
      }
      this.serverUrl = payload.remoteServerUrl;
      this.localServerUrl = payload.localServerUrl;
      this.username = payload.username;
      this.password = payload.password;
      onDecoded();
      await this.validateAndSignIn(attempt, onSuccess);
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
