import { Song } from '../api/SubsonicTypes';
import { CacheFileUtil } from '../common/CacheFileUtil';
import { DeferredWrites } from '../common/DeferredWrites';
import { Logger } from '../common/Logger';
import { CacheIndexResult, CachedMediaFile } from '../concurrency/CacheIndexReconcileTask';
import { TaskPoolRunner } from '../concurrency/TaskPoolRunner';
import { MediaCacheScope } from './MediaCacheScope';

export class MediaCacheDisk {
  private readonly directory: string;
  private readonly extension: string;
  private readonly minimumSize: number;
  private readonly persist: DeferredWrites;
  // Oldest first. Persist the order so reopening the account retains the eviction order.
  private readonly entries: Map<string, CachedMediaFile> = new Map<string, CachedMediaFile>();
  private usedBytes: number = 0;
  private offlineBytes: number = 0;
  private offlineRevision: number = 0;
  private newestId: string = '';

  constructor(directory: string, extension: string, minimumSize: number) {
    this.directory = directory;
    this.extension = extension;
    this.minimumSize = minimumSize;
    this.persist = new DeferredWrites(() => this.writeIndex(), 5000);
  }

  fileName(id: string): string {
    return MediaCacheScope.digest(id) + this.extension;
  }

  path(fileName: string): string {
    return `${this.directory}/${fileName}`;
  }

  hasEntry(id: string): boolean {
    return this.entries.has(id);
  }

  async load(): Promise<void> {
    try {
      const result: CacheIndexResult = await TaskPoolRunner.loadMediaIndex(
        this.directory, this.extension, this.minimumSize);
      this.entries.clear();
      this.offlineBytes = 0;
      for (const entry of result.entries) {
        this.entries.set(entry.id, entry);
        if (entry.keepOffline === true) {
          this.offlineBytes += entry.sizeBytes;
        }
      }
      this.usedBytes = result.usedBytes;
      this.offlineRevision++;
      this.newestId = result.entries[result.entries.length - 1]?.id ?? '';
      if (result.needsPersist) {
        this.persist.markDirty();
        this.persist.schedulePersist();
      }
    } catch (err) {
      Logger.warn('MediaCacheDisk', `load failed: ${(err as Error).message}`);
    }
  }

  resolve(id: string, touch: boolean): string | null {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry === undefined) {
      return null;
    }
    const path: string = this.path(entry.fileName);
    if (!CacheFileUtil.fileExists(path)) {
      this.remove(id);
      this.persist.schedulePersist();
      return null;
    }
    if (touch) {
      this.touch(id);
    }
    return path;
  }

  touch(id: string): void {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry !== undefined && id !== this.newestId) {
      this.entries.delete(id);
      this.entries.set(id, entry);
      this.newestId = id;
      this.persist.markDirty();
      this.persist.schedulePersist();
    }
  }

  record(id: string, fileName: string, sizeBytes: number): void {
    const old: CachedMediaFile | undefined = this.entries.get(id);
    if (id === this.newestId && old?.fileName === fileName && old.sizeBytes === sizeBytes) {
      return;
    }
    const entry: CachedMediaFile = { id: id, fileName: fileName, sizeBytes: sizeBytes };
    if (old?.keepOffline === true) {
      entry.keepOffline = true;
      entry.song = old.song;
      this.offlineBytes += sizeBytes - old.sizeBytes;
    }
    this.entries.delete(id);
    this.entries.set(id, entry);
    this.usedBytes += sizeBytes - (old?.sizeBytes ?? 0);
    this.newestId = id;
    this.persist.markDirty();
  }

  recordWithinLimit(id: string, fileName: string, sizeBytes: number, limit: number, pinnedId: string,
    savedSong?: Song): string[] {
    this.record(id, fileName, sizeBytes);
    const removed: string[] = this.evict(limit, pinnedId);
    if (savedSong !== undefined) {
      this.keepOffline(savedSong);
    }
    return removed;
  }

  keepOffline(song: Song): boolean {
    const entry: CachedMediaFile | undefined = this.entries.get(song.id);
    if (entry === undefined || (entry.keepOffline === true && entry.song !== undefined)) {
      return false;
    }
    if (entry.keepOffline !== true) {
      this.offlineBytes += entry.sizeBytes;
    }
    entry.keepOffline = true;
    entry.song = song;
    this.offlineRevision++;
    this.persist.markDirty();
    void this.persist.flush();
    return true;
  }

  isKeptOffline(id: string): boolean {
    return this.entries.get(id)?.keepOffline === true;
  }

  remove(id: string): boolean {
    const entry: CachedMediaFile | undefined = this.entries.get(id);
    if (entry === undefined || !CacheFileUtil.removeIfExists(this.path(entry.fileName))) {
      return false;
    }
    this.entries.delete(id);
    this.usedBytes -= entry.sizeBytes;
    if (entry.keepOffline === true) {
      this.offlineBytes -= entry.sizeBytes;
      this.offlineRevision++;
    }
    if (id === this.newestId) {
      this.newestId = '';
    }
    this.persist.markDirty();
    return true;
  }

  evict(limit: number, pinnedId: string): string[] {
    const removed: string[] = [];
    const target: number = Math.max(limit, this.reservedBytes(pinnedId));
    for (const entry of this.entries.values()) {
      if (this.usedBytes <= target) {
        break;
      }
      if (entry.id !== pinnedId && entry.keepOffline !== true && this.remove(entry.id)) {
        removed.push(entry.id);
      }
    }
    return removed;
  }

  getUsedBytes(): number {
    return this.usedBytes;
  }

  getOfflineBytes(): number {
    return this.offlineBytes;
  }

  getOfflineRevision(): number {
    return this.offlineRevision;
  }

  savedSongs(): Song[] {
    const songs: Song[] = [];
    for (const entry of this.entries.values()) {
      if (entry.keepOffline === true) {
        songs.push(entry.song ?? {
          id: entry.id, parent: '', isDir: false, title: '未知曲目', artist: '', album: '',
          duration: 0, size: entry.sizeBytes
        });
      }
    }
    return songs.reverse();
  }

  availableFor(id: string, limit: number, pinnedId: string): number {
    return Math.max(0, limit - this.reservedBytes(pinnedId, id));
  }

  private reservedBytes(pinnedId: string, replacingId: string = ''): number {
    const replacing: CachedMediaFile | undefined = this.entries.get(replacingId);
    const pinned: CachedMediaFile | undefined = this.entries.get(pinnedId);
    const replacingBytes: number = replacing?.keepOffline === true ? replacing.sizeBytes : 0;
    const pinnedBytes: number = pinnedId !== replacingId && pinned?.keepOffline !== true ? pinned?.sizeBytes ?? 0 : 0;
    return this.offlineBytes - replacingBytes + pinnedBytes;
  }

  flush(): Promise<void> {
    return this.persist.flush();
  }

  close(): Promise<void> {
    return this.persist.close();
  }

  private async writeIndex(): Promise<boolean> {
    try {
      await TaskPoolRunner.writeMediaIndex(this.directory, Array.from(this.entries.values()));
      return true;
    } catch (err) {
      Logger.warn('MediaCacheDisk', `write index failed: ${(err as Error).message}`);
      return false;
    }
  }
}
