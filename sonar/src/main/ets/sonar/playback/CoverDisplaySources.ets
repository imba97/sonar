import { CacheDownloadQueue } from '../cache/CacheDownloadQueue';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { Logger } from '../common/Logger';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { CancelToken } from '../network/transport/CancelToken';
import { COVER_REQUEST_SIZE, downloadCoverImage, encodeCoverSource, readCoverMimeType } from './CoverImageDownload';

const COVER_DOWNLOAD_CONCURRENCY: number = 3;
const DISK_REQUEST_PREFIX: string = 'disk:';

interface BufferedCover {
  content: ArrayBuffer;
  source: string;
}

interface VisibleCover {
  id: string;
  size: number;
  observers: number;
  token: CancelToken;
  requested: boolean;
  loading: boolean;
  source?: string;
  playbackContent?: ArrayBuffer;
}

/** Owns in-memory display data and download slots for one account. */
export class CoverDisplaySources {
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue(COVER_DOWNLOAD_CONCURRENCY);
  private readonly visible: Map<string, VisibleCover> = new Map();
  private readonly buffered: Map<string, BufferedCover> = new Map();
  private readonly scope: MediaCacheScope;
  private readonly downloadToCache: (id: string) => Promise<void>;
  private readonly unsubscribeNetwork: () => void;
  private readonly unsubscribeEndpoint: () => void;
  private refreshQueued: boolean = false;
  private revision: number = 0;

  constructor(scope: MediaCacheScope, downloadToCache: (id: string) => Promise<void>) {
    this.scope = scope;
    this.downloadToCache = downloadToCache;
    this.unsubscribeNetwork = EndpointRouter.subscribeDefaultNetwork((): void => this.scheduleRefresh());
    this.unsubscribeEndpoint = EndpointRouter.subscribe((): void => this.scheduleRefresh());
  }

  get networkRevision(): number { return this.revision; }

  retain(id: string, size: number): () => void {
    const key: string = this.visibleKey(id, size);
    const entry: VisibleCover = this.visible.get(key) ??
      { id, size, observers: 0, token: new CancelToken(), requested: false, loading: false };
    entry.observers++;
    this.visible.set(key, entry);
    let attached: boolean = true;
    return (): void => {
      if (!attached) {
        return;
      }
      attached = false;
      entry.observers--;
      if (entry.observers === 0 && this.visible.get(key) === entry) {
        this.visible.delete(key);
        this.queue.remove(key);
        entry.token.cancel();
      }
    };
  }

  resolve(id: string, size: number): string | undefined {
    return this.buffered.get(id)?.source ?? this.visible.get(this.visibleKey(id, size))?.source;
  }

  contentForPlayback(id: string): ArrayBuffer | undefined {
    return this.buffered.get(id)?.content ?? this.visible.get(this.visibleKey(id, COVER_REQUEST_SIZE))?.playbackContent;
  }

  requestCached(id: string): void {
    this.enqueue(DISK_REQUEST_PREFIX + id);
  }

  requestVisible(id: string, size: number): void {
    const key: string = this.visibleKey(id, size);
    const entry: VisibleCover | undefined = this.visible.get(key);
    if (entry !== undefined && !entry.requested) {
      entry.requested = true;
      this.enqueue(key);
    }
  }

  async bufferDownload(id: string, content: ArrayBuffer, mimeType: string, token: CancelToken): Promise<void> {
    if (this.canBuffer(id, token)) {
      try {
        const source: string | undefined = await encodeCoverSource(content, mimeType);
        if (source !== undefined && this.canBuffer(id, token)) {
          this.buffered.set(id, { content, source });
        }
      } catch (err) {
        Logger.warn('CoverCache', `prepare visible cover failed ${id}: ${(err as Error).message}`);
      }
    }
  }

  discardUnobserved(id: string): void {
    this.buffered.delete(id);
    this.queue.remove(DISK_REQUEST_PREFIX + id);
  }

  async clear(): Promise<void> {
    this.unsubscribeNetwork();
    this.unsubscribeEndpoint();
    for (const entry of this.visible.values()) {
      entry.token.cancel();
    }
    this.visible.clear();
    this.buffered.clear();
    await this.queue.clear();
  }

  private scheduleRefresh(): void {
    if (this.refreshQueued) {
      return;
    }
    this.refreshQueued = true;
    // A default network change can also switch the server endpoint.
    void Promise.resolve().then((): void => {
      this.refreshQueued = false;
      if (this.scope.isCurrent() && EndpointRouter.getNetworkType() !== 'none') {
        this.refreshMissing();
      }
    });
  }

  private refreshMissing(): void {
    this.revision++;
    const ids: Set<string> = new Set<string>();
    for (const entry of this.visible.values()) {
      if (!entry.loading && entry.source === undefined && !this.buffered.has(entry.id)) {
        entry.requested = false;
        ids.add(entry.id);
      }
    }
    for (const id of ids) {
      CoverCacheStore.publishCover(id);
    }
  }

  private canBuffer(id: string, token: CancelToken): boolean {
    return !token.isCancelled && this.scope.isCurrent() && CoverCacheStore.hasCoverObservers(id);
  }

  private visibleKey(id: string, size: number): string {
    return JSON.stringify([id, size]);
  }

  private enqueue(key: string): void {
    if (this.queue.enqueue(key)) {
      void this.queue.process((next: string): Promise<void> => next.startsWith(DISK_REQUEST_PREFIX) ?
        this.downloadToCache(next.slice(DISK_REQUEST_PREFIX.length)) : this.loadVisible(next));
    }
  }

  private async loadVisible(key: string): Promise<void> {
    const entry: VisibleCover | undefined = this.visible.get(key);
    if (entry === undefined || !this.scope.isCurrent()) {
      return;
    }
    const revision: number = this.revision;
    entry.loading = true;
    try {
      const content: ArrayBuffer = await downloadCoverImage(entry.id, this.scope.auth, entry.token, entry.size);
      if (entry.token.isCancelled || !this.scope.isCurrent()) {
        return;
      }
      const mimeType: string | null = await readCoverMimeType(content);
      if (mimeType === null || entry.token.isCancelled || !this.scope.isCurrent()) {
        return;
      }
      const source: string | undefined = await encodeCoverSource(content, mimeType);
      if (source !== undefined && !entry.token.isCancelled && this.scope.isCurrent()) {
        entry.source = source;
        entry.playbackContent = entry.size === COVER_REQUEST_SIZE ? content : undefined;
        CoverCacheStore.publishCover(entry.id);
      }
    } catch (err) {
      if (!entry.token.isCancelled && this.scope.isCurrent()) {
        Logger.warn('CoverCache', `load displayed cover failed ${entry.id}: ${(err as Error).message}`);
      }
    } finally {
      entry.loading = false;
      if (revision !== this.revision && entry.source === undefined && !entry.token.isCancelled && this.scope.isCurrent()) {
        entry.requested = false;
        CoverCacheStore.publishCover(entry.id);
      }
    }
  }
}
