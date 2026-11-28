import { CacheDownloadQueue } from '../cache/CacheDownloadQueue';
import { CoverCacheStore } from '../cache/CoverCacheStore';
import { MediaCacheScope } from '../cache/MediaCacheScope';
import { Logger } from '../common/Logger';
import { EndpointRouter } from '../network/routing/EndpointRouter';
import { encodeCoverSource } from './CoverImageDownload';

const COVER_DOWNLOAD_CONCURRENCY: number = 3;

interface BufferedCover {
  content: ArrayBuffer;
  source: string;
}

interface VisibleCoverRequest {
  observers: number;
  requested: boolean;
}

/** Owns in-memory display data and download slots for one account. */
export class CoverDisplaySources {
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue(COVER_DOWNLOAD_CONCURRENCY);
  private readonly visible: Map<string, VisibleCoverRequest> = new Map();
  private readonly buffered: Map<string, BufferedCover> = new Map();
  private readonly scope: MediaCacheScope;
  private readonly requestCover: (id: string) => Promise<void>;
  private readonly refreshPlayback: () => void;
  private readonly unsubscribeNetwork: () => void;
  private readonly unsubscribeEndpoint: () => void;
  private refreshQueued: boolean = false;
  private revision: number = 0;

  constructor(scope: MediaCacheScope, requestCover: (id: string) => Promise<void>, refreshPlayback: () => void) {
    this.scope = scope;
    this.requestCover = requestCover;
    this.refreshPlayback = refreshPlayback;
    this.unsubscribeNetwork = EndpointRouter.subscribeDefaultNetwork((): void => this.scheduleRefresh());
    this.unsubscribeEndpoint = EndpointRouter.subscribe((): void => this.scheduleRefresh());
  }

  get networkRevision(): number { return this.revision; }

  retain(id: string): () => void {
    const entry: VisibleCoverRequest = this.visible.get(id) ?? { observers: 0, requested: false };
    entry.observers++;
    this.visible.set(id, entry);
    let attached: boolean = true;
    return (): void => {
      if (!attached) {
        return;
      }
      attached = false;
      entry.observers--;
      if (entry.observers === 0 && this.visible.get(id) === entry) {
        this.visible.delete(id);
        this.queue.remove(id);
      }
    };
  }

  hasObservers(id: string): boolean {
    return this.visible.has(id);
  }

  resolve(id: string): string | undefined {
    return this.buffered.get(id)?.source;
  }

  content(id: string): ArrayBuffer | undefined {
    return this.buffered.get(id)?.content;
  }

  requestVisible(id: string): void {
    const entry: VisibleCoverRequest | undefined = this.visible.get(id);
    if (entry !== undefined && !entry.requested) {
      entry.requested = true;
      if (this.queue.enqueue(id)) {
        void this.queue.process(this.requestCover);
      }
    }
  }

  async bufferDownload(id: string, content: ArrayBuffer, mimeType: string, canKeep: () => boolean): Promise<void> {
    if (canKeep()) {
      try {
        const source: string | undefined = await encodeCoverSource(content, mimeType);
        if (source !== undefined && canKeep()) {
          this.buffered.set(id, { content, source });
        }
      } catch (err) {
        Logger.warn('CoverCache', `prepare visible cover failed ${id}: ${(err as Error).message}`);
      }
    }
  }

  discardUnobserved(id: string): void {
    this.buffered.delete(id);
  }

  async clear(): Promise<void> {
    this.unsubscribeNetwork();
    this.unsubscribeEndpoint();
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
        this.refreshPlayback();
      }
    });
  }

  private refreshMissing(): void {
    this.revision++;
    this.visible.forEach((entry: VisibleCoverRequest, id: string): void => {
      if (!this.buffered.has(id)) {
        entry.requested = false;
        CoverCacheStore.publishCover(id);
      }
    });
  }
}
