import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { AuthContext } from '../network/auth/AuthContext';
import { MediaResourceService } from '../network/media/MediaResourceService';
import { CacheAutoModeUtil } from '../cache/CacheAutoModeUtil';
import { CoverCacheSettingsStore } from '../cache/CoverCacheSettingsStore';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { CacheFileUri } from '../common/CacheFileUri';
import { CoverCacheSession } from './CoverCacheSession';

export class CoverDisplaySource {
  readonly pixelMap: image.PixelMap | null;
  readonly revision: number;

  constructor(pixelMap: image.PixelMap | null, revision: number) {
    this.pixelMap = pixelMap;
    this.revision = revision;
  }
}

export class CoverCache {
  private static context: common.UIAbilityContext | null = null;
  private static session: CoverCacheSession | null = null;
  private static releaseTask: Promise<void> | null = null;

  static setContext(context: common.UIAbilityContext): void {
    CoverCache.context = context;
  }

  static async init(): Promise<void> {
    if (CoverCache.context !== null) {
      const settings: CoverCacheSettingsStore = CoverCacheSettingsStore.getInstance();
      await settings.init(CoverCache.context);
      CoverCacheStore.publishLimitGb(settings.getLimitGb());
      CoverCacheStore.publishAutoCacheMode(settings.getAutoCacheMode());
    }
  }

  static async activate(scope: MediaCacheScope): Promise<void> {
    if (CoverCache.session?.scope.auth === scope.auth) {
      return;
    }
    await CoverCache.releaseAll();
    await CoverCache.init();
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
    CoverCacheSession.revision++;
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

  static resolveDisplayUrl(id: string, displaySize: number): string | undefined {
    if (id.length === 0) {
      return undefined;
    }
    return CoverCache.resolveCachedUrl(id) ?? CoverCache.resolveRemoteUrl(id, displaySize);
  }

  static resolveCachedUrl(id: string): string | undefined {
    const path: string | null = CoverCache.current()?.resolve(id) ?? null;
    return path === null ? undefined : CacheFileUri.fromAbsolutePath(path);
  }

  static resolveRemoteUrl(id: string, displaySize: number): string | undefined {
    return AuthContext.getCredentials() === null ? undefined : MediaResourceService.buildCoverDisplayUrl(id, displaySize);
  }

  static maybeEnqueue(id: string): boolean {
    const mode = CoverCacheSettingsStore.getInstance().getAutoCacheMode();
    if (id.length > 0 && CacheAutoModeUtil.shouldAutoCacheNow(mode)) {
      return CoverCache.current()?.enqueue(id) ?? false;
    }
    return false;
  }

  static discardUnobservedCover(id: string): void {
    CoverCache.session?.discardUnobserved(id);
  }

  static pin(id: string): void {
    CoverCache.current()?.pin(id);
  }

  static unpin(): void {
    CoverCache.current()?.pin('');
  }

  static getRevision(): number {
    return CoverCacheSession.revision;
  }

  static getDisplaySource(id: string): CoverDisplaySource {
    return new CoverDisplaySource(CoverCache.current()?.getPixel(id) ?? null, CoverCache.getRevision());
  }

  static async load(id: string): Promise<image.PixelMap | null> {
    return id.length === 0 ? null : await CoverCache.current()?.load(id) ?? null;
  }

  static async evictIfNeeded(): Promise<void> {
    await CoverCache.current()?.evictIfNeeded();
  }
}
