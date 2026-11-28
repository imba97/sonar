import { image } from '@kit.ImageKit';
import { CacheAutoModeUtil } from '../cache/CacheAutoModeUtil';
import { CoverCacheSettingsStore } from '../cache/CoverCacheSettingsStore';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheDisk } from '../cache/MediaCacheDisk';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { CacheFileUri } from '../common/CacheFileUri';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { CoverDecodeScheduler } from './CoverDecodeScheduler';
import { CoverDisplaySources } from './CoverDisplaySources';
import { downloadCoverImage, readCoverMimeType } from './CoverImageDownload';
import { CoverRequests } from './CoverRequests';

const MAX_MEMORY_ENTRIES: number = 32;

export class CoverCacheSession {
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly loading: Promise<boolean>;
  private readonly displays: CoverDisplaySources;
  private readonly pixels: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
  private readonly downloads: CoverRequests<ArrayBuffer> = new CoverRequests<ArrayBuffer>();
  private readonly pixelLoads: CoverRequests<image.PixelMap> = new CoverRequests<image.PixelMap>();
  private pinnedId: string = '';
  private ready: boolean = false;
  private closed: boolean = false;

  constructor(scope: MediaCacheScope) {
    this.scope = scope;
    this.displays = new CoverDisplaySources(scope, async (id: string): Promise<void> => { await this.fetchImage(id); });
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

  resolveDisplay(id: string, size: number, cacheOnly: boolean): string | undefined {
    const path: string | null = this.resolveDiskPath(id, true);
    if (path !== null) {
      return CacheFileUri.fromAbsolutePath(path);
    }
    const source: string | undefined = this.displays.resolve(id, size);
    if (cacheOnly || source !== undefined || this.downloads.hasActive(id)) {
      return source;
    }
    if (this.allowsDiskCache()) {
      this.displays.requestCached(id);
    } else {
      this.displays.requestVisible(id, size);
    }
    return undefined;
  }

  retainDisplay(id: string, size: number): () => void {
    return this.displays.retain(id, size);
  }

  discardUnobserved(id: string): void {
    if (!CoverCacheStore.hasCoverObservers(id)) {
      this.displays.discardUnobserved(id);
      if (id !== this.pinnedId) {
        this.downloads.cancel(id);
      }
    }
  }

  pin(id: string): void {
    const previousId: string = this.pinnedId;
    this.pinnedId = id;
    this.disk.touch(id);
    this.getPixel(id);
    if (previousId.length > 0 && previousId !== id) {
      this.pixelLoads.cancel(previousId);
      this.discardUnobserved(previousId);
    }
  }

  getPixel(id: string): image.PixelMap | null {
    const pixel: image.PixelMap | undefined = this.pixels.get(id);
    if (pixel === undefined) {
      return null;
    }
    this.pixels.delete(id);
    this.pixels.set(id, pixel);
    return pixel;
  }

  async load(id: string): Promise<image.PixelMap | null> {
    return this.getPixel(id) ?? await this.pixelLoads.run(id, (): boolean => this.isReady() && id === this.pinnedId,
      (token: CancelToken): Promise<image.PixelMap | null> => this.loadPixel(id, token));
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
    const pixels: image.PixelMap[] = Array.from(this.pixels.values());
    this.pixels.clear();
    for (const pixel of pixels) {
      await CoverCacheSession.releasePixel(pixel);
    }
  }

  private async loadPixel(id: string, token: CancelToken): Promise<image.PixelMap | null> {
    const pixel: image.PixelMap | null = await this.decodePixel(id, token);
    if (!this.canLoadPixel(token)) {
      if (pixel !== null) {
        await CoverCacheSession.releasePixel(pixel);
      }
      return null;
    }
    if (pixel === null) {
      return null;
    }
    this.pixels.set(id, pixel);
    if (this.pixels.size > MAX_MEMORY_ENTRIES) {
      for (const victim of this.pixels.keys()) {
        if (victim !== this.pinnedId) {
          this.evictPixel(victim);
          break;
        }
      }
    }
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
    const input: string | ArrayBuffer | null = this.displays.contentForPlayback(id) ??
      await this.fetchImage(id, token) ?? this.resolveDiskPath(id, true);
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
      this.isReady() && pixelToken?.isCancelled !== true &&
      (pixelToken !== undefined || CoverCacheStore.hasCoverObservers(id)) && this.resolveDiskPath(id, false) === null,
      async (token: CancelToken): Promise<ArrayBuffer | null> => {
        try {
          if (this.pixelLoads.hasActive(id) || this.allowsDiskCache()) {
            return await this.download(id, token);
          }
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
    if (content === null && this.isReady() && revision !== this.displays.networkRevision &&
      CoverCacheStore.hasCoverObservers(id)) {
      CoverCacheStore.publishCover(id);
    }
    return content;
  }

  private async download(id: string, token: CancelToken): Promise<ArrayBuffer | null> {
    const content: ArrayBuffer = await downloadCoverImage(id, this.scope.auth, token);
    if (token.isCancelled || !this.isReady() || content.byteLength === 0) {
      return null;
    }
    if (!this.allowsDiskCache() && !CoverCacheStore.hasCoverObservers(id)) {
      return content;
    }
    const mimeType: string | null = await readCoverMimeType(content);
    if (mimeType === null || token.isCancelled || !this.isReady()) {
      return null;
    }
    if (this.allowsDiskCache()) {
      try {
        await this.saveImage(id, content);
      } catch (err) {
        Logger.warn('CoverCache', `save failed ${id}: ${(err as Error).message}`);
      }
    }
    if (this.resolveDiskPath(id, false) === null) {
      await this.displays.bufferDownload(id, content, mimeType, token);
    }
    return !token.isCancelled && this.isReady() ? content : null;
  }

  private async saveImage(id: string, content: ArrayBuffer): Promise<void> {
    const name: string = this.disk.fileName(id);
    CacheFileUtil.writeBufferAtomic(this.disk.path(name), content);
    this.disk.record(id, name, content.byteLength);
    const removed: string[] = this.evict();
    await this.disk.flush();
    this.publishUsage(removed.filter((removedId: string): boolean => removedId !== id));
  }

  private allowsDiskCache(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(CoverCacheSettingsStore.getInstance().getAutoCacheMode(),
      EndpointRouter.getNetworkType());
  }

  private evict(): string[] {
    const removed: string[] = this.disk.evict(CoverCacheSettingsStore.getInstance().getLimitBytes(), this.pinnedId);
    for (const id of removed) {
      this.evictPixel(id);
    }
    return removed;
  }

  private evictPixel(id: string): void {
    const pixel: image.PixelMap | undefined = this.pixels.get(id);
    if (pixel !== undefined) {
      this.pixels.delete(id);
      void CoverCacheSession.releasePixel(pixel);
    }
  }

  private static async releasePixel(pixel: image.PixelMap): Promise<void> {
    try {
      await pixel.release();
    } catch (err) {
      Logger.warn('CoverCache', `release pixel map failed: ${(err as Error).message}`);
    }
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
