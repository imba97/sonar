import { EndpointType } from '../auth/AuthStore';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { AuthContext } from '../network/auth/AuthContext';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { HttpTransport } from '../network/transport/HttpTransport';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { CacheDownloadQueue } from './CacheDownloadQueue';
import { MediaCacheDisk } from './MediaCacheDisk';
import { MediaCacheScope } from './MediaCacheScope';
import { SongCacheSettingsStore } from './SongCacheSettingsStore';
import { SongCacheStore } from './SongCacheStore';
import { MIN_CACHED_AUDIO_BYTES } from './SongCacheTypes';
import { SongCacheWriter } from './SongCacheWriter';

const MAX_DOWNLOAD_ATTEMPTS: number = 2;

interface SongDownload {
  id: string;
  token: CancelToken;
  manual: boolean;
}

export class SongCacheSession {
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue();
  private readonly manualRequests: Set<string> = new Set();
  private readonly settings: SongCacheSettingsStore = SongCacheSettingsStore.getInstance();
  private readonly unsubscribeNetwork: () => void;
  private readonly unsubscribeMode: () => void;
  private activeDownload: SongDownload | null = null;
  private pinnedId: string = '';
  private closed: boolean = false;
  private ready: boolean = false;
  private readonly loading: Promise<void>;

  constructor(scope: MediaCacheScope) {
    this.scope = scope;
    this.disk = new MediaCacheDisk(`${scope.directory}/audio`, '.mp3', MIN_CACHED_AUDIO_BYTES);
    this.loading = this.disk.load();
    this.unsubscribeNetwork = EndpointRouter.subscribeNetworkType((): void => this.checkActiveDownload());
    this.unsubscribeMode = this.settings.subscribeAutoCacheMode((): void => this.checkActiveDownload());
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
  }

  resolve(id: string, touch: boolean): string | null {
    return this.disk.resolve(id, touch);
  }

  pin(id: string): void {
    this.pinnedId = id;
    this.disk.touch(id);
  }

  cancelAutomatic(id: string): void {
    if (this.activeDownload?.id === id && !this.activeDownload.manual) {
      this.activeDownload.token.cancel();
    }
    if (!this.manualRequests.has(id)) {
      this.queue.remove(id);
    }
  }

  enqueue(id: string, manual: boolean): void {
    if (id.length === 0 || (!manual && !this.canAutoDownload()) || this.resolve(id, false) !== null) {
      return;
    }
    const active: SongDownload | null = this.activeDownload;
    if (active?.id === id && !active.token.isCancelled) {
      active.manual = active.manual || manual;
      return;
    }
    if (manual) {
      this.manualRequests.add(id);
    }
    if (!this.queue.enqueue(id)) {
      return;
    }
    void this.queue.process(async (next: string): Promise<void> => {
      const requested: boolean = this.manualRequests.delete(next);
      if (this.isReady() && (requested || this.canAutoDownload()) && this.resolve(next, false) === null) {
        await this.download(next, requested);
      }
    });
  }

  async remove(id: string): Promise<void> {
    if (this.activeDownload?.id === id) {
      this.activeDownload.token.cancel();
    }
    this.queue.remove(id);
    this.manualRequests.delete(id);
    this.disk.remove(id);
    await this.disk.flush();
    this.publishUsage();
  }

  async evictIfNeeded(): Promise<void> {
    const limit: number = this.settings.getLimitBytes();
    if (this.disk.evict(limit, this.pinnedId).length > 0) {
      await this.disk.flush();
    }
    this.publishUsage();
  }

  async release(): Promise<void> {
    this.closed = true;
    this.unsubscribeNetwork();
    this.unsubscribeMode();
    this.activeDownload?.token.cancel();
    this.manualRequests.clear();
    await this.queue.clear();
    await this.loading;
    await this.disk.flush();
  }

  private publishUsage(): void {
    if (this.isReady()) {
      SongCacheStore.publishUsedBytes(this.disk.getUsedBytes());
    }
  }

  private canAutoDownload(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(this.settings.getAutoCacheMode(), EndpointRouter.getNetworkType());
  }

  private checkActiveDownload(): void {
    const active: SongDownload | null = this.activeDownload;
    if (active !== null && !active.manual && !this.canAutoDownload()) {
      active.token.cancel();
    }
  }

  private canContinue(download: SongDownload): boolean {
    return this.isReady() && !download.token.isCancelled && (download.manual || this.canAutoDownload());
  }

  private async download(id: string, manual: boolean): Promise<void> {
    const token: CancelToken = new CancelToken();
    const name: string = this.disk.fileName(id);
    const path: string = this.disk.path(name);
    const download: SongDownload = { id, token, manual };
    this.activeDownload = download;
    let endpoint: EndpointType = this.scope.auth.activeEndpoint;
    try {
      for (let attempt: number = 1; attempt <= MAX_DOWNLOAD_ATTEMPTS && this.canContinue(download); attempt++) {
        let size: number;
        try {
          const url: string = AuthContext.buildMediaUrl('stream', ['id', id], this.scope.auth, endpoint);
          size = await SongCacheWriter.streamToFile(url, path, token);
        } catch (err) {
          if (!this.canContinue(download)) {
            return;
          }
          const error: Error = err as Error;
          Logger.warn('SongCache', `download ${id} via ${endpoint} failed: ${error.message}`);
          if (!HttpTransport.isRetryableStreamError(error)) {
            return;
          }
          endpoint = 'remote';
          continue;
        }
        if (!this.canContinue(download)) {
          CacheFileUtil.removeIfExists(path);
        } else {
          this.disk.record(id, name, size);
          this.disk.evict(this.settings.getLimitBytes(), this.pinnedId);
          await this.disk.flush();
          this.publishUsage();
        }
        return;
      }
    } finally {
      this.activeDownload = null;
    }
  }
}
