import { image } from '@kit.ImageKit';
import { CacheAutoModeUtil } from '../cache/CacheAutoModeUtil';
import { CoverCacheSettingsStore } from '../cache/CoverCacheSettingsStore';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheDisk } from '../cache/MediaCacheDisk';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { CacheFileUri } from '../common/CacheFileUri';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { TaskPoolRunner } from '../concurrency/TaskPoolRunner';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { CoverDecodeScheduler } from './CoverDecodeScheduler';
import { CoverDisplaySources } from './CoverDisplaySources';
import { downloadCoverImage, readCoverMimeType } from './CoverImageDownload';
import { CoverPixelCache } from './CoverPixelCache';
import { CoverRequests } from './CoverRequests';

export class CoverCacheSession {
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly loading: Promise<boolean>;
  private readonly displays: CoverDisplaySources;
  private readonly pixels: CoverPixelCache = new CoverPixelCache();
  private readonly downloads: CoverRequests<ArrayBuffer> = new CoverRequests<ArrayBuffer>();
  private readonly pixelLoads: CoverRequests<image.PixelMap> = new CoverRequests<image.PixelMap>();
  private pinnedId: string = '';
  private pinnedCacheOnly: boolean = false;
  private ready: boolean = false;
  private closed: boolean = false;

  constructor(scope: MediaCacheScope) {
    this.scope = scope;
    this.displays = new CoverDisplaySources(scope, async (id: string): Promise<void> => { await this.fetchImage(id); },
      (): void => this.refreshPinned(this.pinnedId));
    this.disk = new MediaCacheDisk(`${scope.directory}/cover`, '.jpg', 1);
    this.loading = this.disk.load();
  }

  isReady(): boolean {
    return this.ready && !this.closed && this.scope.isCurrent();
  }

  async initialize(): Promise<void> {
    await this.loading;
    this.ready = true;
    if (this.isReady()) {
      await this.evictIfNeeded();
    }
    if (this.isReady()) {
      CoverCacheStore.bumpRevision();
    }
  }

  private resolveDiskPath(id: string, touch: boolean): string | null {
    const previousBytes: number = this.disk.getUsedBytes();
    const path: string | null = this.disk.resolve(id, touch);
    if (path === null && previousBytes !== this.disk.getUsedBytes()) {
      // An observer can discover the missing file while resolving its own source.
      void Promise.resolve().then((): void => this.publishUsage([id]));
    }
    return path;
  }

  resolveDisplay(id: string, cacheOnly: boolean): string | undefined {
    const path: string | null = this.resolveDiskPath(id, true);
    if (path !== null) {
      return CacheFileUri.fromAbsolutePath(path);
    }
    const source: string | undefined = this.displays.resolve(id);
    if (cacheOnly || source !== undefined || this.downloads.hasActive(id)) {
      return source;
    }
    this.displays.requestVisible(id);
    return undefined;
  }

  retainDisplay(id: string): () => void {
    return this.displays.retain(id);
  }

  discardUnobserved(id: string): void {
    if (id !== this.pinnedId && !CoverCacheStore.hasCoverObservers(id)) {
      this.displays.discardUnobserved(id);
    }
    if (!this.needsDownload(id)) {
      this.downloads.cancel(id);
    }
  }

  pin(id: string, cacheOnly: boolean): void {
    const previousId: string = this.pinnedId;
    const policyChanged: boolean = this.pinnedCacheOnly !== cacheOnly;
    this.pinnedId = id;
    this.pinnedCacheOnly = cacheOnly;
    this.disk.touch(id);
    this.getPixel(id);
    if (previousId.length > 0 && (previousId !== id || policyChanged)) {
      this.pixelLoads.cancel(previousId);
      this.discardUnobserved(previousId);
    }
  }

  getPixel(id: string): image.PixelMap | null {
    return this.pixels.get(id);
  }

  async load(id: string): Promise<image.PixelMap | null> {
    const revision: number = this.displays.networkRevision;
    const pixel: image.PixelMap | null =
      this.getPixel(id) ?? await this.pixelLoads.run(id, (): boolean => this.isReady() && id === this.pinnedId,
      (token: CancelToken): Promise<image.PixelMap | null> => this.loadPixel(id, token));
    if (pixel === null && revision !== this.displays.networkRevision) {
      this.refreshPinned(id);
    }
    return pixel;
  }

  async evictIfNeeded(): Promise<void> {
    const removed: string[] = this.evict();
    if (removed.length > 0) {
      await this.disk.flush();
    }
    this.publishUsage(removed);
  }

  async release(): Promise<void> {
    this.closed = true;
    await Promise.all([this.pixelLoads.clear(), this.downloads.clear(), this.displays.clear()]);
    await this.loading;
    await this.disk.close();
    await this.pixels.clear();
  }

  private async loadPixel(id: string, token: CancelToken): Promise<image.PixelMap | null> {
    const pixel: image.PixelMap | null = await this.decodePixel(id, token);
    if (!this.canLoadPixel(token)) {
      if (pixel !== null) {
        await CoverPixelCache.release(pixel);
      }
      return null;
    }
    if (pixel === null) {
      return null;
    }
    this.pixels.put(id, pixel);
    CoverCacheStore.publishCover(id);
    return pixel;
  }

  private async decodePixel(id: string, token: CancelToken): Promise<image.PixelMap | null> {
    const path: string | null = this.resolveDiskPath(id, true);
    if (path !== null) {
      const local: image.PixelMap | null = await CoverDecodeScheduler.schedule(path, token);
      if (local !== null || !this.canLoadPixel(token)) {
        return local;
      }
      await this.removeCorrupt(id);
    }
    const input: string | ArrayBuffer | null = this.displays.content(id) ??
      (this.pinnedCacheOnly ? null : await this.fetchImage(id, token)) ??
      this.displays.content(id) ?? this.resolveDiskPath(id, true);
    if (input === null || !this.canLoadPixel(token)) {
      return null;
    }
    const pixel: image.PixelMap | null = await CoverDecodeScheduler.schedule(input, token);
    if (pixel === null && this.canLoadPixel(token)) {
      await this.removeCorrupt(id);
    }
    return pixel;
  }

  private canLoadPixel(token: CancelToken): boolean {
    return !token.isCancelled && this.isReady();
  }

  private async removeCorrupt(id: string): Promise<void> {
    if (this.disk.remove(id)) {
      await this.disk.flush();
      this.publishUsage([id]);
    }
  }

  private async fetchImage(id: string, pixelToken?: CancelToken): Promise<ArrayBuffer | null> {
    const revision: number = this.displays.networkRevision;
    const content: ArrayBuffer | null = await this.downloads.run(id, (): boolean =>
      this.isReady() && pixelToken?.isCancelled !== true && this.needsDownload(id) &&
      this.displays.content(id) === undefined && this.resolveDiskPath(id, false) === null,
      async (token: CancelToken): Promise<ArrayBuffer | null> => {
        try {
          return await this.download(id, token);
        } catch (err) {
          if (!token.isCancelled && this.isReady()) {
            Logger.warn('CoverCache', `download failed ${id}: ${(err as Error).message}`);
          }
        } finally {
          if (!token.isCancelled && this.isReady()) {
            CoverCacheStore.publishCover(id);
          }
        }
        return null;
      });
    if (content !== null) {
      this.refreshPinned(id);
    } else if (this.isReady() && revision !== this.displays.networkRevision && this.displays.hasObservers(id)) {
      CoverCacheStore.publishCover(id);
    }
    return content;
  }

  private async download(id: string, token: CancelToken): Promise<ArrayBuffer | null> {
    const content: ArrayBuffer = await downloadCoverImage(id, this.scope.auth, token);
    if (token.isCancelled || !this.isReady() || content.byteLength === 0) {
      return null;
    }
    const mimeType: string | null = await readCoverMimeType(content);
    if (mimeType === null || token.isCancelled || !this.isReady()) {
      return null;
    }
    if (this.allowsDiskCache()) {
      try {
        await this.saveImage(id, content, token);
      } catch (err) {
        Logger.warn('CoverCache', `save failed ${id}: ${(err as Error).message}`);
      }
    }
    if (this.resolveDiskPath(id, false) === null) {
      await this.displays.bufferDownload(id, content, mimeType, (): boolean =>
        !token.isCancelled && this.isReady() && (id === this.pinnedId || CoverCacheStore.hasCoverObservers(id)));
    }
    return !token.isCancelled && this.isReady() ? content : null;
  }

  private needsDownload(id: string): boolean {
    return (id === this.pinnedId && !this.pinnedCacheOnly) || this.displays.hasObservers(id);
  }

  private refreshPinned(id: string): void {
    if (this.isReady() && id.length > 0 && id === this.pinnedId && this.pixels.get(id) === null &&
      !this.pixelLoads.hasActive(id)) {
      void this.load(id).catch((err: Error): void => {
        Logger.warn('CoverCache', `load playing cover failed ${id}: ${err.message}`);
      });
    }
  }

  private async saveImage(id: string, content: ArrayBuffer, token: CancelToken): Promise<void> {
    const name: string = this.disk.fileName(id);
    const path: string = this.disk.path(name);
    await TaskPoolRunner.writeCover(path, content);
    if (token.isCancelled || !this.isReady() || !this.allowsDiskCache()) {
      CacheFileUtil.removeIfExists(path);
      return;
    }
    this.disk.record(id, name, content.byteLength);
    const removed: string[] = this.evict();
    this.publishUsage(removed.filter((removedId: string): boolean => removedId !== id));
  }

  private allowsDiskCache(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(CoverCacheSettingsStore.getInstance().getAutoCacheMode(),
      EndpointRouter.getNetworkType());
  }

  private evict(): string[] {
    const removed: string[] = this.disk.evict(CoverCacheSettingsStore.getInstance().getLimitBytes(), this.pinnedId);
    for (const id of removed) {
      this.pixels.remove(id);
    }
    return removed;
  }

  private publishUsage(changed: string[]): void {
    if (this.isReady()) {
      CoverCacheStore.publishUsedBytes(this.disk.getUsedBytes());
      for (const id of changed) {
        CoverCacheStore.publishCover(id);
      }
    }
  }
}
