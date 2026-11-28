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
      await AuthSession.enterAuthenticated(creds);
      AuthSession.publishSnapshot('authenticated', creds);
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
      // 账号切换前置清理：拒绝复用旧账号的 in-flight scrobble/nowPlaying Promise，
      // 防止同 songId 在新账号下被旧 Promise 的 endpoint/凭据上下文"劫持"导致跨账号污染。
      SubsonicApi.clearInFlightMaps();
      await AuthSession.enterAuthenticated(auth);
      AuthSession.publishSnapshot('authenticated', auth);
    });
  }

  static async signOut(): Promise<void> {
    return AuthSession.enqueueTransition(() => AuthSession.clearSession());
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
    if (AuthSession.context !== null) {
      try {
        const scope: MediaCacheScope =
          new MediaCacheScope(AuthSession.context.cacheDir, AuthSession.context.filesDir, auth);
        await PlaybackService.initialize(scope);
      } catch (err) {
        Logger.warn('AuthSession', `initialize playback failed: ${(err as Error).message}`);
      }
    }
    NetworkCoordinator.init();
    PlaybackPipeline.initialize();
    EndpointRouter.start();
  }

  private static clearAccountMemory(): void {
    EndpointRouter.stop();
    NetworkCoordinator.shutdown();
    SongMetadataCache.clear();
    RecentPlayHistoryStore.getInstance().clearMemory();
    // 账号上下文失效前先清理 in-flight scrobble/nowPlaying 任务，
    // 防止旧账号请求穿透登出后被新账号或匿名态继承。
    SubsonicApi.clearInFlightMaps();
  }
}
