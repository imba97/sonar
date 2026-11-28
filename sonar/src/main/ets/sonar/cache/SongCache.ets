import { common } from '@kit.AbilityKit';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { MediaCacheScope } from './MediaCacheScope';
import { SongCacheSession } from './SongCacheSession';
import { SongCacheSettingsStore } from './SongCacheSettingsStore';
import { SongCacheStore } from './SongCacheStore';
import { MIN_CACHED_AUDIO_BYTES, SongCacheRemoval, SongCacheStatus, SongDownloadRequest } from './SongCacheTypes';

export class SongCache {
  private static context: common.UIAbilityContext | null = null;
  private static session: SongCacheSession | null = null;
  private static releaseTask: Promise<void> | null = null;

  static setContext(context: common.UIAbilityContext): void {
    SongCache.context = context;
  }

  private static async initSettings(): Promise<void> {
    if (SongCache.context !== null) {
      await SongCacheSettingsStore.getInstance().init(SongCache.context);
    }
  }

  static async activate(scope: MediaCacheScope): Promise<void> {
    if (SongCache.session?.scope.auth === scope.auth) {
      return;
    }
    await SongCache.release();
    await SongCache.initSettings();
    if (scope.isCurrent()) {
      const session: SongCacheSession = new SongCacheSession(scope);
      SongCache.session = session;
      await session.initialize();
      if (SongCache.session === session && session.isReady()) {
        SongCacheStore.refreshObservedSongs();
      }
    }
  }

  static async release(): Promise<void> {
    if (SongCache.releaseTask !== null) {
      await SongCache.releaseTask;
      return;
    }
    const session: SongCacheSession | null = SongCache.session;
    if (session === null) {
      return;
    }
    SongCache.session = null;
    SongCacheStore.publishUsedBytes(0);
    SongCacheStore.publishManualDownloads([]);
    SongCacheStore.refreshObservedSongs();
    SongCache.releaseTask = session.release();
    try {
      await SongCache.releaseTask;
    } finally {
      SongCache.releaseTask = null;
    }
  }

  private static current(): SongCacheSession | null {
    const session: SongCacheSession | null = SongCache.session;
    return session !== null && session.isReady() ? session : null;
  }

  static resolveLocalPath(id: string): string | null {
    return SongCache.current()?.resolve(id, true) ?? null;
  }

  static isComplete(id: string): boolean {
    return SongCache.current()?.resolve(id, false) != null;
  }

  static getStatus(id: string): SongCacheStatus {
    return SongCache.current()?.getStatus(id) ?? 'none';
  }

  static shouldAutoCacheNow(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(SongCacheSettingsStore.getInstance().getAutoCacheMode(),
      EndpointRouter.getNetworkType());
  }

  static pin(id: string): void {
    SongCache.current()?.pin(id);
  }

  static unpin(): void {
    SongCache.current()?.pin('');
  }

  static cancelAutomaticDownload(id: string): void {
    SongCache.current()?.cancelAutomatic(id);
  }

  static requestDownload(id: string, title: string): SongDownloadRequest {
    return SongCache.current()?.requestDownload(id, title) ?? { state: 'unavailable' };
  }

  static cancelManualDownload(id: string, taskId?: number): boolean {
    return SongCache.current()?.cancelManualDownload(id, taskId) ?? false;
  }

  static enqueueAutoDownload(id: string): void {
    SongCache.current()?.enqueueAutomatic(id);
  }

  static async removeEntry(id: string): Promise<void> {
    await SongCache.current()?.remove(id);
  }

  static async removeDownloaded(id: string): Promise<SongCacheRemoval> {
    return await SongCache.current()?.remove(id, true) ?? 'unavailable';
  }

  static async evictIfNeeded(): Promise<void> {
    await SongCache.current()?.evictIfNeeded();
  }

  static shouldInvalidateLocalCache(path: string, err: Error): boolean {
    if (CacheFileUtil.fileSize(path) < MIN_CACHED_AUDIO_BYTES) {
      return true;
    }
    const message: string = err.message.toLowerCase();
    return message.includes('no such file') || message.includes('not found') || message.includes('invalid fd') ||
      message.includes('corrupt') || message.includes('unsupported') || message.includes('format');
  }
}
