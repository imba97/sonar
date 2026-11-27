import { common } from '@kit.AbilityKit';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { AuthContext } from '../network/auth/AuthContext';
import { CancelToken } from '../network/transport/CancelToken';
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
}

class SongCacheSession {
  readonly scope: MediaCacheScope;
  private readonly disk: MediaCacheDisk;
  private readonly queue: CacheDownloadQueue = new CacheDownloadQueue();
  private activeDownload: SongDownload | null = null;
  private pinnedId: string = '';
  private closed: boolean = false;
  private ready: boolean = false;
  private readonly loading: Promise<void>;

  constructor(scope: MediaCacheScope) {
    this.scope = scope;
    this.disk = new MediaCacheDisk(`${scope.directory}/audio`, '.mp3', MIN_CACHED_AUDIO_BYTES);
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
  }

  resolve(id: string, touch: boolean): string | null {
    return this.disk.resolve(id, touch);
  }

  pin(id: string): void {
    this.pinnedId = id;
    this.disk.touch(id);
  }

  cancel(id?: string): void {
    if (id === undefined || id.length === 0 || this.activeDownload?.id === id) {
      this.activeDownload?.token.cancel();
    }
    if (id !== undefined) {
      this.queue.remove(id);
    }
  }

  enqueue(id: string): void {
    if (id.length === 0 || this.activeDownload?.id === id || this.resolve(id, false) !== null ||
      !this.queue.enqueue(id)) {
      return;
    }
    void this.queue.process(async (next: string): Promise<void> => {
      if (this.isReady() && this.resolve(next, false) === null) {
        await this.download(next);
      }
    });
  }

  async remove(id: string): Promise<void> {
    this.cancel(id);
    this.disk.remove(id);
    await this.disk.flush();
    this.publishUsage();
  }

  async evictIfNeeded(): Promise<void> {
    const limit: number = SongCacheSettingsStore.getInstance().getLimitBytes();
    if (this.disk.evict(limit, this.pinnedId).length > 0) {
      await this.disk.flush();
    }
    this.publishUsage();
  }

  async release(): Promise<void> {
    this.closed = true;
    this.cancel();
    await this.queue.clear();
    await this.loading;
    await this.disk.flush();
  }

  private publishUsage(): void {
    if (this.isReady()) {
      SongCacheStore.publishUsedBytes(this.disk.getUsedBytes());
    }
  }

  private async download(id: string): Promise<void> {
    const token: CancelToken = new CancelToken();
    const name: string = this.disk.fileName(id);
    const path: string = this.disk.path(name);
    this.activeDownload = { id: id, token: token };
    try {
      for (let attempt: number = 1; attempt <= MAX_DOWNLOAD_ATTEMPTS && this.isReady(); attempt++) {
        if (token.isCancelled) {
          return;
        }
        let size: number;
        try {
          const url: string = AuthContext.buildMediaUrl('stream', ['id', id], this.scope.auth);
          size = await SongCacheWriter.streamToFile(url, path, token);
        } catch (err) {
          if (!token.isCancelled && this.isReady()) {
            Logger.warn('SongCache', `download ${id} attempt ${attempt} failed: ${(err as Error).message}`);
          }
          continue;
        }
        if (token.isCancelled || !this.isReady()) {
          CacheFileUtil.removeIfExists(path);
        } else {
          this.disk.record(id, name, size);
          this.disk.evict(SongCacheSettingsStore.getInstance().getLimitBytes(), this.pinnedId);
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

export class SongCache {
  private static context: common.UIAbilityContext | null = null;
  private static session: SongCacheSession | null = null;
  private static releaseTask: Promise<void> | null = null;

  static setContext(context: common.UIAbilityContext): void {
    SongCache.context = context;
  }

  static async init(): Promise<void> {
    if (SongCache.context !== null) {
      const settings: SongCacheSettingsStore = SongCacheSettingsStore.getInstance();
      await settings.init(SongCache.context);
      SongCacheStore.publishLimitGb(settings.getLimitGb());
      SongCacheStore.publishAutoCacheMode(settings.getAutoCacheMode());
    }
  }

  static async activate(scope: MediaCacheScope): Promise<void> {
    if (SongCache.session?.scope.auth === scope.auth) {
      return;
    }
    await SongCache.release();
    await SongCache.init();
    if (scope.isCurrent()) {
      const session: SongCacheSession = new SongCacheSession(scope);
      SongCache.session = session;
      await session.initialize();
    }
  }

  static async release(): Promise<void> {
    if (SongCache.releaseTask !== null) {
      await SongCache.releaseTask;
      return;
    }
    const session: SongCacheSession | null = SongCache.session;
    if (session === null) {
      return;
    }
    SongCache.session = null;
    SongCacheStore.publishUsedBytes(0);
    SongCache.releaseTask = session.release();
    try {
      await SongCache.releaseTask;
    } finally {
      SongCache.releaseTask = null;
    }
  }

  private static current(): SongCacheSession | null {
    const session: SongCacheSession | null = SongCache.session;
    return session !== null && session.isReady() ? session : null;
  }

  static resolveLocalPath(id: string): string | null {
    return SongCache.current()?.resolve(id, true) ?? null;
  }

  static isComplete(id: string): boolean {
    return SongCache.current()?.resolve(id, false) != null;
  }

  static shouldAutoCacheNow(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(SongCacheSettingsStore.getInstance().getAutoCacheMode());
  }

  static pin(id: string): void {
    SongCache.current()?.pin(id);
  }

  static unpin(): void {
    SongCache.current()?.pin('');
  }

  static cancelActiveDownload(id?: string): void {
    SongCache.current()?.cancel(id);
  }

  static async enqueueDownload(id: string): Promise<void> {
    SongCache.current()?.enqueue(id);
  }

  static async removeEntry(id: string): Promise<void> {
    await SongCache.current()?.remove(id);
  }

  static async evictIfNeeded(): Promise<void> {
    await SongCache.current()?.evictIfNeeded();
  }

  static shouldInvalidateLocalCache(path: string, err: Error): boolean {
    if (CacheFileUtil.fileSize(path) < MIN_CACHED_AUDIO_BYTES) {
      return true;
    }
    const message: string = err.message.toLowerCase();
    return message.includes('no such file') || message.includes('not found') || message.includes('invalid fd') ||
      message.includes('corrupt') || message.includes('unsupported') || message.includes('format');
  }
}
