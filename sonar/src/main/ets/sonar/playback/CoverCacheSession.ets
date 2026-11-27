import { image } from '@kit.ImageKit';
import { SavedAuth, EndpointType } from '../auth/AuthStore';
import { CacheDownloadQueue } from '../cache/CacheDownloadQueue';
import { CoverCacheSettingsStore } from '../cache/CoverCacheSettingsStore';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheDisk } from '../cache/MediaCacheDisk';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { AuthContext } from '../network/auth/AuthContext';
import { CancelToken } from '../network/transport/CancelToken';
import { HttpTransport } from '../network/transport/HttpTransport';
import { CoverDecodePriority, CoverDecodeScheduler } from './CoverDecodeScheduler';

const DISK_IMAGE_SIZE: number = 480;
const MAX_MEMORY_ENTRIES: number = 32;
const COVER_DOWNLOAD_CONCURRENCY: number = 3;

interface CoverFetch {
  token: CancelToken;
  completion: Promise<void>;
}

export class CoverCacheSession {
  static revision: number = 0;
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly loading: Promise<void>;
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue(COVER_DOWNLOAD_CONCURRENCY);
  private readonly pixels: Map<string, image.PixelMap> = new Map<string, image.PixelMap>();
  private readonly downloads: Map<string, CoverFetch> = new Map();
  private readonly pixelLoads: Map<string, Promise<image.PixelMap | null>> =
    new Map<string, Promise<image.PixelMap | null>>();
  private pinnedId: string = '';
  private ready: boolean = false;
  private closed: boolean = false;

  constructor(scope: MediaCacheScope) {
    this.scope = scope;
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

  resolve(id: string): string | null {
    return this.disk.resolve(id, true);
  }

  enqueue(id: string): boolean {
    if (this.disk.resolve(id, false) !== null) {
      return false;
    }
    const active: CoverFetch | undefined = this.downloads.get(id);
    if ((active === undefined || active.token.isCancelled) && this.queue.enqueue(id)) {
      void this.queue.process((next: string): Promise<void> => this.ensureDownloaded(next, true));
    }
    return true;
  }

  discardUnobserved(id: string): void {
    if (!CoverCacheStore.hasCoverObservers(id)) {
      this.queue.remove(id);
      if (!this.pixelLoads.has(id)) {
        this.downloads.get(id)?.token.cancel();
      }
    }
  }

  pin(id: string): void {
    this.pinnedId = id;
    this.disk.touch(id);
    this.getPixel(id);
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
    const pixel: image.PixelMap | null = this.getPixel(id);
    if (pixel !== null) {
      return pixel;
    }
    const current: Promise<image.PixelMap | null> | undefined = this.pixelLoads.get(id);
    if (current !== undefined) {
      return current;
    }
    const task: Promise<image.PixelMap | null> = this.loadPixel(id).catch((err: Error): image.PixelMap | null => {
      if (this.isReady()) {
        Logger.warn('CoverCache', `load failed ${id}: ${err.message}`);
      }
      return null;
    });
    this.pixelLoads.set(id, task);
    try {
      return await task;
    } finally {
      this.pixelLoads.delete(id);
    }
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
    for (const request of this.downloads.values()) {
      request.token.cancel();
    }
    await this.queue.clear();
    await Promise.allSettled(Array.from(this.downloads.values(), (request: CoverFetch) => request.completion));
    await Promise.allSettled(Array.from(this.pixelLoads.values()));
    await this.loading;
    await this.disk.close();
    const pixels: image.PixelMap[] = Array.from(this.pixels.values());
    this.pixels.clear();
    for (const pixel of pixels) {
      await CoverCacheSession.releasePixel(pixel);
    }
  }

  private async loadPixel(id: string): Promise<image.PixelMap | null> {
    let path: string | null = this.resolve(id);
    if (path === null) {
      await this.ensureDownloaded(id);
      if (!this.isReady()) {
        return null;
      }
      path = this.resolve(id);
      if (path === null) {
        return null;
      }
    }
    const priority: CoverDecodePriority = id === this.pinnedId ? CoverDecodePriority.PINNED :
      CoverDecodePriority.PLAYBACK;
    const pixel: image.PixelMap | null = await CoverDecodeScheduler.schedule(path, priority);
    if (!this.isReady()) {
      if (pixel !== null) {
        await CoverCacheSession.releasePixel(pixel);
      }
      return null;
    }
    if (pixel === null) {
      this.disk.remove(id);
      await this.disk.flush();
      this.publishUsage([id]);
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
    CoverCacheSession.revision++;
    return pixel;
  }

  private async ensureDownloaded(id: string, displayOnly: boolean = false): Promise<void> {
    let existing: CoverFetch | undefined = this.downloads.get(id);
    while (existing?.token.isCancelled) {
      await existing.completion;
      existing = this.downloads.get(id);
    }
    if (existing !== undefined) {
      await existing.completion;
      return;
    }
    if (!this.isReady() || (displayOnly && !CoverCacheStore.hasCoverObservers(id)) ||
      this.disk.resolve(id, false) !== null) {
      return;
    }
    const token: CancelToken = new CancelToken();
    const completion: Promise<void> = this.download(id, token).catch((err: Error): void => {
      if (!token.isCancelled && this.isReady()) {
        Logger.warn('CoverCache', `download failed ${id}: ${err.message}`);
      }
    }).finally((): void => {
      this.downloads.delete(id);
      if (!token.isCancelled && this.isReady()) {
        CoverCacheStore.publishCover(id);
      }
    });
    this.downloads.set(id, { token, completion });
    await completion;
  }

  private async download(id: string, token: CancelToken): Promise<void> {
    const auth: SavedAuth = this.scope.auth;
    const name: string = this.disk.fileName(id);
    const content: ArrayBuffer = await HttpTransport.requestBufferWithFallback({
      buildUrl: (endpoint: EndpointType): string =>
        AuthContext.buildMediaUrl('getCoverArt', ['id', id, 'size', String(DISK_IMAGE_SIZE)], auth, endpoint),
      profile: 'binarySmall',
      cancelToken: token
    });
    if (token.isCancelled || !this.isReady() || content.byteLength === 0) {
      return;
    }
    const source: image.ImageSource = image.createImageSource(content);
    try {
      const info: image.ImageInfo = await source.getImageInfo();
      if (info.size.width <= 0 || info.size.height <= 0) {
        return;
      }
    } finally {
      await source.release();
    }
    if (token.isCancelled || !this.isReady()) {
      return;
    }
    CacheFileUtil.writeBufferAtomic(this.disk.path(name), content);
    this.disk.record(id, name, content.byteLength);
    const removed: string[] = this.evict();
    await this.disk.flush();
    this.publishUsage(removed.filter((removedId: string): boolean => removedId !== id));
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
