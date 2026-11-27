import { common } from '@kit.AbilityKit';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { Logger } from '../common/Logger';
import { AuthContext } from '../network/auth/AuthContext';
import { CancelToken } from '../network/transport/CancelToken';
import { CacheAutoModeUtil } from './CacheAutoModeUtil';
import { CacheDownloadQueue } from './CacheDownloadQueue';
import { CacheEvictionUtil } from './CacheEvictionUtil';
import { CachePersistScheduler } from './CachePersistScheduler';
import { CACHED_AUDIO_EXTENSION, SongCacheDisk } from './SongCacheDisk';
import { SongCacheSettingsStore } from './SongCacheSettingsStore';
import { SongCacheStore } from './SongCacheStore';
import { SongCacheWriter } from './SongCacheWriter';
import { MIN_CACHED_AUDIO_BYTES, SongCacheEntry } from './SongCacheTypes';

const AUDIO_DIR: string = 'sonar_audio';
const MAX_DOWNLOAD_ATTEMPTS: number = 2;

interface SongDownload {
  songId: string;
  token: CancelToken;
}

export class SongCache {
  private static context: common.UIAbilityContext | null = null;
  private static disk: SongCacheDisk | null = null;
  private static entryMap: Map<string, SongCacheEntry> = new Map<string, SongCacheEntry>();
  private static pinnedSongId: string = '';
  private static activeDownload: SongDownload | null = null;
  private static releaseTask: Promise<void> | null = null;
  private static readonly downloadQueue: CacheDownloadQueue = new CacheDownloadQueue();
  private static readonly persistScheduler: CachePersistScheduler = new CachePersistScheduler();

  static setContext(context: common.UIAbilityContext): void {
    SongCache.context = context;
  }

  static async init(): Promise<void> {
    if (SongCache.context === null) {
      return;
    }
    await SongCacheSettingsStore.getInstance().init(SongCache.context);
    const disk: SongCacheDisk = new SongCacheDisk(`${SongCache.context.cacheDir}/${AUDIO_DIR}`);
    SongCache.entryMap = await disk.load();
    SongCache.disk = disk;
    SongCache.publishUsageState();
    const settings: SongCacheSettingsStore = SongCacheSettingsStore.getInstance();
    SongCacheStore.publishLimitGb(settings.getLimitGb());
    SongCacheStore.publishAutoCacheMode(settings.getAutoCacheMode());
  }

  static isComplete(songId: string): boolean {
    return SongCache.resolveLocalPath(songId) !== null;
  }

  static resolveLocalPath(songId: string): string | null {
    const entry: SongCacheEntry | undefined = SongCache.entryMap.get(songId);
    if (SongCache.disk === null || entry === undefined || entry.completedAt <= 0) {
      return null;
    }
    const path: string = SongCache.disk.path(entry.fileName);
    if (!CacheFileUtil.fileExists(path)) {
      return null;
    }
    entry.lastAccessedAt = Date.now();
    SongCache.schedulePersistIndex();
    return path;
  }

  static getTotalSizeBytes(): number {
    return CacheEvictionUtil.sumCompletedSizeBytes(SongCache.entryMap);
  }

  static getLimitBytes(): number {
    return SongCacheSettingsStore.getInstance().getLimitBytes();
  }

  static shouldAutoCacheNow(): boolean {
    return CacheAutoModeUtil.shouldAutoCacheNow(
      SongCacheSettingsStore.getInstance().getAutoCacheMode()
    );
  }

  static touch(songId: string): void {
    const entry: SongCacheEntry | undefined = SongCache.entryMap.get(songId);
    if (entry === undefined) {
      return;
    }
    entry.lastAccessedAt = Date.now();
    SongCache.schedulePersistIndex();
  }

  static pin(songId: string): void {
    if (songId.length === 0) {
      return;
    }
    SongCache.pinnedSongId = songId;
    SongCache.touch(songId);
  }

  static unpin(): void {
    SongCache.pinnedSongId = '';
  }

  static cancelActiveDownload(songId?: string): void {
    const active: SongDownload | null = SongCache.activeDownload;
    if (songId === undefined || songId.length === 0 || active?.songId === songId) {
      active?.token.cancel();
    }
    if (songId !== undefined) {
      SongCache.downloadQueue.remove(songId);
    }
  }

  static async enqueueDownload(songId: string): Promise<void> {
    if (songId.length === 0 || SongCache.disk === null || SongCache.releaseTask !== null) {
      return;
    }
    if (SongCache.isComplete(songId)) {
      return;
    }
    if (SongCache.activeDownload?.songId === songId) {
      return;
    }
    if (!SongCache.downloadQueue.enqueue(songId)) {
      return;
    }
    void SongCache.processQueue();
  }

  static async removeEntry(songId: string, notifyUsage: boolean = true): Promise<void> {
    SongCache.cancelActiveDownload(songId);
    const entry: SongCacheEntry | undefined = SongCache.entryMap.get(songId);
    if (entry !== undefined && SongCache.disk !== null) {
      CacheFileUtil.removeIfExists(SongCache.disk.path(entry.fileName));
    }
    SongCache.entryMap.delete(songId);
    await SongCache.flushPersistIndex();
    if (notifyUsage) {
      SongCache.publishUsageState();
    }
  }

  static release(): Promise<void> {
    if (SongCache.releaseTask === null) {
      SongCache.releaseTask = SongCache.finishRelease();
    }
    return SongCache.releaseTask;
  }

  private static async finishRelease(): Promise<void> {
    try {
      SongCache.cancelActiveDownload();
      await SongCache.downloadQueue.clear();
      SongCache.pinnedSongId = '';
      await SongCache.flushPersistIndex();
    } finally {
      SongCache.releaseTask = null;
    }
  }

  static async evictIfNeeded(): Promise<void> {
    const limitBytes: number = SongCache.getLimitBytes();
    let evicted: boolean = false;
    while (SongCache.getTotalSizeBytes() > limitBytes) {
      const victim: SongCacheEntry | null = CacheEvictionUtil.pickOldestVictim(
        SongCache.entryMap,
        SongCache.pinnedSongId,
        (entry: SongCacheEntry): string => entry.songId
      );
      if (victim === null) {
        break;
      }
      await SongCache.removeEntry(victim.songId, false);
      evicted = true;
      Logger.info('SongCache', `evicted songId=${victim.songId}`);
    }
    if (evicted) {
      SongCache.publishUsageState();
    }
  }

  private static publishUsageState(): void {
    SongCacheStore.publishUsedBytes(SongCache.getTotalSizeBytes());
  }

  private static schedulePersistIndex(): void {
    SongCache.persistScheduler.schedulePersist((): Promise<void> => SongCache.writeIndex());
  }

  private static async flushPersistIndex(): Promise<void> {
    await SongCache.persistScheduler.flushPersist((): Promise<void> => SongCache.writeIndex());
  }

  private static async writeIndex(): Promise<void> {
    await SongCache.disk?.write(SongCache.entryMap);
  }

  private static async processQueue(): Promise<void> {
    await SongCache.downloadQueue.process(async (songId: string): Promise<void> => {
      if (SongCache.isComplete(songId)) {
        return;
      }
      await SongCache.downloadOne(songId);
    });
  }

  private static async downloadOne(songId: string): Promise<void> {
    const disk: SongCacheDisk | null = SongCache.disk;
    if (disk === null) {
      return;
    }
    const token: CancelToken = new CancelToken();
    SongCache.activeDownload = { songId: songId, token: token };
    const fileName: string = `${CacheFileUtil.sanitizeId(songId)}${CACHED_AUDIO_EXTENSION}`;
    const finalPath: string = disk.path(fileName);
    try {
      for (let attempt: number = 1; attempt <= MAX_DOWNLOAD_ATTEMPTS && !token.isCancelled; attempt++) {
        let size: number;
        try {
          const url: string = AuthContext.buildMediaUrl('stream', ['id', songId]);
          size = await SongCacheWriter.streamToFile(url, finalPath, token);
        } catch (err) {
          if (!token.isCancelled) {
            Logger.warn('SongCache', `download ${songId} attempt ${attempt} failed: ${(err as Error).message}`);
          }
          continue;
        }
        if (token.isCancelled) {
          CacheFileUtil.removeIfExists(finalPath);
        } else {
          await SongCache.markComplete(songId, fileName, size);
        }
        return;
      }
    } finally {
      SongCache.activeDownload = null;
    }
  }

  private static async markComplete(
    songId: string,
    fileName: string,
    sizeBytes: number
  ): Promise<void> {
    const now: number = Date.now();
    const entry: SongCacheEntry = SongCache.entryMap.get(songId) ?? {
      songId: songId,
      fileName: fileName,
      sizeBytes: sizeBytes,
      lastAccessedAt: now,
      completedAt: now
    };
    entry.fileName = fileName;
    entry.sizeBytes = sizeBytes;
    entry.lastAccessedAt = now;
    entry.completedAt = now;
    SongCache.entryMap.set(songId, entry);
    await SongCache.flushPersistIndex();
    await SongCache.evictIfNeeded();
    SongCache.publishUsageState();
    Logger.debug('SongCache', `cached songId=${songId} size=${sizeBytes}`);
  }

  /** 本地文件损坏/缺失时才删缓存；播放器瞬时错误保留文件并回退 HTTP */
  static shouldInvalidateLocalCache(localPath: string, err: Error): boolean {
    if (!CacheFileUtil.fileExists(localPath)) {
      return true;
    }
    const size: number = CacheFileUtil.fileSize(localPath);
    if (size < MIN_CACHED_AUDIO_BYTES) {
      return true;
    }
    const message: string = err.message.toLowerCase();
    if (message.includes('no such file') ||
      message.includes('not found') ||
      message.includes('invalid fd') ||
      message.includes('corrupt') ||
      message.includes('unsupported') ||
      message.includes('format')) {
      return true;
    }
    return false;
  }
}
