import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { AuthContext } from '../network/auth/AuthContext';
import { MediaResourceService } from '../network/media/MediaResourceService';
import { CoverCacheSettingsStore } from '../cache/CoverCacheSettingsStore';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { CoverCacheSession } from './CoverCacheSession';

export class CoverCache {
  private static context: common.UIAbilityContext | null = null;
  private static session: CoverCacheSession | null = null;
  private static releaseTask: Promise<void> | null = null;

  static setContext(context: common.UIAbilityContext): void {
    CoverCache.context = context;
  }

  private static async initSettings(): Promise<void> {
    if (CoverCache.context !== null) {
      await CoverCacheSettingsStore.getInstance().init(CoverCache.context);
    }
  }

  static async activate(scope: MediaCacheScope): Promise<void> {
    if (CoverCache.session?.scope.auth === scope.auth) {
      return;
    }
    await CoverCache.releaseAll();
    await CoverCache.initSettings();
    if (scope.isCurrent()) {
      const session: CoverCacheSession = new CoverCacheSession(scope);
      CoverCache.session = session;
      await session.initialize();
    }
  }

  static async releaseAll(): Promise<void> {
    if (CoverCache.releaseTask !== null) {
      await CoverCache.releaseTask;
      return;
    }
    const session: CoverCacheSession | null = CoverCache.session;
    if (session === null) {
      return;
    }
    CoverCache.session = null;
    CoverCacheStore.publishUsedBytes(0);
    CoverCacheStore.bumpRevision();
    CoverCache.releaseTask = session.release();
    try {
      await CoverCache.releaseTask;
    } finally {
      CoverCache.releaseTask = null;
    }
  }

  private static current(): CoverCacheSession | null {
    const session: CoverCacheSession | null = CoverCache.session;
    return session !== null && session.isReady() ? session : null;
  }

  static resolveVisibleSource(id: string, displaySize: number): string | undefined {
    if (id.length === 0 || AuthContext.getCredentials() === null) {
      return undefined;
    }
    const session: CoverCacheSession | null = CoverCache.current();
    const source: string | undefined = session?.resolveDisplay(id);
    return source !== undefined || session?.enqueue(id) ? source : MediaResourceService.buildCoverDisplayUrl(id, displaySize);
  }

  static observeDisplay(id: string, listener: () => void): () => void {
    const detach: () => void = CoverCacheStore.subscribeCover(id, listener);
    return (): void => {
      detach();
      CoverCache.session?.discardUnobserved(id);
    };
  }

  static pin(id: string): void {
    CoverCache.current()?.pin(id);
  }

  static getPixelMap(id: string): image.PixelMap | null {
    return CoverCache.current()?.getPixel(id) ?? null;
  }

  static async load(id: string): Promise<image.PixelMap | null> {
    return id.length === 0 ? null : await CoverCache.current()?.load(id) ?? null;
  }

  static async evictIfNeeded(): Promise<void> {
    await CoverCache.current()?.evictIfNeeded();
  }
}
