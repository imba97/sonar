import { CacheFileUtil } from '../common/CacheFileUtil';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { CacheDownloadQueue } from './CacheDownloadQueue';
import { MediaCacheDisk } from './MediaCacheDisk';
import { MediaCacheScope } from './MediaCacheScope';
import { SongCacheSettingsStore } from './SongCacheSettingsStore';
import { SongCacheStore } from './SongCacheStore';
import { MIN_CACHED_AUDIO_BYTES, SongCacheRemoval, SongCacheStatus, SongDownloadOutcome, SongDownloadRequest }
  from './SongCacheTypes';
import { SongCacheTransferControl, SongCacheWriter } from './SongCacheWriter';

interface SongDownload {
  id: string;
  token: CancelToken;
  control: SongCacheTransferControl;
  manual: ManualDownload | null;
  committing: boolean;
}

interface ManualDownload {
  settle: (outcome: SongDownloadOutcome) => void;
}

export class SongCacheSession {
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue();
  private readonly manualRequests: Map<string, ManualDownload> = new Map();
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
    this.unsubscribeNetwork = EndpointRouter.subscribeDefaultNetwork((): void => this.checkActiveDownload());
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
    const previousBytes: number = this.disk.getUsedBytes();
    const path: string | null = this.disk.resolve(id, touch);
    if (path === null && this.disk.getUsedBytes() !== previousBytes) {
      this.updateDownloadLimit();
      void Promise.resolve().then((): void => this.publishUsage([id]));
    }
    return path;
  }

  getStatus(id: string): SongCacheStatus {
    if (this.runningDownload(id)?.manual) {
      return 'downloading';
    }
    if (this.manualRequests.has(id)) {
      return 'queued';
    }
    return this.resolve(id, false) === null ? 'none' : 'cached';
  }

  pin(id: string): void {
    const released: boolean = this.pinnedId.length > 0 && this.pinnedId !== id;
    this.pinnedId = id;
    this.disk.touch(id);
    if (released && this.disk.getUsedBytes() > this.settings.getLimitBytes()) {
      void this.evictIfNeeded();
      return;
    }
    this.updateDownloadLimit();
  }

  cancelAutomatic(id: string): void {
    if (this.activeDownload?.id === id && this.activeDownload.manual === null) {
      this.activeDownload.token.cancel();
    }
    if (!this.manualRequests.has(id)) {
      this.queue.remove(id);
    }
  }

  enqueueAutomatic(id: string): void {
    if (id.length === 0 || !this.canAutoDownload() || this.runningDownload(id) !== null ||
      this.resolve(id, false) !== null) {
      return;
    }
    this.schedule(id);
  }

  requestDownload(id: string): SongDownloadRequest {
    if (id.length === 0 || !this.isReady()) {
      return { state: 'unavailable' };
    }
    if (this.resolve(id, false) !== null) {
      return { state: 'cached' };
    }
    const active: SongDownload | null = this.runningDownload(id);
    if (active?.manual || this.manualRequests.has(id)) {
      return { state: 'inProgress' };
    }
    let settle: (outcome: SongDownloadOutcome) => void = (): void => {};
    const completion: Promise<SongDownloadOutcome> = new Promise((resolve) => { settle = resolve; });
    const request: ManualDownload = { settle };
    if (active !== null) {
      active.manual = request;
    } else {
      this.manualRequests.set(id, request);
      this.schedule(id, true);
      this.yieldAutomaticDownload();
    }
    SongCacheStore.publishSong(id);
    return { state: 'queued', completion };
  }

  cancelManualDownload(id: string): boolean {
    const queued: ManualDownload | undefined = this.manualRequests.get(id);
    if (queued !== undefined) {
      this.manualRequests.delete(id);
      this.queue.remove(id);
      queued.settle('cancelled');
    } else {
      const active: SongDownload | null = this.runningDownload(id);
      if (active === null || active.manual === null || active.committing) {
        return false;
      }
      active.token.cancel();
    }
    SongCacheStore.publishSong(id);
    return true;
  }

  private runningDownload(id: string): SongDownload | null {
    const active: SongDownload | null = this.activeDownload;
    return active?.id === id && !active.token.isCancelled ? active : null;
  }

  private schedule(id: string, prioritize: boolean = false): void {
    if (this.queue.enqueue(id, prioritize)) {
      void this.queue.process((next: string): Promise<void> => this.process(next));
    }
  }

  private yieldAutomaticDownload(): void {
    const active: SongDownload | null = this.activeDownload;
    if (active !== null && active.manual === null && !active.token.isCancelled && !active.committing) {
      active.token.cancel();
      if (this.canAutoDownload()) {
        this.schedule(active.id);
      }
    }
  }

  private async process(id: string): Promise<void> {
    const manual: ManualDownload | null = this.manualRequests.get(id) ?? null;
    this.manualRequests.delete(id);
    if (!this.isReady()) {
      manual?.settle('cancelled');
    } else if (this.resolve(id, false) !== null) {
      manual?.settle('completed');
      SongCacheStore.publishSong(id);
    } else if (manual !== null || this.canAutoDownload()) {
      const control: SongCacheTransferControl = new SongCacheTransferControl(
        this.disk.availableFor(id, this.settings.getLimitBytes(), this.pinnedId));
      const download: SongDownload = { id, token: new CancelToken(), control, manual, committing: false };
      this.activeDownload = download;
      if (manual !== null) {
        SongCacheStore.publishSong(id);
      }
      let outcome: SongDownloadOutcome = 'failed';
      try {
        outcome = await this.download(download);
      } finally {
        this.activeDownload = null;
        download.manual?.settle(outcome);
        SongCacheStore.publishSong(id);
      }
    }
  }

  async remove(id: string, userRequested: boolean = false): Promise<SongCacheRemoval> {
    const cached: boolean = this.disk.hasEntry(id);
    if (userRequested && (!cached || id === this.pinnedId)) {
      return cached ? 'inUse' : 'missing';
    }
    if (this.activeDownload?.id === id) {
      this.activeDownload.token.cancel();
    }
    this.queue.remove(id);
    this.manualRequests.get(id)?.settle('cancelled');
    this.manualRequests.delete(id);
    const outcome: SongCacheRemoval = cached ? (this.disk.remove(id) ? 'removed' : 'failed') : 'missing';
    this.updateDownloadLimit();
    this.publishUsage([id]);
    await this.disk.flush();
    return this.isReady() ? outcome : 'unavailable';
  }

  async evictIfNeeded(): Promise<void> {
    this.updateDownloadLimit();
    const limit: number = this.settings.getLimitBytes();
    const evicted: string[] = this.disk.evict(limit, this.pinnedId);
    if (evicted.length > 0) {
      await this.disk.flush();
    }
    this.publishUsage(evicted);
  }

  async release(): Promise<void> {
    this.closed = true;
    this.unsubscribeNetwork();
    this.unsubscribeMode();
    this.activeDownload?.token.cancel();
    for (const request of this.manualRequests.values()) {
      request.settle('cancelled');
    }
    this.manualRequests.clear();
    await this.queue.clear();
    await this.loading;
    this.disk.evict(this.settings.getLimitBytes(), '');
    await this.disk.close();
  }

  private publishUsage(changed: string[]): void {
    if (this.isReady()) {
      SongCacheStore.publishUsedBytes(this.disk.getUsedBytes());
      for (const id of changed) {
        SongCacheStore.publishSong(id);
      }
    }
  }

  private canAutoDownload(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(this.settings.getAutoCacheMode(), EndpointRouter.getNetworkType());
  }

  private checkActiveDownload(): void {
    const active: SongDownload | null = this.activeDownload;
    if (active !== null && active.manual === null && !this.canAutoDownload()) {
      active.token.cancel();
    }
  }

  private canContinue(download: SongDownload): boolean {
    return this.isReady() && !download.token.isCancelled && (download.manual !== null || this.canAutoDownload());
  }

  private updateDownloadLimit(): void {
    const download: SongDownload | null = this.activeDownload;
    if (download !== null && !download.committing) {
      download.control.updateLimit(this.disk.availableFor(download.id, this.settings.getLimitBytes(), this.pinnedId));
    }
  }

  private async download(download: SongDownload): Promise<SongDownloadOutcome> {
    const id: string = download.id;
    const name: string = this.disk.fileName(id);
    const path: string = this.disk.path(name);
    const result: number | SongDownloadOutcome = await SongCacheWriter.download(
      this.scope.auth, id, path, download.token, download.control, (): boolean => this.canContinue(download));
    if (typeof result !== 'number') {
      return result;
    }
    if (!this.canContinue(download)) {
      CacheFileUtil.removeIfExists(path);
      return 'cancelled';
    }
    const limit: number = this.settings.getLimitBytes();
    if (result > this.disk.availableFor(id, limit, this.pinnedId)) {
      CacheFileUtil.removeIfExists(path);
      return 'cacheFull';
    }
    download.committing = true;
    this.disk.record(id, name, result);
    const evicted: string[] = this.disk.evict(limit, this.pinnedId);
    await this.disk.flush();
    this.publishUsage(evicted);
    if (!this.isReady() || download.token.isCancelled) {
      return 'cancelled';
    }
    return evicted.includes(id) ? 'cacheFull' : 'completed';
  }
}
