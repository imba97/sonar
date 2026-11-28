import { common } from '@kit.AbilityKit';
import { SubsonicApiError } from '../api/SubsonicTypes';
import { AuthStore, SavedAuth } from './AuthStore';
import { Logger } from '../common/Logger';
import { NetworkStatus } from '../common/NetworkStatus';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { NetworkCoordinator } from '../network/coordinator/NetworkCoordinator';
import { SongMetadataCache } from '../cache/SongMetadataCache';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { PlaybackService } from '../playback/PlaybackService';
import { PlaybackPipeline } from '../playback/pipeline/PlaybackPipeline';
import { RecentPlayHistoryStore } from '../settings/RecentPlayHistoryStore';
import { SubsonicApi } from '../network/api/SubsonicApi';
import { SubsonicUrlUtil } from '../network/api/SubsonicUrlUtil';
import { CancelToken } from '../network/transport/CancelToken';

export type AuthPhase = 'booting' | 'anonymous' | 'authenticated';

export class AuthSession {
  private static transitionChain: Promise<void> = Promise.resolve();
  private static phase: AuthPhase = 'booting';
  private static context: common.UIAbilityContext | null = null;

  static refreshNetworkType(): void {
    AppStorage.setOrCreate<string>('networkType', NetworkStatus.getNetworkType());
  }

  static getPhase(): AuthPhase {
    return AuthSession.phase;
  }

  static async bootstrap(context: common.UIAbilityContext): Promise<void> {
    AuthSession.context = context;
    return AuthSession.enqueueTransition(async (): Promise<void> => {
      AuthSession.publishSnapshot('booting');
      try {
        await AuthStore.getInstance().ensureReady();
      } catch (err) {
        Logger.warn('AuthSession', `load credentials failed: ${(err as Error).message}`);
      }
      let creds: SavedAuth | null = AuthStore.getInstance().getCredentials();
      if (creds === null) {
        AuthSession.clearAccountMemory();
        await PlaybackService.suspendAccount();
        creds = AuthStore.getInstance().getCredentials();
        if (creds === null) {
          AuthSession.publishSnapshot('anonymous');
          return;
        }
      }
      const playback: Promise<void> = AuthSession.enterAuthenticated(creds);
      AuthSession.publishSnapshot('authenticated', creds);
      await playback;
    });
  }

  static async signIn(auth: SavedAuth, password: string, cancelToken?: CancelToken): Promise<void> {
    return AuthSession.enqueueTransition(async (): Promise<void> => {
      if (cancelToken?.isCancelled) {
        return;
      }
      const store: AuthStore = AuthStore.getInstance();
      const previous: SavedAuth | null = store.getCredentials();
      await store.save(auth, password);
      if (previous !== null && previous !== auth) {
        AuthSession.publishSnapshot('booting');
      }
      // 播放上报和专辑详情都随账号上下文切换。
      SubsonicApi.clearAccountRequests();
      await AuthSession.enterAuthenticated(auth);
      AuthSession.publishSnapshot('authenticated', auth);
    });
  }

  static async signOut(): Promise<void> {
    return AuthSession.enqueueTransition(() => AuthSession.clearSession());
  }

  static updateServerAddresses(current: SavedAuth, remoteAddress: string, localAddress: string,
    cancelToken: CancelToken): Promise<void> {
    return AuthSession.enqueueTransition(async (): Promise<void> => {
      if (cancelToken.isCancelled) {
        return;
      }
      const store: AuthStore = AuthStore.getInstance();
      if (store.getCredentials() !== current || AuthSession.phase !== 'authenticated') {
        throw new Error('登录状态已变化，请重新打开服务器设置');
      }
      const remoteServerUrl: string = SubsonicUrlUtil.normalizeServerUrl(remoteAddress);
      const localServerUrl: string | undefined =
        localAddress.trim().length > 0 ? SubsonicUrlUtil.normalizeServerUrl(localAddress) : undefined;
      if (remoteServerUrl === current.remoteServerUrl && localServerUrl === current.localServerUrl) {
        return;
      }
      const updated: SavedAuth = {
        remoteServerUrl, localServerUrl, activeEndpoint: 'remote',
        username: current.username, salt: current.salt, token: current.token, authMode: current.authMode
      };
      if (remoteServerUrl !== current.remoteServerUrl) {
        await EndpointRouter.validateRemoteReachable(updated, cancelToken);
      }
      if (cancelToken.isCancelled) {
        return;
      }
      const saved: SavedAuth = await store.updateServerAddresses(current, updated);
      if (saved === current) {
        EndpointRouter.stop();
        EndpointRouter.start();
      } else {
        AuthSession.publishSnapshot('booting');
        AuthSession.clearAccountMemory();
        await AuthSession.enterAuthenticated(saved);
      }
      AuthSession.publishSnapshot('authenticated', saved);
    });
  }

  static async invalidateIfAuthError(err: Error, isCurrent: () => boolean): Promise<boolean> {
    if (err instanceof SubsonicApiError && (err.code === 40 || err.code === 41)) {
      const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
      try {
        return await AuthSession.enqueueTransition(async (): Promise<boolean> => {
          if (auth === null || auth !== AuthStore.getInstance().getCredentials() || !isCurrent()) {
            return false;
          }
          await AuthSession.clearSession();
          return true;
        });
      } catch (signOutError) {
        Logger.warn('AuthSession', `clear expired session failed: ${(signOutError as Error).message}`);
      }
    }
    return false;
  }

  private static async clearSession(): Promise<void> {
    const auth: SavedAuth | null = AuthStore.getInstance().getCredentials();
    await AuthStore.getInstance().clear();
    AuthSession.clearAccountMemory();
    try {
      await PlaybackService.signOut(AuthSession.context, auth);
    } finally {
      AuthSession.publishSnapshot('anonymous');
    }
  }

  private static enqueueTransition<T>(work: () => Promise<T>): Promise<T> {
    const run: Promise<T> = AuthSession.transitionChain.then(work);
    AuthSession.transitionChain = run.then((): void => {}, (): void => {});
    return run;
  }

  private static publishSnapshot(phase: AuthPhase, auth?: SavedAuth): void {
    AuthSession.phase = phase;
    AppStorage.setOrCreate<string>('authPhase', phase);
    const loggedIn: boolean = phase === 'authenticated';
    AppStorage.setOrCreate<boolean>('isLoggedIn', loggedIn);
    if (loggedIn && auth !== undefined) {
      const activeServer: string = AuthStore.resolveEndpointUrl(auth, auth.activeEndpoint);
      AppStorage.setOrCreate<string>('loggedInServer', activeServer);
      AppStorage.setOrCreate<string>('loggedInUser', auth.username);
      AppStorage.setOrCreate<string>('loggedInEndpoint', auth.activeEndpoint);
      return;
    }
    AppStorage.setOrCreate<string>('loggedInServer', '');
    AppStorage.setOrCreate<string>('loggedInUser', '');
    AppStorage.setOrCreate<string>('loggedInEndpoint', 'remote');
  }

  private static async enterAuthenticated(auth: SavedAuth): Promise<void> {
    NetworkCoordinator.init();
    PlaybackPipeline.initialize();
    EndpointRouter.start();
    if (AuthSession.context !== null) {
      try {
        const scope: MediaCacheScope =
          new MediaCacheScope(AuthSession.context.cacheDir, AuthSession.context.filesDir, auth);
        await PlaybackService.initialize(scope);
      } catch (err) {
        Logger.warn('AuthSession', `initialize playback failed: ${(err as Error).message}`);
      }
    }
  }

  private static clearAccountMemory(): void {
    EndpointRouter.stop();
    NetworkCoordinator.shutdown();
    SongMetadataCache.clear();
    RecentPlayHistoryStore.getInstance().clearMemory();
    SubsonicApi.clearAccountRequests();
  }
}
