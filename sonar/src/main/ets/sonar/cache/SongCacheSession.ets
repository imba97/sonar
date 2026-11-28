import { Song } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { CacheDownloadQueue } from './CacheDownloadQueue';
import { ManualDownload, ManualSongDownloads } from './ManualSongDownloads';
import { MediaCacheDisk, MediaCacheRecordResult } from './MediaCacheDisk';
import { MediaCacheScope } from './MediaCacheScope';
import { OfflineSongCatalog } from './MediaCacheSnapshot';
import { SongCacheDownload } from './SongCacheDownload';
import { SongCacheSettingsStore } from './SongCacheSettingsStore';
import { SongCacheStore } from './SongCacheStore';
import { MIN_CACHED_AUDIO_BYTES, SongCacheRemoval, SongCacheStatus, SongDownloadOutcome, SongDownloadRequest }
  from './SongCacheTypes';

export class SongCacheSession {
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue();
  private readonly manualRequests: ManualSongDownloads = new ManualSongDownloads();
  private readonly settings: SongCacheSettingsStore = SongCacheSettingsStore.getInstance();
  private readonly unsubscribeNetwork: () => void;
  private readonly unsubscribeMode: () => void;
  private activeDownload: SongCacheDownload | null = null;
  private pinnedId: string = '';
  private closed: boolean = false;
  private ready: boolean = false;
  private readonly loading: Promise<boolean>;

  constructor(scope: MediaCacheScope) {
    this.scope = scope;
    this.disk = new MediaCacheDisk(`${scope.directory}/audio`, '.mp3', MIN_CACHED_AUDIO_BYTES, scope.offlineDirectory);
    this.loading = this.disk.load();
    this.unsubscribeNetwork = EndpointRouter.subscribeDefaultNetwork((): void => this.checkActiveDownload());
    this.unsubscribeMode = this.settings.subscribeAutoCacheMode((): void => this.checkActiveDownload());
  }

  isReady(): boolean {
    return this.ready && !this.closed && this.scope.isCurrent();
  }

  async initialize(): Promise<void> {
    this.ready = await this.loading;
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
    const status: SongCacheStatus =
      this.disk.isSavingOffline(id) ? 'saving' : this.manualRequests.status(id, this.runningDownload(id));
    if (status !== 'none' || this.resolve(id, false) === null) {
      return status;
    }
    return this.disk.isKeptOffline(id) ? 'saved' : 'cached';
  }

  get offlineCatalog(): OfflineSongCatalog {
    return this.disk;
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

  requestDownload(song: Song): SongDownloadRequest {
    if (song.id.length === 0 || !this.isReady()) {
      return { state: 'unavailable' };
    }
    const active: SongCacheDownload | null = this.runningDownload(song.id);
    if (active?.manual || this.manualRequests.has(song.id) || this.disk.isSavingOffline(song.id)) {
      return { state: 'inProgress' };
    }
    if (this.resolve(song.id, false) !== null) {
      return { state: 'cached', completion: this.keepOffline(song) };
    }
    const request: ManualDownload = ManualSongDownloads.create(song);
    if (active !== null) {
      active.manual = request;
    } else {
      this.manualRequests.enqueue(song.id, request);
      this.schedule(song.id, true);
      this.yieldAutomaticDownload();
    }
    this.publishDownloadState(song.id);
    return { state: 'queued', completion: request.completion };
  }

  cancelManualDownload(id: string, taskId?: number): boolean {
    const result = this.manualRequests.cancel(id, this.runningDownload(id), taskId);
    if (result === 'none') {
      return false;
    }
    if (result === 'queued') {
      this.queue.remove(id);
    }
    this.publishDownloadState(id);
    return true;
  }

  private publishDownloadState(id: string, manual: boolean = true): void {
    if (manual && this.isReady()) {
      this.manualRequests.publish(this.activeDownload);
    }
    SongCacheStore.publishSong(id);
  }

  private runningDownload(id: string): SongCacheDownload | null {
    const active: SongCacheDownload | null = this.activeDownload;
    return active?.id === id && !active.token.isCancelled ? active : null;
  }

  private schedule(id: string, prioritize: boolean = false): void {
    if (this.queue.enqueue(id, prioritize)) {
      void this.queue.process((next: string): Promise<void> => this.process(next));
    }
  }

  private yieldAutomaticDownload(): void {
    const active: SongCacheDownload | null = this.activeDownload;
    if (active !== null && active.manual === null && !active.token.isCancelled && !active.committing) {
      active.token.cancel();
      if (this.canAutoDownload()) {
        this.schedule(active.id);
      }
    }
  }

  private async process(id: string): Promise<void> {
    const manual: ManualDownload | null = this.manualRequests.take(id);
    if (!this.isReady()) {
      manual?.settle('cancelled');
    } else if (this.resolve(id, false) !== null) {
      this.publishDownloadState(id, manual !== null);
      if (manual !== null) {
        manual.settle(await this.keepOffline(manual.song));
      }
    } else if (manual !== null || this.canAutoDownload()) {
      const available: number = this.disk.availableFor(id, this.settings.getLimitBytes(), this.pinnedId);
      const download: SongCacheDownload = new SongCacheDownload(id, manual, available);
      this.activeDownload = download;
      if (manual !== null) {
        this.publishDownloadState(id);
      }
      let outcome: SongDownloadOutcome = 'failed';
      try {
        outcome = await this.download(download);
      } finally {
        this.activeDownload = null;
        download.manual?.settle(outcome);
        this.publishDownloadState(id, download.manual !== null);
      }
    }
  }

  private async keepOffline(song: Song): Promise<SongDownloadOutcome> {
    const completion: Promise<boolean> = this.disk.keepOffline(song);
    this.updateDownloadLimit();
    SongCacheStore.publishSong(song.id);
    const saved: boolean = await completion;
    this.updateDownloadLimit();
    this.publishUsage([song.id]);
    return this.isReady() ? (saved ? 'completed' : 'saveFailed') : 'cancelled';
  }

  async remove(id: string, userRequested: boolean = false): Promise<SongCacheRemoval> {
    const cached: boolean = this.disk.hasEntry(id);
    if (userRequested && (!cached || id === this.pinnedId)) {
      return cached ? 'inUse' : 'missing';
    }
    const active: SongCacheDownload | null = this.runningDownload(id);
    active?.token.cancel();
    this.queue.remove(id);
    const queued: ManualDownload | null = this.manualRequests.take(id);
    queued?.settle('cancelled');
    if (this.isReady() && (queued !== null || active?.manual != null)) {
      this.manualRequests.publish(this.activeDownload);
    }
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
    this.manualRequests.cancelQueued();
    await this.queue.clear();
    await this.loading;
    this.disk.evict(this.settings.getLimitBytes(), '');
    await this.disk.close();
  }

  private publishUsage(changed: string[]): void {
    if (this.isReady()) {
      SongCacheStore.publishUsage(this.disk, changed);
    }
  }

  private canAutoDownload(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(this.settings.getAutoCacheMode(), EndpointRouter.getNetworkType());
  }

  private checkActiveDownload(): void {
    const active: SongCacheDownload | null = this.activeDownload;
    if (active !== null && active.manual === null && !this.canAutoDownload()) {
      active.token.cancel();
    }
  }

  private canContinue(download: SongCacheDownload): boolean {
    return this.isReady() && !download.token.isCancelled && (download.manual !== null || this.canAutoDownload());
  }

  private updateDownloadLimit(): void {
    const download: SongCacheDownload | null = this.activeDownload;
    if (download !== null && !download.committing) {
      download.updateLimit(this.disk.availableFor(download.id, this.settings.getLimitBytes(), this.pinnedId));
    }
  }

  private async download(download: SongCacheDownload): Promise<SongDownloadOutcome> {
    const id: string = download.id;
    const name: string = this.disk.fileName(id);
    const path: string = this.disk.path(name);
    const result: number | SongDownloadOutcome = await download.fetch(this.scope.auth, path,
      (): boolean => this.canContinue(download));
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
    if (download.manual !== null) {
      this.publishDownloadState(id);
    }
    const stored: MediaCacheRecordResult =
      await this.disk.storeWithinLimit(id, name, result, limit, this.pinnedId, download.manual?.song);
    this.publishUsage(stored.evicted);
    if (!this.isReady() || download.token.isCancelled) {
      return 'cancelled';
    }
    return stored.evicted.includes(id) ? 'cacheFull' : (stored.offlineSaveFailed ? 'saveFailed' : 'completed');
  }
}
